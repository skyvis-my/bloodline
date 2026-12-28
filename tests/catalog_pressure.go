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

const mib = 1 << 20

func read(name string) int {
	b, err := os.ReadFile("/sys/fs/cgroup/memory." + name)
	if err != nil {
		panic(err)
	}
	n, err := strconv.Atoi(strings.TrimSpace(string(b)))
	if err != nil {
		panic(err)
	}
	return n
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

func main() {
	if read("max") != 128*mib {
		panic("requires the isolated 128 MiB test container")
	}
	live := dial()
	defer live.Close()
	if !ready(live) {
		panic("startup")
	}
	var blocks [][]byte
	fill := func(target int) {
		for read("current") < target*mib {
			if len(blocks) >= 116 {
				panic("unexpected accounting")
			}
			b := make([]byte, mib)
			for i := 0; i < len(b); i += 4096 {
				b[i] = 1
			}
			blocks = append(blocks, b)
		}
		time.Sleep(time.Second)
	}
	fill(100)
	var held []net.Conn
	for range 3 {
		c := dial()
		if !ready(c) {
			panic("admitted fewer than four under moderate pressure")
		}
		held = append(held, c)
	}
	extra := dial()
	if ready(extra) {
		panic("fifth socket admitted above 75 percent")
	}
	extra.Close()
	for _, c := range held {
		c.Close()
	}
	fill(117)
	fresh := dial()
	if ready(fresh) {
		panic("new connection admitted under critical pressure")
	}
	fresh.Close()
	if !ready(live) {
		panic("existing connection lost")
	}
	runtime.KeepAlive(blocks)
	blocks = nil
	debug.FreeOSMemory()
	time.Sleep(time.Second)
	next := dial()
	defer next.Close()
	if !ready(next) {
		panic("admission did not recover")
	}
	fmt.Println("Admission fell from eight to four to zero, preserved keep-alive and recovered")
}
