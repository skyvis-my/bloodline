package main

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

// A blocked upstream must not receive every other request while its peer is idle.
func TestSlowWorkerIsolation(t *testing.T) {
	entered, release := make(chan struct{}, 1), make(chan struct{})
	slow := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case entered <- struct{}{}:
		default:
		}
		select {
		case <-release:
		case <-r.Context().Done():
		}
		w.WriteHeader(202)
	}))
	defer slow.Close()
	defer func() {
		select {
		case <-release:
		default:
			close(release)
		}
	}()
	fast := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(204) }))
	defer fast.Close()
	a, _ := url.Parse(slow.URL)
	b, _ := url.Parse(fast.URL)
	e := newEdge(config{workers: []*url.URL{a, b}, timeout: 3 * time.Second, capacity: 4, quota: 10, key: strings.Repeat("x", 32)}, nil)
	for _, u := range e.workers {
		u.ready.Store(true)
	}
	call := func() int {
		req := httptest.NewRequest("GET", "/items", nil)
		req.Header.Set("X-Api-Key", e.key)
		w := httptest.NewRecorder()
		e.ServeHTTP(w, req)
		return w.Code
	}
	done := make(chan int, 1)
	go func() { done <- call() }()
	select {
	case <-entered:
	case <-time.After(time.Second):
		t.Fatal("slow worker never entered")
	}
	for range 3 {
		if code := call(); code != 204 {
			t.Fatalf("idle worker bypassed: %d", code)
		}
	}
	e.workers[1].ready.Store(false)
	e.workers[0].ready.Store(false)
	if code := call(); code != 503 {
		t.Fatalf("unready worker selected: %d", code)
	}
}

// A queued request must not consume a global proxy slot, or slow traffic
// could lock a completely unrelated route out of the gateway.
func TestQueuedRouteLeavesCapacity(t *testing.T) {
	limits, err := newIsolation("/slow max=1,queue=1,wait=2s;/ max=1")
	if err != nil {
		t.Fatal(err)
	}
	started, release := make(chan struct{}, 1), make(chan struct{})
	worker := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/slow" {
			select {
			case started <- struct{}{}:
			default:
			}
			select {
			case <-release:
			case <-r.Context().Done():
				return
			}
		}
		w.WriteHeader(204)
	}))
	defer worker.Close()
	defer func() {
		select {
		case <-release:
		default:
			close(release)
		}
	}()
	u, _ := url.Parse(worker.URL)
	e := newEdge(config{workers: []*url.URL{u}, capacity: 2, quota: 20, key: strings.Repeat("q", 32), timeout: 4 * time.Second, limits: limits}, nil)
	e.workers[0].ready.Store(true)
	call := func(path string) int {
		req := httptest.NewRequest("GET", path, nil)
		req.Header.Set("X-Api-Key", e.key)
		reply := httptest.NewRecorder()
		e.ServeHTTP(reply, req)
		return reply.Code
	}
	done := make(chan int, 2)
	go func() { done <- call("/slow") }()
	select {
	case <-started:
	case <-time.After(time.Second):
		t.Fatal("worker not reached")
	}
	go func() { done <- call("/slow") }()
	l := limits.match("/slow")
	deadline := time.Now().Add(time.Second)
	for {
		l.mu.Lock()
		queued := len(l.waiting)
		l.mu.Unlock()
		if queued == 1 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("not queued")
		}
		time.Sleep(time.Millisecond)
	}
	if code := call("/slow"); code != 503 {
		t.Fatalf("overfull route returned %d", code)
	}
	if code := call("/fast"); code != 204 {
		t.Fatalf("fast route returned %d", code)
	}
	close(release)
	for range 2 {
		if code := <-done; code != 204 {
			t.Fatalf("admitted slow request returned %d", code)
		}
	}
}
