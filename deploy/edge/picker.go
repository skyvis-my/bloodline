package main

import (
	"fmt"
	"io"
	"sync"
	"time"
)

// The worker owns its circuit. Selection and reservation share a lock so
// simultaneous arrivals see each other's work before starting any I/O.
type picker struct {
	mu   sync.Mutex
	load []int
	next int
}

func newPicker(n int) *picker { return &picker{load: make([]int, n)} }

func (p *picker) pickReady(workers []*worker) int {
	p.mu.Lock()
	defer p.mu.Unlock()
	now := time.Now().UnixNano()
	best := -1
	for offset := range workers {
		i := (p.next + offset) % len(workers)
		w := workers[i]
		if !w.ready.Load() || now < w.until.Load() {
			continue
		}
		if best < 0 || p.load[i] < p.load[best] {
			best = i
		}
		if p.load[best] == 0 {
			break
		}
	}
	if best >= 0 {
		p.load[best]++
		p.next = (best + 1) % len(workers)
	}
	return best
}

func (p *picker) done(i int) {
	p.mu.Lock()
	p.load[i]--
	p.mu.Unlock()
}

func (p *picker) metrics(out io.Writer, workers []*worker) {
	p.mu.Lock()
	load := append([]int(nil), p.load...)
	p.mu.Unlock()
	busy := 0
	for i, n := range load {
		if n > 0 {
			busy++
		}
		ready := 0
		if workers[i].ready.Load() && time.Now().UnixNano() >= workers[i].until.Load() {
			ready = 1
		}
		fmt.Fprintf(out, "bloodline_edge_worker_inflight{id=\"%d\"} %d\nbloodline_edge_worker_ready{id=\"%d\"} %d\n", i, n, i, ready)
	}
	fmt.Fprintf(out, "bloodline_worker_utilization %.6f\n", float64(busy)/float64(max(1, len(load))))
}
