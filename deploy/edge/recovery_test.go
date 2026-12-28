// Working backwards from a fault: what the gateway does when a worker starts
// failing, how a healthy peer keeps the service up, and which drops belong to
// the caller rather than the worker.
package main

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

const recoveryKey = "0123456789abcdef0123456789abcdef"

// ledger records every mutation that reached a worker, by both the worker and the
// Idempotency-Key, so a retry onto a peer shows up as a key handled twice.
type ledger struct {
	mu      sync.Mutex
	workers map[string]int
	keys    map[string]int
}

func newLedger() *ledger { return &ledger{workers: map[string]int{}, keys: map[string]int{}} }

func (l *ledger) record(worker, key string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.workers[worker]++
	l.keys[key]++
}

func (l *ledger) handled(worker string) int {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.workers[worker]
}

// reapplied lists mutations more than one worker saw, or that one worker saw twice.
// The gateway cannot know whether a failed write applied, so it must never send one
// again.
func (l *ledger) reapplied() []string {
	l.mu.Lock()
	defer l.mu.Unlock()
	var twice []string
	for key, n := range l.keys {
		if n > 1 {
			twice = append(twice, key)
		}
	}
	return twice
}

// startWorker runs a Bloodline worker whose readiness probe always passes while its
// data plane answers with fail().
func startWorker(t *testing.T, label string, book *ledger, fail func() bool) *httptest.Server {
	t.Helper()
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/health/ready" {
			return
		}
		book.record(label, r.Header.Get("Idempotency-Key"))
		w.Header().Set("X-Upstream", label)
		if fail() {
			w.WriteHeader(500)
			return
		}
		w.WriteHeader(201)
	}))
}

func workerURL(t *testing.T, raw string) *url.URL {
	t.Helper()
	u, err := url.Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	return u
}

// probeWorker runs one readiness pass against a single worker, the way monitor's tick
// does, and returns the pool member behind it. Resolving by address rather than index
// keeps every assertion here independent of the order workers were configured in and
// of how the balancer rotates among them.
func probeWorker(t *testing.T, e *edge, srv *httptest.Server) *worker {
	t.Helper()
	target := workerURL(t, srv.URL).Host
	client := &http.Client{Transport: &http.Transport{DisableKeepAlives: true}, Timeout: time.Second}
	for _, w := range e.workers {
		if w.target.Host == target {
			w.probe(context.Background(), client)
			return w
		}
	}
	t.Fatalf("no pool worker fronts %s", srv.URL)
	return nil
}

// awaitIdle waits for the gateway to hand back every in-flight slot, which happens
// after its proxy returns and therefore after any worker bookkeeping.
func awaitIdle(t *testing.T, e *edge) {
	t.Helper()
	for range 200 {
		if len(e.slots) == 0 && len(e.authSlots) == 0 {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatal("gateway never released an in-flight slot")
}

// mutate posts one mutation carrying a unique idempotency key and reports the status
// together with the X-Upstream label of whichever worker answered it.
func mutate(t *testing.T, gateway *httptest.Server, key string) (int, string) {
	t.Helper()
	req, err := http.NewRequest("POST", gateway.URL+"/items", strings.NewReader(`{"sku":"north-1"}`))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-Api-Key", recoveryKey)
	req.Header.Set("Idempotency-Key", key)
	res, err := gateway.Client().Do(req)
	if err != nil {
		t.Fatalf("gateway request %s: %v", key, err)
	}
	io.Copy(io.Discard, res.Body)
	res.Body.Close()
	return res.StatusCode, res.Header.Get("X-Upstream")
}

func gatewayReadiness(t *testing.T, gateway *httptest.Server) int {
	t.Helper()
	res, err := gateway.Client().Get(gateway.URL + "/health/ready")
	if err != nil {
		t.Fatalf("edge readiness: %v", err)
	}
	io.Copy(io.Discard, res.Body)
	res.Body.Close()
	return res.StatusCode
}

func TestFailingWorkerLeavesHealthyPeerServing(t *testing.T) {
	var broken atomic.Bool
	broken.Store(true)
	book := newLedger()
	sick := startWorker(t, "sick", book, broken.Load)
	defer sick.Close()
	healthy := startWorker(t, "healthy", book, func() bool { return false })
	defer healthy.Close()

	e := newEdge(config{
		workers:  []*url.URL{workerURL(t, healthy.URL), workerURL(t, sick.URL)},
		tenant:   "north",
		key:      recoveryKey,
		capacity: 8,
		quota:    1000,
		timeout:  2 * time.Second,
	}, nil)
	gateway := httptest.NewServer(e)
	defer gateway.Close()

	// Admit only the failing instance. With a single candidate the balancer has no
	// ordering to hide behind, so both the fault and its blast radius are observed.
	sickWorker := probeWorker(t, e, sick)
	if !sickWorker.ready.Load() {
		t.Fatal("sick worker never became ready")
	}
	for i := range 3 {
		if code, upstream := mutate(t, gateway, "attempt-"+strconv.Itoa(i)); code != 500 || upstream != "sick" {
			t.Fatalf("mutation %d: status %d from worker %q, want a 500 from sick", i, code, upstream)
		}
	}
	if got := book.handled("sick"); got != 3 {
		t.Fatalf("broken worker handled %d mutations, want exactly the 3 sent", got)
	}
	if got := sickWorker.failures.Load(); got != 3 {
		t.Fatalf("worker recorded %d failures, want 3", got)
	}
	if sickWorker.ready.Load() || time.Now().UnixNano() >= sickWorker.until.Load() {
		t.Fatalf("circuit stayed closed past the failure threshold: ready=%v cooldown=%d", sickWorker.ready.Load(), sickWorker.until.Load())
	}

	// With nothing admitted the gateway refuses outright rather than guessing where a
	// write it cannot confirm should go.
	if code, upstream := mutate(t, gateway, "attempt-hold"); code != 503 || upstream != "" {
		t.Fatalf("no available worker: status %d from %q, want 503 and no upstream", code, upstream)
	}
	if got := book.handled("sick"); got != 3 {
		t.Fatalf("closed worker still took traffic: %d deliveries", got)
	}
	if got := gatewayReadiness(t, gateway); got != 503 {
		t.Fatalf("edge advertised %d while it could serve nothing, want 503", got)
	}

	// The healthy peer clears its probe and takes over without the closed one back.
	if w := probeWorker(t, e, healthy); !w.ready.Load() {
		t.Fatal("healthy worker never became ready")
	}
	if got := gatewayReadiness(t, gateway); got != 200 {
		t.Fatalf("edge advertised %d with a healthy peer ready, want 200", got)
	}
	for i := range 6 {
		if code, upstream := mutate(t, gateway, "carried-"+strconv.Itoa(i)); code != 201 || upstream != "healthy" {
			t.Fatalf("carried mutation %d: status %d from worker %q, want 201 from healthy", i, code, upstream)
		}
		if got := gatewayReadiness(t, gateway); got != 200 {
			t.Fatalf("carried mutation %d: edge dropped to %d while its peer was serving", i, got)
		}
	}
	if got := book.handled("sick"); got != 3 {
		t.Fatalf("closed worker took %d deliveries after its circuit opened, want none", got)
	}
	if got, want := book.handled("healthy"), 6; got != want {
		t.Fatalf("healthy peer handled %d of the %d mutations it answered", got, want)
	}
	if twice := book.reapplied(); len(twice) != 0 {
		t.Fatalf("mutations delivered more than once: %v", twice)
	}
}

func TestCallerHangUpIsNotWorkerFailure(t *testing.T) {
	entered := make(chan struct{}, 8)
	release := make(chan struct{})
	var once sync.Once
	stop := func() { once.Do(func() { close(release) }) }
	var deliveries, answered atomic.Int64
	workerSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/health/ready" {
			return
		}
		deliveries.Add(1)
		entered <- struct{}{}
		<-release
		w.Header().Set("X-Upstream", "only")
		w.WriteHeader(201)
		answered.Add(1)
	}))
	defer workerSrv.Close()
	defer stop()

	e := newEdge(config{
		workers:  []*url.URL{workerURL(t, workerSrv.URL)},
		tenant:   "north",
		key:      recoveryKey,
		capacity: 4,
		quota:    100,
		timeout:  5 * time.Second,
	}, nil)
	// One candidate leaves nothing to rotate over, so the pool member is unambiguous.
	target := probeWorker(t, e, workerSrv)
	if !target.ready.Load() {
		t.Fatal("worker never became ready")
	}
	gateway := httptest.NewServer(e)
	defer gateway.Close()

	// The worker takes each mutation and never answers, so the gateway can only finish
	// a call by giving up on it. Returning at all therefore proves the caller's context,
	// not the worker, ended the round trip.
	for i := range 3 {
		call, cancel := context.WithCancel(context.Background())
		req, err := http.NewRequestWithContext(call, "POST", gateway.URL+"/items", strings.NewReader(`{"sku":"north-1"}`))
		if err != nil {
			cancel()
			t.Fatal(err)
		}
		req.Header.Set("X-Api-Key", recoveryKey)
		req.Header.Set("Idempotency-Key", "hang-up-"+strconv.Itoa(i))
		done := make(chan struct{})
		go func() {
			defer close(done)
			res, err := gateway.Client().Do(req)
			if err == nil {
				io.Copy(io.Discard, res.Body)
				res.Body.Close()
			}
		}()
		<-entered
		cancel()
		<-done
		awaitIdle(t, e)
	}
	if got, want := deliveries.Load(), int64(3); got != want {
		t.Fatalf("%d deliveries for 3 abandoned calls, want %d: the edge retried a mutation", got, want)
	}
	if got := answered.Load(); got != 0 {
		t.Fatalf("the worker answered %d calls nobody was waiting for", got)
	}
	if got := target.failures.Load(); got != 0 {
		t.Fatalf("abandoned calls recorded %d worker failures, want none", got)
	}
	if !target.ready.Load() || target.until.Load() != 0 {
		t.Fatalf("abandoned calls opened the circuit: ready=%v cooldown=%d", target.ready.Load(), target.until.Load())
	}

	stop()
	if code, upstream := mutate(t, gateway, "after-hang-ups"); code != 201 || upstream != "only" {
		t.Fatalf("the next caller got %d from %q, want the still-enrolled worker's 201", code, upstream)
	}

	// A caller already gone before the gateway routes must not be delivered at all.
	sent := deliveries.Load()
	abandoned := httptest.NewRequest("POST", "/items", strings.NewReader(`{"sku":"north-1"}`))
	abandoned.Header.Set("X-Api-Key", recoveryKey)
	gone, cancel := context.WithCancel(context.Background())
	cancel()
	answer := httptest.NewRecorder()
	e.ServeHTTP(answer, abandoned.WithContext(gone))
	if answer.Code != 503 {
		t.Fatalf("abandoned request got %d, want refusal before any delivery", answer.Code)
	}
	if got := deliveries.Load(); got != sent {
		t.Fatalf("a request nobody was waiting for reached a worker: %d deliveries", got)
	}

	// Control: this worker does leave rotation once it stops answering at all, so the
	// clean hang-ups above were exempt rather than merely unobserved.
	workerSrv.Close()
	for i := range 3 {
		if code, _ := mutate(t, gateway, "unreachable-"+strconv.Itoa(i)); code != 502 {
			t.Fatalf("unreachable worker %d: status %d, want 502", i, code)
		}
	}
	if got := target.failures.Load(); got != 3 {
		t.Fatalf("unreachable worker recorded %d failures, want 3", got)
	}
	if code, upstream := mutate(t, gateway, "last"); code != 503 || upstream != "" {
		t.Fatalf("with the only worker closed: status %d from %q, want 503 and no upstream", code, upstream)
	}
	if got := gatewayReadiness(t, gateway); got != 503 {
		t.Fatalf("edge advertised %d with every worker closed, want 503", got)
	}
}
