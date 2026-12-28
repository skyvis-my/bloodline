// Run only inside the isolated 128 MiB cgroup created by tests/catalog_pressure.sh.
// A second process exercises shared pressure without adding test routes to the API.
package main

import (
	"bufio"
	"fmt"
	"io"
	"net"
	"os"
	"runtime"
	"runtime/debug"
	"strconv"
	"strings"
	"time"
)

const (
	mib = 1 << 20
	// The hard limit, ceiling and burst targets mirror the container flags and
	// catalog arguments in tests/catalog_pressure.sh.
	hardMiB     = 128
	ceiling     = 8
	burstCount  = 3
	moderateMiB = 100 // above the 75% cut
	criticalMiB = 117 // above the 90% pause
	sampleMS    = 250
	settle      = 700 * time.Millisecond
	// Admission resumes below 65% of the limit, so settling back under that
	// only proves the sampler woke. This bound proves the charge came back.
	postRecoveryMiB = 48
	creepMiB        = 8
)

func peek(name string) (int, bool) {
	b, err := os.ReadFile("/sys/fs/cgroup/memory." + name)
	if err != nil {
		return 0, false
	}
	n, err := strconv.Atoi(strings.TrimSpace(string(b)))
	if err != nil {
		return 0, false
	}
	return n, true
}

func read(name string) int {
	n, ok := peek(name)
	if !ok {
		panic("unreadable memory." + name)
	}
	return n
}

// counters returns the recorded oom and oom_kill totals. Engines that hide the
// container's own cgroup expose neither line.
func counters() (oom int, kill int, ok bool) {
	b, err := os.ReadFile("/sys/fs/cgroup/memory.events")
	if err != nil {
		return 0, 0, false
	}
	seen := 0
	for _, line := range strings.Split(string(b), "\n") {
		key, value, found := strings.Cut(line, " ")
		if !found {
			continue
		}
		n, err := strconv.Atoi(strings.TrimSpace(value))
		if err != nil {
			continue
		}
		switch key {
		case "oom":
			oom, seen = n, seen+1
		case "oom_kill":
			kill, seen = n, seen+1
		}
	}
	return oom, kill, seen == 2
}

// requireNoOOM fails at the first recorded kill instead of at the ceiling.
func requireNoOOM(at string) {
	oom, kill, ok := counters()
	if ok && (oom != 0 || kill != 0) {
		panic(fmt.Sprintf("%s: cgroup recorded oom=%d oom_kill=%d", at, oom, kill))
	}
}

func dial() net.Conn {
	c, err := net.DialTimeout("tcp", "127.0.0.1:18670", time.Second)
	if err != nil {
		panic(err)
	}
	return c
}

func ready(c net.Conn) bool {
	c.SetDeadline(time.Now().Add(2 * time.Second))
	if _, err := fmt.Fprint(c, "GET /health/ready HTTP/1.1\r\nHost: localhost\r\n\r\n"); err != nil {
		return false
	}
	r := bufio.NewReader(c)
	status, err := r.ReadString('\n')
	if err != nil {
		return false
	}
	if !strings.Contains(status, " 200 ") {
		panic(status)
	}
	for {
		line, err := r.ReadString('\n')
		if err != nil {
			panic(err)
		}
		if line == "\r\n" {
			break
		}
	}
	body := make([]byte, 5)
	if _, err := io.ReadFull(r, body); err != nil {
		panic(err)
	}
	return string(body) == "ready"
}

func closeAll(conns []net.Conn) {
	for _, c := range conns {
		c.Close()
	}
}

// admitted opens count fresh sockets, all of which must be served.
func admitted(count int, at string) []net.Conn {
	out := make([]net.Conn, 0, count)
	for range count {
		c := dial()
		if !ready(c) {
			closeAll(out)
			c.Close()
			panic(fmt.Sprintf("%s: socket refused while admission should allow it", at))
		}
		out = append(out, c)
	}
	return out
}

func refused() bool {
	c := dial()
	defer c.Close()
	return !ready(c)
}

// climb opens fresh sockets until one is turned away, then releases them all.
func climb(max int) int {
	var held []net.Conn
	for len(held) < max {
		c := dial()
		if !ready(c) {
			c.Close()
			break
		}
		held = append(held, c)
	}
	closeAll(held)
	return len(held)
}

type ramp struct{ blocks [][]byte }

func (r *ramp) fill(targetMiB int) {
	for read("current") < targetMiB*mib {
		if len(r.blocks) >= 116 {
			panic("unexpected accounting")
		}
		b := make([]byte, mib)
		for i := 0; i < len(b); i += 4096 {
			b[i] = 1
		}
		r.blocks = append(r.blocks, b)
	}
	runtime.KeepAlive(r.blocks)
}

func (r *ramp) release() {
	runtime.KeepAlive(r.blocks)
	r.blocks = nil
	debug.FreeOSMemory()
}

// burst drives one short ramp through the cut and the pause, keeping the
// keep-alive socket served the whole time.
func burst(r *ramp, live net.Conn, cycle int) int {
	r.fill(moderateMiB)
	time.Sleep(settle)
	held := admitted(ceiling/2-1, fmt.Sprintf("burst %d at %d MiB", cycle, moderateMiB))
	if !refused() {
		closeAll(held)
		panic(fmt.Sprintf("burst %d: socket admitted above 75 percent", cycle))
	}
	if !ready(live) {
		panic(fmt.Sprintf("burst %d: keep-alive lost above 75 percent", cycle))
	}
	closeAll(held)
	r.fill(criticalMiB)
	time.Sleep(settle)
	refusals := 0
	for range 2 {
		if !refused() {
			panic(fmt.Sprintf("burst %d: new connection admitted under critical pressure", cycle))
		}
		refusals++
	}
	if !ready(live) {
		panic(fmt.Sprintf("burst %d: existing connection lost under critical pressure", cycle))
	}
	return refusals
}

// drain returns the charge to the operating system and reports how far
// admission reopened during the fall and the usage it settles at.
func drain(r *ramp, cycle int) (opened int, low int) {
	// The gate cannot restore a slot before the charge is released, so the
	// recovery ramp is measured from the start of the release, not from climb.
	started := time.Now()
	r.release()
	opened = climb(ceiling)
	elapsed := time.Since(started).Milliseconds()
	// The gate restores one slot per sample at most. A burst that ends between
	// two samples therefore cannot reopen the ceiling, only the ramp can.
	if allowed := int(elapsed/sampleMS) + 2; opened > allowed {
		panic(fmt.Sprintf("burst %d: admission reopened %d slots in %d ms, above the one per %d ms ramp",
			cycle, opened, elapsed, sampleMS))
	}
	deadline := time.Now().Add(4 * time.Second)
	reached := false
	for {
		requireNoOOM(fmt.Sprintf("burst %d release", cycle))
		low = read("current") / mib
		if low <= postRecoveryMiB {
			reached = true
			break
		}
		if time.Now().After(deadline) {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	if !reached {
		panic(fmt.Sprintf("burst %d: usage stayed at %d MiB after release", cycle, low))
	}
	// A dip the charge climbs straight back out of is not bounded recovery.
	time.Sleep(settle)
	low = read("current") / mib
	if low > postRecoveryMiB {
		panic(fmt.Sprintf("burst %d: usage climbed back to %d MiB after release", cycle, low))
	}
	return opened, low
}

// restore waits for the gate to climb back to the startup ceiling, then proves
// it still refuses one socket past it.
func restore(live net.Conn, cycle int) {
	deadline := time.Now().Add(5 * time.Second)
	for {
		if !ready(live) {
			panic(fmt.Sprintf("burst %d: keep-alive lost during recovery", cycle))
		}
		held := make([]net.Conn, 0, ceiling-1)
		short := false
		for range ceiling - 1 {
			c := dial()
			if !ready(c) {
				c.Close()
				short = true
				break
			}
			held = append(held, c)
		}
		if !short {
			over := refused()
			closeAll(held)
			if !over {
				panic(fmt.Sprintf("burst %d: socket admitted past the %d slot ceiling", cycle, ceiling))
			}
			return
		}
		closeAll(held)
		if time.Now().After(deadline) {
			panic(fmt.Sprintf("burst %d: admission did not recover", cycle))
		}
		requireNoOOM(fmt.Sprintf("burst %d recovery", cycle))
		time.Sleep(100 * time.Millisecond)
	}
}

func main() {
	if read("max") != hardMiB*mib {
		panic("requires the isolated 128 MiB test container")
	}
	if _, _, ok := counters(); !ok {
		fmt.Println("note: memory.events is hidden, so the summary reports no OOM counters")
	}
	live := dial()
	defer live.Close()
	if !ready(live) {
		panic("startup")
	}
	var r ramp
	refusals := 0
	reopened := 0
	first := 0
	for cycle := 1; cycle <= burstCount; cycle++ {
		refusals += burst(&r, live, cycle)
		opened, low := drain(&r, cycle)
		if cycle == 1 {
			first = low
		} else if low > first+creepMiB {
			panic(fmt.Sprintf("burst %d: usage settled %d MiB above the first burst", cycle, low-first))
		}
		restore(live, cycle)
		if opened > reopened {
			reopened = opened
		}
		fmt.Printf("burst %d: held %d of %d at %d MiB, paused at %d MiB, fell back to %d MiB, reopened %d\n",
			cycle, ceiling/2, ceiling, moderateMiB, criticalMiB, low, opened)
	}
	requireNoOOM("final")
	peak := "na"
	if used, ok := peek("peak"); ok {
		if used >= hardMiB*mib {
			panic("cgroup memory peaked at the hard limit")
		}
		peak = strconv.Itoa(used / mib)
	}
	oom, kill, ok := counters()
	oomLabel, killLabel := "na", "na"
	if ok {
		oomLabel, killLabel = strconv.Itoa(oom), strconv.Itoa(kill)
	}
	fmt.Printf("PASS bursts=%d refused=%d reopened_max=%d peak_mib=%s oom=%s oom_kill=%s\n",
		burstCount, refusals, reopened, peak, oomLabel, killLabel)
}
