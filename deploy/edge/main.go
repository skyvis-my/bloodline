package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"os/signal"
	"strconv"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"golang.org/x/net/netutil"
)

type worker struct {
	target   *url.URL
	proxy    *httputil.ReverseProxy
	ready    atomic.Bool
	failures atomic.Uint32
	until    atomic.Int64
}

func (w *worker) result(ok bool) {
	if ok {
		w.failures.Store(0)
		return
	}
	if w.failures.Add(1) >= 3 {
		w.until.Store(time.Now().Add(5 * time.Second).UnixNano())
		w.ready.Store(false)
	}
}

// Only an active readiness probe can close the circuit after cooldown.
func (w *worker) probe(ctx context.Context, client *http.Client) {
	if time.Now().UnixNano() < w.until.Load() {
		return
	}
	req, _ := http.NewRequestWithContext(ctx, "GET", w.target.String()+"/health/ready", nil)
	res, err := client.Do(req)
	ok := err == nil && res.StatusCode == 200
	if res != nil {
		res.Body.Close()
	}
	if time.Now().UnixNano() >= w.until.Load() {
		w.ready.Store(ok)
	}
}

type edge struct {
	reserve reservation
	routes  http.Handler
	balance *picker
	config
	verify                    verifyToken
	workers                   []*worker
	slots, authSlots          chan struct{}
	admitted, denied, dropped atomic.Uint64
	draining                  atomic.Bool
	mu                        sync.Mutex
	window                    time.Time
	used                      int
}

func (e *edge) allow(now time.Time) bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	if now.Sub(e.window) >= time.Second || e.window.IsZero() {
		e.window = now
		e.used = 0
	}
	if e.used >= e.quota {
		return false
	}
	e.used++
	return true
}

type identity struct{}

func newEdge(c config, v verifyToken) *edge {
	e := &edge{config: c, verify: v, slots: make(chan struct{}, c.capacity), authSlots: make(chan struct{}, c.capacity)}
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.Proxy = nil
	transport.DisableCompression = true
	transport.MaxIdleConnsPerHost = c.capacity
	transport.MaxIdleConns = c.capacity
	transport.MaxResponseHeaderBytes = 32768
	transport.ResponseHeaderTimeout = c.timeout
	buffers := newBufferPool(min(c.capacity, 64))
	e.balance = newPicker(len(c.workers))
	e.routes = http.HandlerFunc(e.forward)
	if c.limits != nil {
		e.routes = c.limits.wrap(e.routes)
	}
	for _, target := range c.workers {
		w := &worker{target: target}
		w.proxy = &httputil.ReverseProxy{
			Transport: transport, BufferPool: buffers,
			Rewrite: func(p *httputil.ProxyRequest) {
				p.SetURL(target)
				// Only forward catalog fields. No caller identity or forwarding headers survive.
				h := make(http.Header)
				for _, name := range []string{"Content-Type", "Accept", "If-Match", "Idempotency-Key", "Traceparent"} {
					for _, value := range p.Out.Header.Values(name) {
						h.Add(name, value)
					}
				}
				h.Set("X-Bloodline-Subject", p.In.Context().Value(identity{}).(string))
				h.Set("X-Bloodline-Tenant", c.tenant)
				p.Out.Header = h
				p.Out.Trailer = nil
			},
			ModifyResponse: func(r *http.Response) error {
				w.result(r.StatusCode < 500)
				r.Header.Set("Cache-Control", "no-store")
				return nil
			},
			ErrorHandler: func(rw http.ResponseWriter, r *http.Request, err error) {
				if !errors.Is(err, context.Canceled) {
					w.result(false)
				}
				if errors.Is(err, context.DeadlineExceeded) {
					rw.WriteHeader(504)
				} else {
					rw.WriteHeader(502)
				}
			},
		}
		e.workers = append(e.workers, w)
	}
	return e
}
func (e *edge) pick(start uint64) *worker {
	for i := range e.workers {
		w := e.workers[(start+uint64(i))%uint64(len(e.workers))]
		if w.ready.Load() && time.Now().UnixNano() >= w.until.Load() {
			return w
		}
	}
	return nil
}

func (e *edge) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if r.Method == "GET" {
		switch r.URL.Path {
		case "/health/live":
			w.WriteHeader(200)
			return
		case "/health/ready":
			if e.draining.Load() || e.pick(0) == nil {
				w.WriteHeader(503)
			} else {
				w.WriteHeader(200)
			}
			return
		case "/metrics":
			w.Header().Set("Content-Type", "text/plain; version=0.0.4")
			fmt.Fprintf(w, "bloodline_edge_admitted_total %d\nbloodline_edge_denied_total %d\nbloodline_edge_rejected_total %d\nbloodline_edge_inflight %d\n", e.admitted.Load(), e.denied.Load(), e.dropped.Load(), len(e.slots))
			e.balance.metrics(w, e.workers)
			if e.limits != nil {
				e.limits.metrics(w)
			}
			return
		}
	}
	if e.draining.Load() {
		w.WriteHeader(503)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), e.timeout)
	defer cancel()
	select {
	case e.authSlots <- struct{}{}:
	default:
		e.dropped.Add(1)
		w.WriteHeader(503)
		return
	}
	subject, ok := e.authenticate(r.WithContext(ctx), e.verify)
	<-e.authSlots
	if !ok {
		e.denied.Add(1)
		w.WriteHeader(401)
		return
	}
	if r.ContentLength > 65536 {
		w.WriteHeader(413)
		return
	}
	if r.ContentLength < 0 || r.Header.Get("Upgrade") != "" || len(r.Trailer) > 0 {
		w.WriteHeader(400)
		return
	}
	e.routes.ServeHTTP(w, r.WithContext(context.WithValue(ctx, identity{}, subject)))
}
func (e *edge) forward(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	if ctx.Err() != nil || e.draining.Load() {
		w.WriteHeader(503)
		return
	}
	select {
	case e.slots <- struct{}{}:
		defer func() { <-e.slots }()
	default:
		e.dropped.Add(1)
		w.WriteHeader(503)
		return
	}
	allowed := false

	if e.reserve != nil {
		status, err := e.reserve(ctx)
		if err != nil {
			e.dropped.Add(1)
			w.WriteHeader(503)
			return
		}
		allowed = status == 204
	} else {
		allowed = e.allow(time.Now())
	}
	if !allowed {
		e.dropped.Add(1)
		w.Header().Set("Retry-After", "1")
		w.WriteHeader(429)
		return
	}
	index := e.balance.pickReady(e.workers)
	if index < 0 {
		w.WriteHeader(503)
		return
	}
	e.admitted.Add(1)
	defer e.balance.done(index)
	e.workers[index].proxy.ServeHTTP(w, r)
}
func (e *edge) monitor(ctx context.Context) {
	client := &http.Client{Transport: &http.Transport{DisableKeepAlives: true}, Timeout: time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	for _, w := range e.workers {
		go func() {
			ticker := time.NewTicker(time.Second)
			defer ticker.Stop()
			for {
				w.probe(ctx, client)
				select {
				case <-ticker.C:
				case <-ctx.Done():
					return
				}
			}
		}()
	}
}
func run() error {
	if addr := os.Getenv("BLOODLINE_QUOTA_LISTEN"); addr != "" {
		if os.Getenv("BLOODLINE_QUOTA_URL") != "" {
			return errors.New("choose one quota mode")
		}
		return runAuthority(addr)
	}
	c, err := settings(os.Getenv)
	if err != nil {
		return err
	}
	v, err := verifier(c)
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	e := newEdge(c, v)
	if endpoint := os.Getenv("BLOODLINE_QUOTA_URL"); endpoint != "" {
		cfg, err := quotaTLS()
		if err != nil {
			return err
		}
		client := &http.Client{Transport: &http.Transport{TLSClientConfig: cfg, MaxIdleConnsPerHost: c.capacity}, Timeout: c.timeout, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
		e.reserve, err = remoteQuota(endpoint, c.tenant, client)
		if err != nil {
			return err
		}
	}
	e.monitor(ctx)
	s := &http.Server{Addr: c.listen, Handler: e, ReadHeaderTimeout: 3 * time.Second, ReadTimeout: c.timeout, WriteTimeout: c.timeout + time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 16384}
	done := make(chan error, 1)
	// Bound sockets even while a client is still sending its first header.
	listener, err := net.Listen("tcp", c.listen)
	if err != nil {
		return err
	}
	go func() { done <- s.Serve(netutil.LimitListener(listener, c.capacity+32)) }()
	slog.Info("edge listening", "address", c.listen, "workers", strconv.Itoa(len(e.workers)))
	select {
	case err := <-done:
		return err
	case <-ctx.Done():
	}
	e.draining.Store(true)
	grace, cancel := context.WithTimeout(context.Background(), c.timeout+time.Second)
	defer cancel()
	return s.Shutdown(grace)
}
func main() {
	if err := run(); err != nil {
		slog.Error("edge stopped", "reason", err)
		os.Exit(1)
	}
}
