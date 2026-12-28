// Route scoped isolation for the edge gateway: each configured path prefix gets its own
// concurrency lane, so a route that has gone slow cannot spend the requests in flight a
// healthy route needs. See newIsolation for the spec.
package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"
)

const (
	// maxLanes bounds the route table, keeping match a short linear scan and the
	// metrics body a fixed size however many rules are configured.
	maxLanes = 64
	// maxLanePrefix bounds a rule so one long literal cannot bury the rest.
	maxLanePrefix = 256
	// The remaining limits are ceilings on the spec, not defaults. A lane wider than
	// the edge's own BLOODLINE_INFLIGHT budget cannot be reached anyway, and a queue
	// longer than this holds callers past any deadline they could still meet.
	maxLaneSlots = 65536
	maxLaneQueue = 65536
	maxLaneDwell = 60 * time.Second
	maxLaneRun   = 5 * time.Minute
	maxLaneBody  = int64(64) << 30
)

// refusal is why a request never reached the handler.
type refusal uint8

const (
	refusalQueue refusal = iota // no slot and the waiting queue was full
	refusalDwell                // no slot arrived within the queue dwell limit
	refusalGone                 // the caller went away before a slot arrived
	refusalBody                 // the request body is over the lane cap
	refusalNone                 // acquire succeeded, so nothing was refused
)

// refusalCount sizes the per-lane counters and names. refusalNone sits past it, so a
// granted slot can never be tallied as a rejection.
const refusalCount = int(refusalNone)

var refusalNames = [refusalCount]string{"queue_full", "queue_timeout", "canceled", "body"}

// status is the answer each refusal deserves. 499 is the nginx convention for a caller
// that hung up: nobody is waiting for the response, but the exchange still has to end,
// and giving it its own code keeps an abandoned caller out of the 5xx availability
// signal that queue and dwell refusals belong in.
func (r refusal) status() int {
	switch r {
	case refusalQueue, refusalDwell:
		return 503
	case refusalGone:
		return 499
	default:
		return 413
	}
}

// retry tells a caller that is being shed to come back later, and only to a caller that
// could still act on it.
func (r refusal) retry() bool { return r == refusalQueue || r == refusalDwell }

// isolation is the compiled route table. Nothing mutates it after newIsolation, so wrap
// needs no lock of its own and each lane guards only its own queue.
type isolation struct {
	lanes []*lane
	// strict governs any path the table says nothing about, so an incomplete route
	// table fails closed rather than running unbounded.
	strict *lane
}

// lane is one route's isolation budget plus the accounting for it. free is the number of
// slots nobody is holding: a handoff to a queued caller never passes through it, so
// slots-free is in flight at every moment, including mid-handoff.
type lane struct {
	prefix       string
	slots, queue int
	dwell, run   time.Duration
	body         int64
	mu           sync.Mutex
	free         int
	waiting      []*place
	inflightPeak int
	queuedPeak   int
	seen, served atomic.Uint64
	refused      [refusalCount]atomic.Uint64
	over         atomic.Uint64
	nanoseconds  atomic.Uint64
}

// place is one ticket in a lane's waiting queue. A released slot goes straight to the
// head of the queue, and a caller that gives up removes its own ticket under the same
// lock that hands slots out. So a slot is never offered to a caller that left, the queue
// never holds a stale ticket, and waiting stays bounded by queue.
type place struct {
	taken chan struct{}
	given bool
}

// newIsolation compiles a route limit spec into a table of isolation lanes.
//
// Rules are separated by ';'. A rule is a path prefix followed by comma or space
// separated fields:
//
//	/uploads max=2,queue=16,wait=2s,timeout=30s,body=32MiB
//
// The fields are:
//
//	max      concurrent requests allowed in flight on this route (required, 1..65536)
//	queue    requests allowed to wait for a slot before shedding (default 0, shed at once)
//	wait     how long a queued request may dwell before shedding (needs queue, 0..60s)
//	timeout  deadline for the handler behind the slot (0..5m, 0 inherits the edge's)
//	body     request body cap, suffixes B KiB MiB GiB TiB (default 0, uncapped)
//
// A prefix claims a path only on a segment boundary: /uploads covers /uploads and
// /uploads/part but never /uploads-extra. The longest matching prefix wins. A path that
// matches no rule is served by the narrowest rule in the spec, so list the routes you
// care about and add a '/' rule to govern everything that is left. A blank spec compiles
// to an isolation that changes nothing, which keeps BLOODLINE_ROUTE_LIMITS optional.
func newIsolation(spec string) (*isolation, error) {
	i := &isolation{}
	raw := strings.TrimSpace(spec)
	if raw == "" {
		return i, nil
	}
	seen := make(map[string]bool)
	for _, rule := range strings.Split(raw, ";") {
		if strings.TrimSpace(rule) == "" {
			return nil, errors.New("empty rule")
		}
		l, err := parseLane(rule)
		if err != nil {
			return nil, err
		}
		if seen[l.prefix] {
			return nil, fmt.Errorf("path %q appears twice", l.prefix)
		}
		seen[l.prefix] = true
		i.lanes = append(i.lanes, l)
	}
	if len(i.lanes) > maxLanes {
		return nil, fmt.Errorf("more than %d rules", maxLanes)
	}
	// Longest prefix first, so match stops at the first hit. Equal lengths are always
	// distinct paths; ordering them keeps one spec compiling to one table.
	sort.Slice(i.lanes, func(a, b int) bool {
		x, y := i.lanes[a], i.lanes[b]
		if len(x.prefix) != len(y.prefix) {
			return len(x.prefix) > len(y.prefix)
		}
		return x.prefix < y.prefix
	})
	i.strict = i.lanes[0]
	for _, l := range i.lanes[1:] {
		if narrower(l, i.strict) {
			i.strict = l
		}
	}
	return i, nil
}

// narrower orders lanes by what they permit, narrowest first: fewest slots, then the
// smallest body cap, an uncapped lane last.
func narrower(a, b *lane) bool {
	if a.slots != b.slots {
		return a.slots < b.slots
	}
	if a.body != b.body {
		return a.body != 0 && (b.body == 0 || a.body < b.body)
	}
	return a.prefix < b.prefix
}

func parseLane(rule string) (*lane, error) {
	fields := strings.FieldsFunc(rule, func(r rune) bool { return r == ',' || unicode.IsSpace(r) })
	l := &lane{}
	set := make(map[string]bool)
	for n, field := range fields {
		key, value, split := strings.Cut(field, "=")
		if n == 0 {
			if split || !boundedPath(field) {
				return nil, fmt.Errorf("rule %q must begin with a path prefix beginning with /", rule)
			}
			l.prefix = field
			continue
		}
		if !split {
			return nil, fmt.Errorf("path %q: field %q wants key=value", l.prefix, field)
		}
		if set[key] {
			return nil, fmt.Errorf("path %q: field %q appears twice", l.prefix, key)
		}
		set[key] = true
		var err error
		switch key {
		case "max":
			l.slots, err = count(value, 1, maxLaneSlots)
			l.free = l.slots
		case "queue":
			l.queue, err = count(value, 0, maxLaneQueue)
		case "wait":
			l.dwell, err = span(value, maxLaneDwell)
		case "timeout":
			l.run, err = span(value, maxLaneRun)
		case "body":
			l.body, err = bodySize(value)
		default:
			return nil, fmt.Errorf("path %q: unknown field %q", l.prefix, key)
		}
		if err != nil {
			return nil, fmt.Errorf("path %q: %q: %w", l.prefix, key, err)
		}
	}
	switch {
	case l.prefix == "":
		return nil, fmt.Errorf("rule %q wants a path prefix", rule)
	case !set["max"]:
		return nil, fmt.Errorf("path %q wants max", l.prefix)
	case l.queue > 0 && l.dwell == 0:
		return nil, fmt.Errorf("path %q: queue wants wait", l.prefix)
	case l.queue == 0 && l.dwell > 0:
		return nil, fmt.Errorf("path %q: wait wants queue", l.prefix)
	}
	return l, nil
}

// boundedPath accepts a literal path prefix that is safe to emit as a Prometheus label
// value and unambiguous inside a spec: no separators, quoting, escapes, controls or
// space. The '/' catch-all is the one prefix allowed to be a single byte.
func boundedPath(p string) bool {
	if len(p) < 1 || len(p) > maxLanePrefix || p[0] != '/' {
		return false
	}
	return !strings.ContainsAny(p, "\"\\?#{}") && strings.IndexFunc(p, func(r rune) bool { return r < 0x21 || r >= 0x7f }) < 0
}

func count(raw string, minimum, maximum int) (int, error) {
	n, err := strconv.Atoi(raw)
	if err != nil {
		return 0, errors.New("want a number")
	}
	if n < minimum || n > maximum {
		return 0, fmt.Errorf("out of range, want %d..%d", minimum, maximum)
	}
	return n, nil
}

func span(raw string, maximum time.Duration) (time.Duration, error) {
	d, err := time.ParseDuration(raw)
	if err != nil {
		return 0, errors.New("want a duration such as 250ms or 3s")
	}
	if d < 0 || d > maximum {
		return 0, fmt.Errorf("out of range, want 0..%s", maximum)
	}
	return d, nil
}

// errSize names the accepted spelling rather than the offending suffix, because "10KB"
// fails for the reason "10K" does and an operator needs the shape of a valid cap.
var errSize = errors.New("want a byte count such as 4096 or 32KiB")

var sizeUnits = []struct {
	suffix string
	scale  int64
}{
	{"TiB", 1 << 40},
	{"GiB", 1 << 30},
	{"MiB", 1 << 20},
	{"KiB", 1 << 10},
	{"B", 1},
}

// bodySize reads a byte count with an optional binary unit suffix. Decimal KB and MB are
// rejected on purpose: a cap meant as 1000 bytes and one meant as 1024 must not be
// spelled identically in a limit that sheds requests.
func bodySize(raw string) (int64, error) {
	for _, u := range sizeUnits {
		stem, suffixed := strings.CutSuffix(raw, u.suffix)
		if !suffixed {
			continue
		}
		n, err := strconv.ParseInt(stem, 10, 64)
		if err != nil {
			return 0, errSize
		}
		if n < 0 || n > maxLaneBody/u.scale {
			return 0, fmt.Errorf("out of range, want 0..%d%s", maxLaneBody/u.scale, u.suffix)
		}
		return n * u.scale, nil
	}
	n, err := strconv.ParseInt(raw, 10, 64)
	if err != nil {
		return 0, errSize
	}
	if n < 0 || n > maxLaneBody {
		return 0, fmt.Errorf("out of range, want 0..%d", maxLaneBody)
	}
	return n, nil
}

// match returns the lane governing path: the longest claimed prefix, or the narrowest
// lane for a path the table says nothing about, including a request target that is not a
// path at all.
func (i *isolation) match(path string) *lane {
	if path == "" || path[0] != '/' {
		return i.strict
	}
	for _, l := range i.lanes {
		if l.claims(path) {
			return l
		}
	}
	return i.strict
}

func (l *lane) claims(path string) bool {
	if !strings.HasPrefix(path, l.prefix) {
		return false
	}
	// A prefix ending in / already stops on a boundary. Otherwise the path has to end
	// here or continue into the next segment.
	if l.prefix[len(l.prefix)-1] == '/' {
		return true
	}
	return len(path) == len(l.prefix) || path[len(l.prefix)] == '/'
}

// acquire takes a slot for one request, waiting up to the lane's dwell limit for one to
// free up. It reports refusalNone once the caller holds the slot and owes a release, and
// a reason otherwise.
func (l *lane) acquire(ctx context.Context) refusal {
	if ctx.Err() != nil {
		return refusalGone
	}
	l.mu.Lock()
	if l.free > 0 {
		l.free--
		if held := l.slots - l.free; held > l.inflightPeak {
			l.inflightPeak = held
		}
		l.mu.Unlock()
		return refusalNone
	}
	if len(l.waiting) >= l.queue {
		l.mu.Unlock()
		return refusalQueue
	}
	p := &place{taken: make(chan struct{}, 1)}
	l.waiting = append(l.waiting, p)
	if deep := len(l.waiting); deep > l.queuedPeak {
		l.queuedPeak = deep
	}
	l.mu.Unlock()

	// Reaching here means the lane was saturated, so the wait is worth measuring.
	arrived := time.Now()
	timer := time.NewTimer(l.dwell)
	defer timer.Stop()
	select {
	case <-p.taken:
		if ctx.Err() != nil {
			l.release()
			return refusalGone
		}
		l.waited(arrived)
		return refusalNone
	case <-timer.C:
	case <-ctx.Done():
	}
	l.mu.Lock()
	if p.given {
		// The timeout raced a handoff. Transfer ownership to the next
		// waiter without running work whose waiting budget has expired.
		l.mu.Unlock()
		l.release()
		if ctx.Err() != nil {
			return refusalGone
		}
		return refusalDwell
	}
	for n, q := range l.waiting {
		if q == p {
			copy(l.waiting[n:], l.waiting[n+1:])
			last := len(l.waiting) - 1
			l.waiting[last] = nil
			l.waiting = l.waiting[:last]
			break
		}
	}
	l.mu.Unlock()
	if ctx.Err() != nil {
		return refusalGone
	}
	return refusalDwell
}

func (l *lane) waited(arrived time.Time) { l.nanoseconds.Add(uint64(time.Since(arrived))) }

// release hands the slot to the next queued caller, or returns it to the pool and leaves
// the queue empty for the next arrival to take directly.
func (l *lane) release() {
	l.mu.Lock()
	if len(l.waiting) > 0 {
		p := l.waiting[0]
		l.waiting[0] = nil
		l.waiting = l.waiting[1:]
		p.given = true
		l.mu.Unlock()
		p.taken <- struct{}{}
		return
	}
	l.free++
	l.mu.Unlock()
}

// wrap puts h behind the route table. It answers 503 with Retry-After when a lane is
// saturated, 413 when a body is over the cap, 499 when the caller has gone, and
// otherwise runs h while holding one slot, with the lane deadline on its context and its
// body capped. Health and metrics belong behind a wide rule of their own or outside the
// wrapper: the edge answers its own on the unmetered path.
//
// Lanes are chosen on the decoded r.URL.Path, the same field the edge routes and answers
// health on, so percent-encoded separators cannot claim a lane of their own.
func (i *isolation) wrap(h http.Handler) http.Handler {
	if i == nil || len(i.lanes) == 0 {
		return h
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		l := i.match(r.URL.Path)
		l.seen.Add(1)
		// A declared body over the cap is shed before it can occupy a slot. It is also
		// the only place a cap can be enforced without buffering the upload, so an
		// unknown length falls through to the reader below instead.
		if l.body > 0 && r.ContentLength > l.body {
			l.refused[refusalBody].Add(1)
			l.answer(w, refusalBody)
			return
		}
		if why := l.acquire(r.Context()); why != refusalNone {
			l.refused[why].Add(1)
			l.answer(w, why)
			return
		}
		defer l.release()
		if l.body > 0 && r.Body != nil {
			r.Body = &capped{lane: l, read: http.MaxBytesReader(w, r.Body, l.body)}
		}
		ctx := r.Context()
		if l.run > 0 {
			// The deadline bounds the handler, not the queue wait, and can only tighten
			// whatever the edge already put on the request.
			var cancel context.CancelFunc
			ctx, cancel = context.WithTimeout(ctx, l.run)
			defer cancel()
		}
		l.served.Add(1)
		h.ServeHTTP(w, r.WithContext(ctx))
	})
}

// answer writes a refusal. A caller that already hung up is answered through the same
// path so the count and the response cannot drift apart.
func (l *lane) answer(w http.ResponseWriter, why refusal) {
	h := w.Header()
	h.Set("Cache-Control", "no-store")
	if why.retry() {
		h.Set("Retry-After", "1")
	}
	w.WriteHeader(why.status())
}

// capped bounds the body a handler can read, so a client that declared a small length or
// none at all cannot stream through a lane without limit. MaxBytesReader reports the
// overflow to the handler and asks the server to drop the connection; this turns the same
// overflow into one count on the lane, wherever the handler chooses to surface it. The
// request was admitted, so it is tallied beside the rejections rather than as one.
type capped struct {
	lane *lane
	read io.ReadCloser
	kept atomic.Bool
}

func (c *capped) Read(p []byte) (int, error) {
	n, err := c.read.Read(p)
	var over *http.MaxBytesError
	if err != nil && errors.As(err, &over) && c.kept.CompareAndSwap(false, true) {
		c.lane.over.Add(1)
	}
	return n, err
}

func (c *capped) Close() error { return c.read.Close() }

// metrics writes the lane accounting in Prometheus text exposition, one block with no
// HELP or TYPE lines to match the edge's other counters, with names carrying the unit so
// the type stays inferable. Every request lands in exactly one outcome, so per path
// requests_total equals admitted_total plus the rejected_total reasons, which is what
// makes a rising queue or a shed rate attributable without joining two endpoints. The
// peaks are high-water marks for the process lifetime, because a scrape interval is far
// coarser than the burst that fills a lane. The lock covers a snapshot of one queue and
// nothing else, so a slow scrape cannot stall routing, and the body is assembled once and
// written once with a size bound by maxLanes rather than by traffic.
func (i *isolation) metrics(w io.Writer) {
	if i == nil || len(i.lanes) == 0 {
		return
	}
	var b strings.Builder
	b.Grow(48 + 384*len(i.lanes))
	for _, l := range i.lanes {
		l.mu.Lock()
		inflight, queued, heldPeak, deepPeak := l.slots-l.free, len(l.waiting), l.inflightPeak, l.queuedPeak
		l.mu.Unlock()
		label := "path=" + strconv.Quote(l.prefix)
		fmt.Fprintf(&b, "bloodline_edge_isolation_inflight{%s} %d\n", label, inflight)
		fmt.Fprintf(&b, "bloodline_edge_isolation_inflight_peak{%s} %d\n", label, heldPeak)
		fmt.Fprintf(&b, "bloodline_edge_isolation_slots{%s} %d\n", label, l.slots)
		fmt.Fprintf(&b, "bloodline_edge_isolation_queued{%s} %d\n", label, queued)
		fmt.Fprintf(&b, "bloodline_edge_isolation_queued_peak{%s} %d\n", label, deepPeak)
		fmt.Fprintf(&b, "bloodline_edge_isolation_queue_slots{%s} %d\n", label, l.queue)
		fmt.Fprintf(&b, "bloodline_edge_isolation_requests_total{%s} %d\n", label, l.seen.Load())
		fmt.Fprintf(&b, "bloodline_edge_isolation_admitted_total{%s} %d\n", label, l.served.Load())
		fmt.Fprintf(&b, "bloodline_edge_isolation_wait_seconds_total{%s} %s\n", label, seconds(l.nanoseconds.Load()))
		fmt.Fprintf(&b, "bloodline_edge_isolation_body_limit_bytes{%s} %d\n", label, l.body)
		fmt.Fprintf(&b, "bloodline_edge_isolation_body_over_total{%s} %d\n", label, l.over.Load())
		for why, name := range refusalNames {
			fmt.Fprintf(&b, "bloodline_edge_isolation_rejected_total{%s,reason=%s} %d\n", label, strconv.Quote(name), l.refused[why].Load())
		}
	}
	io.WriteString(w, b.String())
}

func seconds(nanoseconds uint64) string {
	return strconv.FormatFloat(float64(nanoseconds)/1e9, 'f', 3, 64)
}
