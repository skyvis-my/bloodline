package main

import (
	"strings"
	"sync"
	"testing"
)

func TestPickerReservesBeforeReturning(t *testing.T) {
	workers := []*worker{{}, {}, {}}
	for _, w := range workers {
		w.ready.Store(true)
	}
	p := newPicker(len(workers))
	for i := range 6 {
		if got := p.pickReady(workers); got != i%3 {
			t.Fatalf("pick %d: %d", i, got)
		}
	}
	p.done(1)
	p.done(1)
	var out strings.Builder
	p.metrics(&out, workers)
	if !strings.Contains(out.String(), "bloodline_worker_utilization 0.666667\n") {
		t.Fatal(out.String())
	}
	workers[1].ready.Store(false)
	var wg sync.WaitGroup
	for range 60 {
		wg.Go(func() {
			if i := p.pickReady(workers); i == 1 || i < 0 {
				t.Errorf("unexpected worker %d", i)
			}
		})
	}
	wg.Wait()
	if p.load[0] != 32 || p.load[1] != 0 || p.load[2] != 32 {
		t.Fatal(p.load)
	}
}
