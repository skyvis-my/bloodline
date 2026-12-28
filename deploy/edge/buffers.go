// Bounded buffer retention for the edge gateway's reverse proxies.
package main

import (
	"net/http/httputil"
	"sync"
)

const (
	// bufferBytes is the size ReverseProxy allocates itself when no pool is set.
	bufferBytes = 32 << 10
	// maxBufferRetention holds one pool's worst case to 32 MiB whatever the config asks for.
	maxBufferRetention = 1 << 10
)

// A bufferPool reuses fixed-size slices for httputil.ReverseProxy. Neither method
// blocks: Get allocates when nothing is free and Put drops what it cannot keep, so
// saturation costs allocations instead of stalling a proxy or the caller's timeout.
type bufferPool struct {
	mu   sync.Mutex
	keep int
	free [][]byte
}

// newBufferPool retains at most max buffers, bounding resident memory at
// max*bufferBytes. A max above maxBufferRetention is clamped; below one it
// disables retention and every Get allocates.
func newBufferPool(max int) httputil.BufferPool {
	p := &bufferPool{}
	if max > 0 {
		p.keep = min(max, maxBufferRetention)
	}
	return p
}

// Get returns a full-length buffer, which ReverseProxy requires before it will
// reuse a slice instead of allocating its own.
func (p *bufferPool) Get() []byte {
	p.mu.Lock()
	n := len(p.free)
	var b []byte
	if n > 0 {
		b = p.free[n-1]
		// Clear the slot before shrinking: the backing array outlives the entry and
		// would otherwise pin a buffer that has already been handed out.
		p.free[n-1] = nil
		p.free = p.free[:n-1]
	}
	p.mu.Unlock()
	if b == nil {
		b = make([]byte, bufferBytes)
	}
	return b
}

// Put returns a buffer. Anything not exactly one buffer in size is left to the
// collector rather than kept, so a foreign or grown slice cannot inflate the pool.
func (p *bufferPool) Put(b []byte) {
	if cap(b) != bufferBytes {
		return
	}
	p.mu.Lock()
	if len(p.free) < p.keep {
		p.free = append(p.free, b[:bufferBytes])
	}
	p.mu.Unlock()
}
