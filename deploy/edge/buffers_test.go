package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
	"runtime"
	"strings"
	"sync"
	"testing"
)

func retained(p *bufferPool) int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return len(p.free)
}

func TestBufferPoolReuse(t *testing.T) {
	p := newBufferPool(2)
	first := p.Get()
	if len(first) != bufferBytes || cap(first) != bufferBytes {
		t.Fatalf("Get handed back %d of %d bytes", len(first), cap(first))
	}
	// A shortened slice must return to the pool at full length.
	p.Put(first[:8])
	second := p.Get()
	if &second[0] != &first[0] || len(second) != bufferBytes {
		t.Fatal("buffer not reused at full length")
	}
	// With nothing free, Get allocates instead of returning an empty slice, which
	// would make ReverseProxy size its own buffer.
	other := p.Get()
	if &other[0] == &second[0] || len(other) == 0 {
		t.Fatal("same buffer handed out twice")
	}
}

func TestBufferPoolRetention(t *testing.T) {
	for _, want := range []struct{ max, keep int }{
		{-1, 0}, {0, 0}, {1, 1}, {256, 256}, {maxBufferRetention + 8, maxBufferRetention},
	} {
		if got := newBufferPool(want.max).(*bufferPool).keep; got != want.keep {
			t.Fatalf("max %d keeps %d buffers, want %d", want.max, got, want.keep)
		}
	}
	p := newBufferPool(3)
	held := make([][]byte, 6)
	for i := range held {
		held[i] = p.Get()
	}
	for _, b := range held {
		p.Put(b)
	}
	if got := retained(p.(*bufferPool)); got != 3 {
		t.Fatalf("retained %d of a 3 buffer cap", got)
	}
	// The cap holds over repeated traffic, not only the first round.
	for range 20 {
		p.Put(p.Get())
	}
	if got := retained(p.(*bufferPool)); got != 3 {
		t.Fatalf("retention drifted to %d", got)
	}
	// A pool without retention still satisfies the contract on every Get.
	dropped := newBufferPool(0)
	used := dropped.Get()
	dropped.Put(used)
	if got := dropped.Get(); &got[0] == &used[0] || retained(dropped.(*bufferPool)) != 0 {
		t.Fatal("zero cap retained a buffer")
	}
}

func TestBufferPoolRejectsForeignSizes(t *testing.T) {
	p := newBufferPool(4)
	for _, b := range [][]byte{
		nil,
		{},
		make([]byte, bufferBytes-1),
		make([]byte, bufferBytes+1),
		make([]byte, 4*bufferBytes),
		make([]byte, 2, 2*bufferBytes),
	} {
		p.Put(b)
	}
	if got := retained(p.(*bufferPool)); got != 0 {
		t.Fatalf("retained %d foreign buffers", got)
	}
	p.Put(make([]byte, bufferBytes))
	if retained(p.(*bufferPool)) != 1 {
		t.Fatal("exact size buffer rejected")
	}
}

func TestBufferPoolShared(t *testing.T) {
	p := newBufferPool(4)
	var wg sync.WaitGroup
	for id := range 32 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			// A per-goroutine stamp over the whole buffer: any second holder of the
			// same slice shows up as a byte that is not ours.
			stamp := byte('a' + id%26)
			for range 50 {
				b := p.Get()
				for i := range b {
					b[i] = stamp
				}
				runtime.Gosched()
				for i := range b {
					if b[i] != stamp {
						t.Error("buffer handed to another caller")
						break
					}
				}
				p.Put(b)
			}
		}()
	}
	wg.Wait()
	if got := retained(p.(*bufferPool)); got > 4 {
		t.Fatalf("retained %d buffers over a cap of 4", got)
	}
}

// A counting wrapper, driven one request at a time, so the number of distinct
// buffers the proxy needed reveals whether returned buffers are actually reused.
type countingPool struct {
	httputil.BufferPool
	gets, puts int
	seen       map[*byte]bool
}

func (c *countingPool) Get() []byte {
	b := c.BufferPool.Get()
	c.gets++
	c.seen[&b[0]] = true
	return b
}

func (c *countingPool) Put(b []byte) {
	c.puts++
	c.BufferPool.Put(b)
}

// stubWorker answers in process: the proxy still copies a real response body
// through the pool, but the test owns no sockets.
type stubWorker struct {
	body string
	read int64
}

func (s *stubWorker) RoundTrip(r *http.Request) (*http.Response, error) {
	got, err := io.ReadAll(r.Body)
	if err != nil {
		return nil, err
	}
	s.read = int64(len(got))
	return &http.Response{
		StatusCode:    200,
		ProtoMajor:    1,
		ProtoMinor:    1,
		ContentLength: int64(len(s.body)),
		Header:        make(http.Header),
		Body:          io.NopCloser(strings.NewReader(s.body)),
	}, nil
}

func TestBufferPoolThroughReverseProxy(t *testing.T) {
	body := strings.Repeat("bloodline", 40_000)
	worker := &stubWorker{body: body}
	u, err := url.Parse("http://worker.local")
	if err != nil {
		t.Fatal(err)
	}
	pool := &countingPool{BufferPool: newBufferPool(2), seen: map[*byte]bool{}}
	proxy := &httputil.ReverseProxy{
		Transport:  worker,
		BufferPool: pool,
		Rewrite:    func(p *httputil.ProxyRequest) { p.SetURL(u) },
	}
	for range 5 {
		rec := httptest.NewRecorder()
		proxy.ServeHTTP(rec, httptest.NewRequest("POST", "/", strings.NewReader(body)))
		if rec.Code != 200 || rec.Body.String() != body {
			t.Fatalf("tunnel returned %d with %d bytes", rec.Code, rec.Body.Len())
		}
		if worker.read != int64(len(body)) {
			t.Fatalf("worker read %d of %d request bytes", worker.read, len(body))
		}
	}
	// Sequential copies must need one buffer, and none may stay out of the pool.
	if pool.gets != pool.puts {
		t.Fatalf("%d gets against %d puts", pool.gets, pool.puts)
	}
	if len(pool.seen) != 1 {
		t.Fatalf("%d distinct buffers across %d copies", len(pool.seen), pool.gets)
	}
	if got := retained(pool.BufferPool.(*bufferPool)); got != 1 {
		t.Fatalf("retained %d buffers, want the single reused one", got)
	}
}
