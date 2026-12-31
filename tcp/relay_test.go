package tcp

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strconv"
	"sync"
	"syscall"
	"testing"
	"time"
)

type observation struct {
	Attempts int
	Failure  map[string]bool
}

type scenario struct {
	observation
	Constraints                              []string
	Received                                 string
	Name, Primary, Standby, Fresh, Event     string
	Request, FirstReply, NextReply, Response string
}

func TestTCP(t *testing.T) {
	files, err := filepath.Glob("../*.cue")
	if err != nil {
		t.Fatal(err)
	}
	args := append([]string{"export"}, files...)
	data, err := exec.Command("cue", append(args, "cases.cue", "-e", "tcpCases")...).CombinedOutput()
	if err != nil {
		t.Fatalf("export: %v: %s", err, data)
	}
	var cases []scenario
	if err := json.Unmarshal(data, &cases); err != nil || len(cases) == 0 {
		t.Fatalf("invalid TCP cases: %v: %s", err, data)
	}
	bin := filepath.Join(t.TempDir(), "relay")
	if log, err := exec.Command("blood", "build", "relay.main", "-o", bin).CombinedOutput(); err != nil {
		t.Fatalf("build: %v: %s", err, log)
	}
	for _, tc := range cases {
		t.Run(tc.Name, func(t *testing.T) { exercise(t, bin, tc) })
	}
}

// Keep the port bound without listening. Closing a listener before the test
// would let another process take its port and change the failure mode.
func portWithoutListener(t *testing.T) string {
	fd, err := syscall.Socket(syscall.AF_INET, syscall.SOCK_STREAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { syscall.Close(fd) })
	syscall.CloseOnExec(fd)
	if err := syscall.Bind(fd, &syscall.SockaddrInet4{Addr: [4]byte{127, 0, 0, 1}}); err != nil {
		t.Fatal(err)
	}
	addr, err := syscall.Getsockname(fd)
	if err != nil {
		t.Fatal(err)
	}
	return strconv.Itoa(addr.(*syscall.SockaddrInet4).Port)
}

func exercise(t *testing.T, bin string, tc scenario) {
	ctx, cancel := context.WithTimeout(t.Context(), 8*time.Second)
	deadline, _ := ctx.Deadline()
	var wg sync.WaitGroup
	var mu sync.Mutex
	var received string
	var listeners []net.Listener
	stop := func() {
		cancel()
		for _, ln := range listeners {
			ln.Close()
		}
		wg.Wait()
	}
	defer stop()
	backend := func(id string) string {
		if id == "1" && tc.Event == "noListener" {
			return portWithoutListener(t)
		}
		ln, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		listeners = append(listeners, ln)
		wg.Add(1)
		go func() {
			defer wg.Done()
			for {
				c, err := ln.Accept()
				if err != nil {
					if !errors.Is(err, net.ErrClosed) {
						t.Error(err)
					}
					return
				}
				c.SetDeadline(deadline)
				request, err := io.ReadAll(c)
				if err != nil || string(request) != tc.Request {
					t.Errorf("backend %s: %q, %v; want %q", id, request, err, tc.Request)
				}
				mu.Lock()
				first := received == "" && tc.Event != "noListener"
				received += id
				mu.Unlock()
				reply := tc.NextReply
				if first {
					reply = tc.FirstReply
					if tc.Event == "stall" {
						<-ctx.Done()
					}
				}
				if _, err := io.WriteString(c, reply); err != nil {
					t.Error(err)
				}
				c.Close()
			}
		}()
		return strconv.Itoa(ln.Addr().(*net.TCPAddr).Port)
	}
	cmd := exec.CommandContext(ctx, bin, backend("1"), backend("2"), tc.Primary, tc.Standby, tc.Fresh)
	var log bytes.Buffer
	cmd.Stderr = &log
	out, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		if cmd.ProcessState == nil {
			cancel()
			t.Errorf("relay: %v: %s", cmd.Wait(), &log)
		}
	}()
	r := bufio.NewScanner(out)
	if !r.Scan() {
		t.Fatal("missing listener port")
	}
	start := time.Now()
	c, err := net.DialTimeout("tcp4", "127.0.0.1:"+r.Text(), time.Until(deadline))
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetDeadline(deadline)
	if _, err := io.WriteString(c, tc.Request); err != nil {
		t.Fatal(err)
	}
	response, err := io.ReadAll(c)
	elapsed := time.Since(start)
	if err != nil || string(response) != tc.Response {
		t.Errorf("client: %q, %v; want %q", response, err, tc.Response)
	}
	var got observation
	if !r.Scan() || json.Unmarshal(r.Bytes(), &got) != nil || !reflect.DeepEqual(got, tc.observation) {
		t.Errorf("trace: %s; want %+v", r.Text(), tc.observation)
	}
	if r.Scan() || r.Err() != nil {
		t.Fatalf("unexpected output: %q, %v", r.Text(), r.Err())
	}
	if err := cmd.Wait(); err != nil {
		t.Fatalf("relay: %v: %s", err, &log)
	}
	stop()
	// Only the peers supply evidence. The relay trace is checked separately.
	if dir := os.Getenv("REVIEW_OBSERVATIONS"); dir != "" {
		facts := map[string]string{"recipients": received, "reply": string(response)}
		if tc.Event == "stall" {
			facts["elapsed"] = "early"
			if elapsed >= time.Second {
				facts["elapsed"] = "expired"
			}
		}
		data, err := json.Marshal(facts)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(dir, tc.Name+".json"), data, 0600); err != nil {
			t.Fatal(err)
		}
	}
	if received != tc.Received {
		t.Errorf("backend requests: %q; want %q", received, tc.Received)
	}
	t.Logf("matches=%v attempts=%d received=%q response=%q failure=%v", tc.Constraints, got.Attempts, received, response, got.Failure)
}
