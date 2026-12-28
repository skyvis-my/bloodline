package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// pass is the handler behind most of these tests. Every request announces itself with its
// X-Seq label from inside the handler and then waits for the test, so a lane can be
// saturated and drained without a single sleep. Each caller gets its own release ticket
// because a shared one would wake an arbitrary waiter, which is exactly the choice these
// tests set out to observe. A sequence registered with now answers on its own, for a
// request that only needs to occupy a slot. Tests owe one done per held request; open
// releases whatever is left.
type pass struct {
	mu      sync.Mutex
	entered chan string
	held    map[string]chan struct{}
	instant map[string]bool
}

func newPass() *pass {
	return &pass{entered: make(chan string, 64), held: map[string]chan struct{}{}, instant: map[string]bool{}}
}

func (p *pass) now(seq string) {
	p.mu.Lock()
	p.instant[seq] = true
	p.mu.Unlock()
}

func (p *pass) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	seq := r.Header.Get("X-Seq")
	release := make(chan struct{})
	p.mu.Lock()
	free := p.instant[seq]
	if !free {
		p.held[seq] = release
	}
	p.mu.Unlock()
	p.entered <- seq
	if !free {
		<-release
	}
	w.WriteHeader(200)
}

// next waits for the following request to reach the handler and names it.
func (p *pass) next(t *testing.T) string {
	t.Helper()
	select {
	case seq := <-p.entered:
		return seq
	case <-time.After(2 * time.Second):
		t.Fatal("no request reached the handler")
		return ""
	}
}

// waiting reports how many requests are parked inside the handler.
func (p *pass) waiting() int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return len(p.entered) + len(p.held)
}

func (p *pass) done(seq string) {
	p.mu.Lock()
	release, held := p.held[seq]
	delete(p.held, seq)
	p.mu.Unlock()
	if held {
		close(release)
	}
}

func (p *pass) open() {
	p.mu.Lock()
	defer p.mu.Unlock()
	for seq, release := range p.held {
		close(release)
		delete(p.held, seq)
	}
}

// tooMany builds a spec one rule past the table bound, with distinct prefixes.
func tooMany() string {
	var b strings.Builder
	for n := range maxLanes + 1 {
		if n > 0 {
			b.WriteByte(';')
		}
		fmt.Fprintf(&b, "/r%d max=1", n)
	}
	return b.String()
}

// gauge reads one lane sample. Keys drop the metric prefix, which samples restores.
func gauge(s map[string]float64, name, path string) float64 {
	return s[name+`{path="`+path+`"}`]
}

func refused(s map[string]float64, path, reason string) float64 {
	return s[`rejected_total{path="`+path+`",reason="`+reason+`"}`]
}

// isolated builds a labelled request, optionally on a context the test controls. httptest
// hands out context.Background, which no caller would ever cancel on its own, so a context
// has to replace it rather than wrap it.
func isolated(method, target, seq string, ctx context.Context) *http.Request {
	r := httptest.NewRequest(method, target, nil)
	r.Header.Set("X-Seq", seq)
	if ctx != nil {
		r = r.WithContext(ctx)
	}
	return r
}

// isolationRequest builds a plain labelled request on the default context.
func isolationRequest(method, target, seq string) *http.Request {
	return isolated(method, target, seq, nil)
}

// send runs one request against the wrapper on its own goroutine and reports the status
// when the handler returns, so a test can arrange queue depth first.
func send(h http.Handler, method, target, seq string) <-chan int {
	return sendCtx(h, method, target, seq, nil)
}

func sendCtx(h http.Handler, method, target, seq string, ctx context.Context) <-chan int {
	code := make(chan int, 1)
	go func() {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, isolated(method, target, seq, ctx))
		code <- w.Code
	}()
	return code
}

// roundTrip runs one request inline, for the callers whose answer is already final.
func roundTrip(h http.Handler, r *http.Request) *httptest.ResponseRecorder {
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w
}

// plainHandler is comparable, so wrapping can be checked without comparing funcs.
type plainHandler struct{}

func (plainHandler) ServeHTTP(http.ResponseWriter, *http.Request) {}

func TestIsolationSpec(t *testing.T) {
	for _, spec := range []string{
		"",
		"   ",
		"/ max=8",
		"/uploads max=2 queue=16 wait=2s timeout=30s body=32MiB",
		"/a max=1;/ max=8,queue=4,wait=500ms",
		"/x max=3,body=0",
		"/y max=3,body=1024",
		"/z max=3,body=1KiB",
		"/big max=3,body=64GiB",
		"/w max=3,timeout=0",
		"/p max=1,queue=2,wait=1s,timeout=1s,body=1B",
		"/c max=1;  /d   max=2 , queue=1 , wait=10ms",
	} {
		if _, err := newIsolation(spec); err != nil {
			t.Errorf("newIsolation(%q): %v", spec, err)
		}
	}
	for _, bad := range []struct{ spec, want string }{
		{"uploads max=1", "path prefix"},
		{"/ max=x", "want a number"},
		{"/ max=0", "out of range"},
		{"/ max=65537", "out of range"},
		{"/a b max=1", "wants key=value"},
		{"/", "wants max"},
		{"/ max=1 max=2", "appears twice"},
		{"/a max=1;/a max=2", "appears twice"},
		{"/ max=1,queue=2", "queue wants wait"},
		{"/ max=1,queue=2,wait=0s", "queue wants wait"},
		{"/ max=1,wait=1s", "wait wants queue"},
		{"/ max=1,wait=61s", "out of range"},
		{"/ max=1,wait=-1s", "out of range"},
		{"/ max=1,timeout=6m", "out of range"},
		{"/ max=1,timeout=soon", "want a duration"},
		{"/ max=1,body=10KB", "want a byte count such as"},
		{"/ max=1,body=-1", "out of range"},
		{"/ max=1,body=65GiB", "out of range"},
		{"/ max=1,body=MiB", "want a byte count such as"},
		{`/m"x max=1`, "path prefix"},
		{"/a?b max=1", "path prefix"},
		{"/ max=1;;/x max=2", "empty rule"},
		{"; /x max=2", "empty rule"},
		{tooMany(), "more than"},
	} {
		if _, err := newIsolation(bad.spec); err == nil || !strings.Contains(err.Error(), bad.want) {
			t.Errorf("newIsolation(%q) = %v, want %q", bad.spec, err, bad.want)
		}
	}

	i, err := newIsolation("/a/b max=1,queue=2,wait=250ms,timeout=3s,body=4KiB;/a max=8;/ max=64")
	if err != nil {
		t.Fatal(err)
	}
	if len(i.lanes) != 3 {
		t.Fatalf("compiled %d lanes", len(i.lanes))
	}
	// Longest prefix first, so match can stop at the first claim.
	for n, want := range []string{"/a/b", "/a", "/"} {
		if got := i.lanes[n].prefix; got != want {
			t.Errorf("lane %d is %q, want %q", n, got, want)
		}
	}
	head := i.lanes[0]
	if head.slots != 1 || head.queue != 2 || head.dwell != 250*time.Millisecond || head.run != 3*time.Second || head.body != 4<<10 {
		t.Errorf("head lane = %+v", head)
	}
	if head.free != head.slots {
		t.Errorf("a new lane has %d free slots, want %d", head.free, head.slots)
	}
	// An unlisted path falls to the narrowest budget, which is the one-slot route here.
	if i.strict != head {
		t.Errorf("strict lane is %q, want %q", i.strict.prefix, head.prefix)
	}
}

func TestIsolationMatch(t *testing.T) {
	i, err := newIsolation("/a/b max=1;/a max=2;/ab max=3;/wide max=8,body=1MiB;/ max=4")
	if err != nil {
		t.Fatal(err)
	}
	for path, want := range map[string]string{
		"/":            "/",
		"/other":       "/",
		"/a":           "/a",
		"/a/":          "/a",
		"/a/b":         "/a/b",
		"/a/b/c":       "/a/b",
		"/ab":          "/ab",
		"/wide/x":      "/wide",
		"/abc":         "/",
		"/uploads-old": "/",
		"":             "/a/b", // a CONNECT style request target is not a path at all
		"host:443":     "/a/b",
	} {
		if got := i.match(path).prefix; got != want {
			t.Errorf("match(%q) = %q, want %q", path, got, want)
		}
	}
	// A body cap breaks a slot tie: an uncapped lane is the loosest, not the tightest.
	narrow, err := newIsolation("/wide max=8;/tight max=8,body=1KiB;/none max=8")
	if err != nil {
		t.Fatal(err)
	}
	if narrow.strict.prefix != "/tight" {
		t.Errorf("strict lane is %q, want the capped one", narrow.strict.prefix)
	}
	// Without a catch-all, a path no rule claims is governed by the narrowest rule.
	uncovered, err := newIsolation("/n/b max=1;/n max=7")
	if err != nil {
		t.Fatal(err)
	}
	if got := uncovered.match("/other").prefix; got != "/n/b" {
		t.Errorf("an unclaimed path is governed by %q, want the narrowest rule", got)
	}
	if got := uncovered.match("/n/deep").prefix; got != "/n" {
		t.Errorf("match(/n/deep) = %q, want /n", got)
	}
	// A catch-all alone has nothing narrower to fall back to.
	single, err := newIsolation("/ max=64")
	if err != nil {
		t.Fatal(err)
	}
	if single.strict != single.lanes[0] || single.match("/anything/here").prefix != "/" {
		t.Error("a lone catch-all rule must govern every path")
	}

	// Matching runs on the decoded path, the same field the edge routes and answers health
	// on, so an encoded separator cannot move a request into the wider catch-all lane.
	coded, err := newIsolation("/a max=1;/ max=4")
	if err != nil {
		t.Fatal(err)
	}
	gate := newPass()
	wrapped := coded.wrap(gate)
	one := send(wrapped, "GET", "/a%2Fb", "1")
	if got := gate.next(t); got != "1" {
		t.Fatalf("first caller reached the handler as %q", got)
	}
	if got := roundTrip(wrapped, isolationRequest("GET", "/a%2Fb", "2")).Code; got != 503 {
		t.Errorf("second caller = %d, want the one-slot /a lane rather than the catch-all", got)
	}
	gate.done("1")
	if got := <-one; got != 200 {
		t.Errorf("released caller = %d, want 200", got)
	}
	s := samples(t, coded)
	if gauge(s, "requests_total", "/a") != 2 || gauge(s, "requests_total", "/") != 0 {
		t.Errorf("counters = %v", s)
	}
	checkAccounting(t, coded, s)
}

func TestIsolationDisabled(t *testing.T) {
	i, err := newIsolation("  ")
	if err != nil {
		t.Fatal(err)
	}
	var h http.Handler = plainHandler{}
	if i.wrap(h) != h {
		t.Error("an empty spec must hand back the same handler")
	}
	var b strings.Builder
	i.metrics(&b)
	(*isolation)(nil).metrics(&b)
	if b.Len() != 0 {
		t.Errorf("nothing was configured but %q was reported", b.String())
	}
}

func TestIsolationConcurrency(t *testing.T) {
	i, err := newIsolation("/x max=2")
	if err != nil {
		t.Fatal(err)
	}
	gate := newPass()
	wrapped := i.wrap(gate)

	one := send(wrapped, "GET", "/x", "1")
	two := send(wrapped, "GET", "/x", "2")
	gate.next(t)
	gate.next(t)

	// A queue-less lane sheds the arrival instead of holding it, and answers the caller
	// itself rather than passing a saturated route on to the upstream.
	shed := roundTrip(wrapped, isolationRequest("GET", "/x", "3"))
	if shed.Code != 503 || shed.Header().Get("Retry-After") != "1" || shed.Header().Get("Cache-Control") != "no-store" {
		t.Fatalf("shed = %d headers %v", shed.Code, shed.Header())
	}
	if n := gate.waiting(); n != 2 {
		t.Errorf("%d requests inside the handler, want the two that were admitted", n)
	}
	s := samples(t, i)
	if gauge(s, "inflight", "/x") != 2 || gauge(s, "inflight_peak", "/x") != 2 || gauge(s, "slots", "/x") != 2 {
		t.Errorf("in flight = %v", s)
	}
	if gauge(s, "queued", "/x") != 0 || refused(s, "/x", "queue_full") != 1 {
		t.Errorf("shed accounting = %v", s)
	}

	// One slot back, and the next arrival is the one that takes it: the shed caller was
	// never queued, so it holds no claim on the lane.
	gate.done("1")
	if code := <-one; code != 200 {
		t.Fatalf("released request = %d", code)
	}
	// The slot is back by the time the released request returns, so this arrival finds it.
	four := send(wrapped, "GET", "/x", "4")
	if got := gate.next(t); got != "4" {
		t.Errorf("the reclaimed slot served %q, want the next arrival", got)
	}
	gate.open()
	for _, code := range []int{<-four, <-two} {
		if code != 200 {
			t.Errorf("held request = %d, want 200", code)
		}
	}
	awaitGauge(t, i, "inflight", "/x", 0)
	s = samples(t, i)
	if gauge(s, "queued", "/x") != 0 {
		t.Errorf("lane still busy: %v", s)
	}
	if gauge(s, "requests_total", "/x") != 4 || gauge(s, "admitted_total", "/x") != 3 {
		t.Errorf("counters = %v", s)
	}
	if refused(s, "/x", "queue_timeout") != 0 || refused(s, "/x", "canceled") != 0 || refused(s, "/x", "body") != 0 {
		t.Errorf("unrelated reasons fired: %v", s)
	}
	checkAccounting(t, i, s)
}

func TestIsolationQueue(t *testing.T) {
	i, err := newIsolation("/q max=1,queue=2,wait=10s")
	if err != nil {
		t.Fatal(err)
	}
	gate := newPass()
	wrapped := i.wrap(gate)

	running := send(wrapped, "GET", "/q", "run")
	if gate.next(t) != "run" {
		t.Fatal("the first request must run")
	}
	two := send(wrapped, "GET", "/q", "2")
	awaitGauge(t, i, "queued", "/q", 1)
	three := send(wrapped, "GET", "/q", "3")
	awaitGauge(t, i, "queued", "/q", 2)

	if code := roundTrip(wrapped, isolationRequest("GET", "/q", "4")).Code; code != 503 {
		t.Fatalf("queue full = %d", code)
	}
	s := samples(t, i)
	if refused(s, "/q", "queue_full") != 1 || gauge(s, "queued_peak", "/q") != 2 || gauge(s, "queue_slots", "/q") != 2 {
		t.Errorf("queue bound = %v", s)
	}
	if n := gate.waiting(); n != 1 {
		t.Errorf("%d requests inside the handler, want only the admitted one", n)
	}

	// A released slot goes to the head of the queue, one caller at a time, and never shows
	// up as free while someone is waiting for it.
	gate.done("run")
	if code := <-running; code != 200 {
		t.Fatalf("released request = %d", code)
	}
	if got := gate.next(t); got != "2" {
		t.Errorf("handoff served %q, want the first caller in queue", got)
	}
	awaitGauge(t, i, "queued", "/q", 1)
	if got := gauge(samples(t, i), "inflight", "/q"); got != 1 {
		t.Errorf("in flight mid-handoff = %v, want the slot to stay occupied", got)
	}
	gate.done("2")
	if code := <-two; code != 200 {
		t.Fatalf("handed off request = %d", code)
	}
	if got := gate.next(t); got != "3" {
		t.Errorf("second handoff served %q, want the next in queue", got)
	}
	gate.done("3")
	if code := <-three; code != 200 {
		t.Fatalf("last queued request = %d", code)
	}
	awaitGauge(t, i, "inflight", "/q", 0)
	s = samples(t, i)
	if gauge(s, "requests_total", "/q") != 4 || gauge(s, "admitted_total", "/q") != 3 {
		t.Errorf("counters = %v", s)
	}
	if gauge(s, "wait_seconds_total", "/q") <= 0 {
		t.Errorf("queue dwell was not measured: %v", s)
	}
	checkAccounting(t, i, s)
}

func TestIsolationDwell(t *testing.T) {
	const dwell = 80 * time.Millisecond
	i, err := newIsolation(fmt.Sprintf("/d max=1,queue=1,wait=%s", dwell))
	if err != nil {
		t.Fatal(err)
	}
	gate := newPass()
	gate.now("3")
	wrapped := i.wrap(gate)

	running := send(wrapped, "GET", "/d", "run")
	if gate.next(t) != "run" {
		t.Fatal("the first request must run")
	}
	began := time.Now()
	waiter := send(wrapped, "GET", "/d", "2")
	awaitGauge(t, i, "queued", "/d", 1)

	code := <-waiter
	elapsed := time.Since(began)
	if code != 503 {
		t.Fatalf("dwell expiry = %d, want 503", code)
	}
	if elapsed < dwell {
		t.Errorf("shed after %v, want at least the %v dwell", elapsed, dwell)
	}
	if elapsed > 5*time.Second {
		t.Errorf("shed after %v, the dwell timer never fired", elapsed)
	}
	s := samples(t, i)
	if refused(s, "/d", "queue_timeout") != 1 || refused(s, "/d", "queue_full") != 0 {
		t.Errorf("dwell accounting = %v", s)
	}
	// Giving up a place must not disturb the request holding the slot.
	if gauge(s, "inflight", "/d") != 1 || gauge(s, "queued", "/d") != 0 {
		t.Errorf("lane after a dwell expiry = %v", s)
	}
	if n := gate.waiting(); n != 1 {
		t.Errorf("%d requests inside the handler, want only the admitted one", n)
	}

	// The place is free again, so the next arrival waits instead of being shed.
	next := send(wrapped, "GET", "/d", "3")
	awaitGauge(t, i, "queued", "/d", 1)
	gate.done("run")
	if code := <-running; code != 200 {
		t.Fatalf("released request = %d", code)
	}
	if code := <-next; code != 200 {
		t.Errorf("requeued request = %d, want 200", code)
	}
	awaitGauge(t, i, "inflight", "/d", 0)
	s = samples(t, i)
	if gauge(s, "queued_peak", "/d") != 1 {
		t.Errorf("queued peak = %v, want the bound of 1", gauge(s, "queued_peak", "/d"))
	}
	if gauge(s, "requests_total", "/d") != 3 || gauge(s, "admitted_total", "/d") != 2 {
		t.Errorf("counters = %v", s)
	}
	checkAccounting(t, i, s)
}

func TestIsolationCancel(t *testing.T) {
	i, err := newIsolation("/c max=1,queue=2,wait=30s")
	if err != nil {
		t.Fatal(err)
	}
	gate := newPass()
	gate.now("5")
	wrapped := i.wrap(gate)

	running := send(wrapped, "GET", "/c", "run")
	if gate.next(t) != "run" {
		t.Fatal("the first request must run")
	}
	two := send(wrapped, "GET", "/c", "2")
	awaitGauge(t, i, "queued", "/c", 1)

	// A caller that hangs up gives its place back instead of holding a queue seat nobody
	// will collect, and is answered 499 rather than adding to the shed rate.
	ctx, cancel := context.WithCancel(context.Background())
	three := sendCtx(wrapped, "GET", "/c", "3", ctx)
	awaitGauge(t, i, "queued", "/c", 2)
	if code := roundTrip(wrapped, isolationRequest("GET", "/c", "4")).Code; code != 503 {
		t.Errorf("queue full while both places are held = %d", code)
	}
	cancel()
	if code := <-three; code != 499 {
		t.Errorf("cancelled waiter = %d, want 499", code)
	}
	awaitGauge(t, i, "queued", "/c", 1)
	s := samples(t, i)
	if refused(s, "/c", "canceled") != 1 || refused(s, "/c", "queue_full") != 1 {
		t.Errorf("cancellation accounting = %v", s)
	}
	if n := gate.waiting(); n != 1 {
		t.Errorf("%d requests inside the handler, want only the admitted one", n)
	}

	// The abandoned place is usable, so a fresh arrival queues instead of being shed.
	fresh := send(wrapped, "GET", "/c", "5")
	awaitGauge(t, i, "queued", "/c", 2)
	if got := refused(samples(t, i), "/c", "queue_full"); got != 1 {
		t.Errorf("queue_full = %v after a place was reclaimed, want 1", got)
	}

	gate.done("run")
	if code := <-running; code != 200 {
		t.Fatalf("released request = %d", code)
	}
	if got := gate.next(t); got != "2" {
		t.Errorf("handoff served %q, want the head of the queue", got)
	}
	gate.done("2")
	if code := <-two; code != 200 {
		t.Fatalf("handed off request = %d", code)
	}
	if code := <-fresh; code != 200 {
		t.Errorf("request in the reclaimed place = %d, want 200", code)
	}
	awaitGauge(t, i, "inflight", "/c", 0)
	checkAccounting(t, i, samples(t, i))
}

func TestIsolationDeadline(t *testing.T) {
	const run = 60 * time.Millisecond
	seen := make(chan error, 2)
	slow := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-r.Context().Done()
		seen <- r.Context().Err()
		w.WriteHeader(504)
	})
	i, err := newIsolation(fmt.Sprintf("/t max=1,timeout=%s", run))
	if err != nil {
		t.Fatal(err)
	}
	wrapped := i.wrap(slow)

	// httptest.NewRequest carries context.Background, so only the lane deadline can fire.
	began := time.Now()
	w := roundTrip(wrapped, isolationRequest("GET", "/t", "1"))
	if got := <-seen; !errors.Is(got, context.DeadlineExceeded) {
		t.Fatalf("handler saw %v, want the lane deadline", got)
	}
	if elapsed := time.Since(began); elapsed < run || elapsed > 5*time.Second {
		t.Errorf("the handler ran %v, want the %v deadline", elapsed, run)
	}
	if w.Code != 504 {
		t.Errorf("upstream answer = %d", w.Code)
	}
	s := samples(t, i)
	if gauge(s, "inflight", "/t") != 0 || gauge(s, "admitted_total", "/t") != 1 {
		t.Errorf("the slot was not reclaimed after the deadline: %v", s)
	}
	checkAccounting(t, i, s)

	// Without a lane deadline the caller owns the context, so a client that goes away
	// mid-handler still ends the exchange and gives the slot back.
	untimed, err := newIsolation("/u max=1")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	gone := make(chan int, 1)
	go func() {
		w := httptest.NewRecorder()
		untimed.wrap(slow).ServeHTTP(w, isolated("GET", "/u", "1", ctx))
		gone <- w.Code
	}()
	awaitGauge(t, untimed, "inflight", "/u", 1)
	cancel()
	if code := <-gone; code != 504 {
		t.Errorf("cancelled caller = %d", code)
	}
	if got := <-seen; !errors.Is(got, context.Canceled) {
		t.Errorf("handler saw %v, want the caller cancellation", got)
	}
	awaitGauge(t, untimed, "inflight", "/u", 0)
	checkAccounting(t, untimed, samples(t, untimed))
}

func TestIsolationBodyCap(t *testing.T) {
	read := func(w http.ResponseWriter, r *http.Request) {
		n, err := io.Copy(io.Discard, r.Body)
		var over *http.MaxBytesError
		switch {
		case errors.As(err, &over):
			w.WriteHeader(413)
		case err != nil:
			w.WriteHeader(500)
		default:
			fmt.Fprintf(w, "%d", n)
		}
	}
	i, err := newIsolation("/b max=1,timeout=5s,body=1KiB")
	if err != nil {
		t.Fatal(err)
	}
	gate := newPass()
	saturated := i.wrap(gate)
	forwarding := i.wrap(http.HandlerFunc(read))

	running := send(saturated, "POST", "/b", "run")
	if gate.next(t) != "run" {
		t.Fatal("the first request must run")
	}
	// A declared body over the cap is shed before it can occupy a slot. Coming back 503
	// instead would mean the cap was checked behind the lane, where an oversized upload
	// still costs the concurrency it was supposed to protect.
	oversized := httptest.NewRequest("POST", "/b", strings.NewReader(strings.Repeat("x", 2048)))
	oversized.Header.Set("X-Seq", "big")
	if code := roundTrip(saturated, oversized).Code; code != 413 {
		t.Fatalf("declared body over cap = %d, want 413 ahead of admission", code)
	}
	s := samples(t, i)
	if refused(s, "/b", "body") != 1 || gauge(s, "inflight", "/b") != 1 || gauge(s, "admitted_total", "/b") != 1 {
		t.Errorf("body shed = %v", s)
	}
	gate.done("run")
	if code := <-running; code != 200 {
		t.Fatalf("released request = %d", code)
	}
	awaitGauge(t, i, "inflight", "/b", 0)

	// An unknown length cannot be checked up front, so the reader caps it while the handler
	// works. That request was admitted, so it counts as an overflow rather than a rejection,
	// and the slot still comes back.
	sneaky := httptest.NewRequest("POST", "/b", strings.NewReader(strings.Repeat("x", 4096)))
	sneaky.ContentLength = -1
	sneaky.Header.Set("X-Seq", "lied")
	if code := roundTrip(forwarding, sneaky).Code; code != 413 {
		t.Fatalf("streamed body over cap = %d, want the handler to see the cap", code)
	}
	s = samples(t, i)
	if gauge(s, "body_over_total", "/b") != 1 || refused(s, "/b", "body") != 1 {
		t.Errorf("overflow accounting = %v", s)
	}
	if gauge(s, "inflight", "/b") != 0 {
		t.Errorf("a capped body leaked the slot: %v", s)
	}

	// Under the cap the body arrives whole, and the limit stays visible for scraping.
	nine := httptest.NewRequest("POST", "/b", strings.NewReader(strings.Repeat("x", 900)))
	nine.Header.Set("X-Seq", "fits")
	w := roundTrip(forwarding, nine)
	if w.Code != 200 || w.Body.String() != "900" {
		t.Fatalf("body under cap = %d %q", w.Code, w.Body.String())
	}
	s = samples(t, i)
	if gauge(s, "body_limit_bytes", "/b") != 1024 || gauge(s, "body_over_total", "/b") != 1 {
		t.Errorf("cap reporting = %v", s)
	}
	if gauge(s, "requests_total", "/b") != 4 || gauge(s, "admitted_total", "/b") != 3 {
		t.Errorf("counters = %v", s)
	}
	checkAccounting(t, i, s)
}

func TestIsolationMetrics(t *testing.T) {
	// Eleven samples per lane, one rejection series per refusal reason.
	const reported = 11 + len(refusalNames)
	i, err := newIsolation("/m max=1,queue=1,wait=50ms;/other max=2")
	if err != nil {
		t.Fatal(err)
	}
	gate := newPass()
	gate.now("2")
	gate.now("4")
	wrapped := i.wrap(gate)

	running := send(wrapped, "GET", "/m", "1")
	if gate.next(t) != "1" {
		t.Fatal("the first request must run")
	}
	if code := <-send(wrapped, "GET", "/other", "2"); code != 200 {
		t.Fatalf("second lane = %d", code)
	}
	three := send(wrapped, "GET", "/m", "3")
	awaitGauge(t, i, "queued", "/m", 1)
	if code := <-three; code != 503 {
		t.Fatalf("dwell expiry = %d", code)
	}
	gate.done("1")
	if code := <-running; code != 200 {
		t.Fatalf("released request = %d", code)
	}
	awaitGauge(t, i, "inflight", "/m", 0)
	// /m is the narrower lane, so a path with no rule of its own is governed by it.
	if code := <-send(wrapped, "GET", "/unlisted", "4"); code != 200 {
		t.Fatalf("unlisted path = %d", code)
	}

	var body strings.Builder
	i.metrics(&body)
	first := body.String()
	if first == "" {
		t.Fatal("no samples")
	}
	// The edge's own counters carry no HELP or TYPE lines, so neither does this block, and
	// the exposition keeps a fixed shape per lane instead of one that grows with traffic.
	line := regexp.MustCompile(`^bloodline_edge_isolation_[a-z_]+(\{path="[^"]*"(,reason="[a-z_]+")?\}) (0|[1-9][0-9]*)(\.[0-9]+)?$`)
	series := map[string]int{}
	for _, text := range strings.Split(strings.TrimSuffix(first, "\n"), "\n") {
		if strings.HasPrefix(text, "#") {
			t.Fatalf("unexpected annotation %q", text)
		}
		if !line.MatchString(text) {
			t.Fatalf("sample %q is not Prometheus text exposition", text)
		}
		key, _, _ := strings.Cut(text, " ")
		series[strings.TrimPrefix(key, "bloodline_edge_isolation_")]++
	}
	if len(series) != reported*len(i.lanes) {
		t.Errorf("%d series for %d lanes, want %d each", len(series), len(i.lanes), reported)
	}
	for _, key := range []string{`inflight{path="/m"}`, `rejected_total{path="/other",reason="canceled"}`} {
		if series[key] != 1 {
			t.Errorf("%s reported %d times", key, series[key])
		}
	}
	var again strings.Builder
	i.metrics(&again)
	if again.String() != first {
		t.Error("two scrapes of an idle lane differ")
	}
	s := samples(t, i)
	if gauge(s, "requests_total", "/m") != 3 || gauge(s, "admitted_total", "/m") != 2 {
		t.Errorf("/m counters = %v", s)
	}
	if gauge(s, "requests_total", "/other") != 1 || gauge(s, "slots", "/other") != 2 || gauge(s, "queue_slots", "/other") != 0 {
		t.Errorf("/other counters = %v", s)
	}
	if gauge(s, "wait_seconds_total", "/other") != 0 {
		t.Errorf("an unsaturated lane measured a wait: %v", s)
	}
	checkAccounting(t, i, s)
}

// TestIsolationContention runs many callers through one narrow lane, some of them with
// deadlines that expire while they queue, and checks the invariants that have to hold under
// contention: the lane never exceeds its budget, every request is accounted for exactly
// once, a granted slot always reaches a handler, and nothing is left holding a slot or a
// place.
func TestIsolationContention(t *testing.T) {
	i, err := newIsolation("/s max=4,queue=24,wait=2s,timeout=2s,body=1KiB")
	if err != nil {
		t.Fatal(err)
	}
	var inside, peak, ran atomic.Int64
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ran.Add(1)
		now := inside.Add(1)
		for {
			old := peak.Load()
			if now <= old || peak.CompareAndSwap(old, now) {
				break
			}
		}
		time.Sleep(500 * time.Microsecond)
		inside.Add(-1)
		w.WriteHeader(200)
	})
	wrapped := i.wrap(handler)

	const callers = 240
	codes := make(chan int, callers)
	for n := range callers {
		ctx := context.Background()
		// Every seventh caller is impatient, so cancellation races the slot handoff.
		if n%7 == 0 {
			var stop context.CancelFunc
			ctx, stop = context.WithTimeout(ctx, 250*time.Microsecond)
			defer stop()
		}
		go func() {
			w := httptest.NewRecorder()
			wrapped.ServeHTTP(w, isolated("GET", "/s", strconv.Itoa(n), ctx))
			codes <- w.Code
		}()
	}
	seen := map[int]int{}
	for range callers {
		seen[<-codes]++
	}
	for code := range seen {
		if code != 200 && code != 503 && code != 499 {
			t.Errorf("unexpected status %d", code)
		}
	}
	t.Logf("statuses: %d admitted, %d shed, %d gone", seen[200], seen[503], seen[499])
	if seen[200] == 0 {
		t.Error("nobody was admitted")
	}
	if got := inside.Load(); got != 0 {
		t.Fatalf("%d requests still inside the handler", got)
	}
	if over := peak.Load(); over > 4 {
		t.Errorf("the lane peaked at %d concurrent requests, want at most its 4 slots", over)
	}
	s := samples(t, i)
	if gauge(s, "inflight", "/s") != 0 || gauge(s, "queued", "/s") != 0 {
		t.Errorf("the lane leaked after contention: %v", s)
	}
	if got := gauge(s, "requests_total", "/s"); got != callers {
		t.Errorf("accounted %v requests, want %d", got, callers)
	}
	if granted, ran := gauge(s, "admitted_total", "/s"), ran.Load(); granted != float64(ran) {
		t.Errorf("%v slots were granted but %d handlers ran", granted, ran)
	}
	if gauge(s, "inflight_peak", "/s") > 4 || gauge(s, "queued_peak", "/s") > 24 {
		t.Errorf("a peak exceeded the configured budget: %v", s)
	}
	checkAccounting(t, i, s)
}

// samples reads the exposition block into keys without the metric prefix.
func samples(t *testing.T, i *isolation) map[string]float64 {
	t.Helper()
	var b strings.Builder
	i.metrics(&b)
	out := map[string]float64{}
	for _, text := range strings.Split(strings.TrimSuffix(b.String(), "\n"), "\n") {
		key, raw, ok := strings.Cut(text, " ")
		if !ok {
			t.Fatalf("sample %q has no value", text)
		}
		value, err := strconv.ParseFloat(raw, 64)
		if err != nil {
			t.Fatalf("sample %q: %v", text, err)
		}
		key = strings.TrimPrefix(key, "bloodline_edge_isolation_")
		if _, twice := out[key]; twice {
			t.Fatalf("%s reported twice", key)
		}
		out[key] = value
	}
	return out
}

// awaitGauge waits for a lane sample, which is how these tests reach a given queue depth
// without sleeping on a guess about scheduling.
func awaitGauge(t *testing.T, i *isolation, name, path string, want float64) {
	t.Helper()
	key := name + `{path="` + path + `"}`
	deadline := time.Now().Add(2 * time.Second)
	for {
		got := samples(t, i)
		if got[key] == want {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("%s never reached %v: %v", key, want, got)
		}
		time.Sleep(200 * time.Microsecond)
	}
}

// checkAccounting verifies that every request on every lane landed in exactly one outcome.
func checkAccounting(t *testing.T, i *isolation, s map[string]float64) {
	t.Helper()
	for _, l := range i.lanes {
		got := gauge(s, "admitted_total", l.prefix)
		for _, reason := range refusalNames {
			got += refused(s, l.prefix, reason)
		}
		if want := gauge(s, "requests_total", l.prefix); got != want {
			t.Errorf("path %s: %v admitted plus refused, want %v requests", l.prefix, got, want)
		}
	}
}
