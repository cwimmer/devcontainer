package main

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

func TestMain(m *testing.M) {
	if scenario, child := strings.CutPrefix(filepath.Base(os.Args[0]), "fixture-"); child {
		os.Exit(serveFixture(scenario))
	}
	os.Exit(m.Run())
}

func serveFixture(scenario string) int {
	events, err := os.Create(os.Args[0] + ".events")
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 90
	}
	defer events.Close()
	cwd, _ := os.Getwd()
	fmt.Fprintln(events, os.Getpid())
	fmt.Fprintln(events, cwd)
	fmt.Println("fixture log:", scenario)
	if len(os.Args) != 3 || os.Args[1] != "--urls" || os.Args[2] != "http://127.0.0.1:0" ||
		os.Getenv("HOME") != cwd || os.Getenv("TMPDIR") != cwd ||
		os.Getenv("RUNNER_SERVER_APP_JSON_SETTINGS_FILE") != "" || os.Getenv("ASPNETCORE_ENVIRONMENT") != "" {
		fmt.Fprintln(os.Stderr, "fixture received incorrect launch settings")
		return 91
	}
	for key, leaf := range map[string]string{
		"XDG_DATA_HOME": "data", "XDG_CONFIG_HOME": "config",
		"XDG_CACHE_HOME": "cache", "XDG_STATE_HOME": "state",
	} {
		if os.Getenv(key) != filepath.Join(cwd, leaf) {
			fmt.Fprintln(os.Stderr, "fixture received incorrect", key)
			return 92
		}
	}
	if scenario == "early" {
		return 23
	}
	if scenario == "zero" {
		return 0
	}
	var terminated chan os.Signal
	switch scenario {
	case "ignore":
		signal.Ignore(syscall.SIGTERM)
	case "direct":
		signal.Reset(syscall.SIGTERM)
	default:
		terminated = make(chan os.Signal, 1)
		signal.Notify(terminated, syscall.SIGTERM)
		defer signal.Stop(terminated)
	}
	if scenario == "silent" {
		<-terminated
		return 0
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 93
	}
	defer listener.Close()
	if scenario == "graceful" {
		fmt.Println("Now listening on: http://0.0.0.0:1")
		fmt.Print("Now listening on: http://127.")
		time.Sleep(35 * time.Millisecond)
		fmt.Printf("0.0.1:%d\n", listener.Addr().(*net.TCPAddr).Port)
	} else {
		fmt.Println("Now listening on: http://" + listener.Addr().String())
	}
	go func() {
		for request := 0; ; request++ {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			conn.SetDeadline(time.Now().Add(time.Second))
			req, err := http.ReadRequest(bufio.NewReader(conn))
			if err == nil && req.URL.RequestURI() == "/_apis/ConnectionData" {
				wire, status := response("200 OK", connectionData), "200"
				switch {
				case scenario == "persistent" || (scenario == "retry" && request == 0):
					wire, status = response("503 Service Unavailable", ""), "503"
				case scenario == "malformed" && request == 0:
					wire, status = "HTTP/1.1 200 OK\r\nbad header\r\n\r\n", "malformed"
				}
				fmt.Fprintln(events, status)
				io.WriteString(conn, wire)
			}
			conn.Close()
		}
	}()
	if scenario == "handler" {
		<-terminated
		return 23
	}
	<-terminated
	return 0
}

func fixtureApphost(t *testing.T, scenario string) string {
	t.Helper()
	self, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "fixture-"+scenario)
	if err := os.Symlink(self, path); err != nil {
		t.Fatal(err)
	}
	return path
}

func runFixture(t *testing.T, scenario string, want ...string) []string {
	t.Helper()
	executable := fixtureApphost(t, scenario)
	limits := probeLimits{700 * time.Millisecond, 150 * time.Millisecond, 25 * time.Millisecond, 200 * time.Millisecond, 300 * time.Millisecond}
	start := time.Now()
	err := smokeRunnerServer(executable, limits)
	if scenario == "persistent" && !persistentRetryError(err) {
		t.Errorf("expected readiness timeout with last request error, got %v", err)
	}
	if len(want) == 0 && err != nil {
		t.Fatal(err)
	}
	for _, detail := range want {
		if err == nil || !strings.Contains(err.Error(), detail) {
			t.Errorf("want %q in probe failure, got %v", detail, err)
		}
	}
	if time.Since(start) > 2*time.Second {
		t.Errorf("probe exceeded combined budgets with slack: %v", time.Since(start))
	}
	bytes, readErr := os.ReadFile(executable + ".events")
	if readErr != nil {
		t.Fatal(readErr)
	}
	events := strings.Split(strings.TrimSpace(string(bytes)), "\n")
	pid, parseErr := strconv.Atoi(events[0])
	if parseErr != nil || len(events) < 2 {
		t.Fatalf("missing fixture PID or cwd: %q", bytes)
	}
	if err := syscall.Kill(pid, 0); !errors.Is(err, syscall.ESRCH) {
		t.Errorf("child %d was not reaped: %v", pid, err)
	}
	if _, err := os.Stat(events[1]); !errors.Is(err, os.ErrNotExist) {
		t.Errorf("private cwd %q was not cleaned: %v", events[1], err)
	}
	return events[2:]
}

func TestRunnerServerGraceful(t *testing.T) {
	t.Setenv("RUNNER_SERVER_APP_JSON_SETTINGS_FILE", "/nonexistent")
	t.Setenv("ASPNETCORE_ENVIRONMENT", "ProductionOverride")
	if got := runFixture(t, "graceful"); strings.Join(got, ",") != "200" {
		t.Fatalf("requests: %v", got)
	}
}

func TestRunnerServerLaunchAndEarlyExit(t *testing.T) {
	if err := smokeRunnerServer(filepath.Join(t.TempDir(), "missing"), probeLimits{}); err == nil || !strings.Contains(err.Error(), "launch") {
		t.Fatalf("want launch failure, got %v", err)
	}
	runFixture(t, "early", "startup", "status 23", "fixture log: early")
}

func persistentRetryError(err error) bool {
	if err == nil {
		return false
	}
	line, _, _ := strings.Cut(err.Error(), "\n")
	cause, ok := strings.CutPrefix(line, "Runner.Server readiness timed out: ")
	if !ok {
		return false
	}
	// The final request may hit the startup deadline before receiving the 503.
	if cause == "HTTP 503 Service Unavailable" {
		return true
	}
	request := strings.HasPrefix(cause, "connect to ") ||
		strings.HasPrefix(cause, "read HTTP response: ") ||
		strings.HasPrefix(cause, "write readiness request: ")
	return request && (errors.Is(err, context.DeadlineExceeded) ||
		errors.Is(err, os.ErrDeadlineExceeded) || errors.Is(err, net.ErrClosed))
}

func TestPersistentRetryError(t *testing.T) {
	timeout := func(cause error) error {
		return fmt.Errorf("Runner.Server readiness timed out: %w\nRunner.Server output:\nfixture log: persistent", cause)
	}
	for _, tc := range []struct {
		err  error
		want bool
	}{
		{timeout(errors.New("HTTP 503 Service Unavailable")), true},
		{timeout(fmt.Errorf("connect to 127.0.0.1:80: %w", context.DeadlineExceeded)), true},
		{timeout(fmt.Errorf("read HTTP response: %w", os.ErrDeadlineExceeded)), true},
		{timeout(fmt.Errorf("write readiness request: %w", net.ErrClosed)), true},
		{nil, false},
		{errors.New("Runner.Server readiness timed out"), false},
		{timeout(os.ErrDeadlineExceeded), false},
		{timeout(errors.New("HTTP 404 Not Found")), false},
		{errors.New("Runner.Server readiness timed out\nRunner.Server output:\nHTTP 503"), false},
	} {
		if got := persistentRetryError(tc.err); got != tc.want {
			t.Errorf("persistentRetryError(%v) = %t, want %t", tc.err, got, tc.want)
		}
	}
}

func TestRunnerServerRetry(t *testing.T) {
	if got := runFixture(t, "retry"); strings.Join(got, ",") != "503,200" {
		t.Fatalf("requests: %v", got)
	}
	got := runFixture(t, "persistent", "fixture log: persistent")
	if len(got) < 2 {
		t.Fatalf("only %d requests before timeout", len(got))
	}
	for _, status := range got {
		if status != "503" {
			t.Fatalf("persistent fixture responses: %v", got)
		}
	}
	runFixture(t, "silent", "timed out", "fixture log: silent")
}

func TestRunnerServerTerminalReadiness(t *testing.T) {
	if got := runFixture(t, "malformed", "malformed HTTP", "fixture log: malformed"); strings.Join(got, ",") != "malformed" {
		t.Fatalf("unexpected retries: %v", got)
	}
}

func TestRunnerServerPrematureExit(t *testing.T) {
	runFixture(t, "zero", "startup", "status 0", "fixture log: zero")
	log, err := os.Create(filepath.Join(t.TempDir(), "output"))
	if err != nil {
		t.Fatal(err)
	}
	defer log.Close()
	process := exec.Command("/bin/sh", "-c", "echo fixture before shutdown; read -r finish; exit 0")
	process.Stdout = log
	trigger, err := process.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	defer trigger.Close()
	if err := process.Start(); err != nil {
		t.Fatal(err)
	}
	child := &runnerChild{process: process.Process, done: make(chan struct{})}
	waitStarted := false
	defer func() {
		if !waitStarted {
			process.Process.Kill()
			process.Wait()
		}
	}()
	port := fixturePort(t, func(conn net.Conn) { io.WriteString(conn, response("200 OK", connectionData)) })
	if retry, err := probeConnectionData(context.Background(), port, time.Second); retry || err != nil {
		t.Fatalf("test server did not become ready: %v", err)
	}
	// Exit after valid HTTP data but before the supervisor requests shutdown.
	// Delay Wait until the kernel has exposed the otherwise-unreported exit.
	trigger.Close()
	deadline := time.Now().Add(time.Second)
	for {
		stat, err := os.ReadFile(fmt.Sprintf("/proc/%d/stat", process.Process.Pid))
		if err != nil {
			t.Fatal(err)
		}
		if strings.Contains(string(stat), ") Z ") {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("child did not exit")
		}
		time.Sleep(time.Millisecond)
	}
	if err := requireLiveChild(process.Process.Pid); err == nil {
		t.Fatal("unreaped zombie treated as live")
	}
	waitStarted = true
	go func() {
		child.result = process.Wait()
		close(child.done)
	}()
	limits := probeLimits{shutdown: time.Second, forcedWait: time.Second}
	err = shutdownRunner(child, limits, true)
	if err == nil || !strings.Contains(withRunnerLog(err, log).Error(), "fixture before shutdown") ||
		!strings.Contains(err.Error(), "before requested shutdown (status 0)") {
		t.Fatalf("want premature zero exit with diagnostics and log, got %v", err)
	}
	if err := syscall.Kill(process.Process.Pid, 0); !errors.Is(err, syscall.ESRCH) {
		t.Fatalf("premature child was not reaped: %v", err)
	}
}

func TestRunnerServerShutdown(t *testing.T) {
	for _, tc := range []struct{ scenario, diagnostic string }{
		{"direct", "SIGTERM"},
		{"handler", "status 23"},
		{"ignore", "forced kill"},
	} {
		t.Run(tc.scenario, func(t *testing.T) {
			if got := runFixture(t, tc.scenario, "shutdown", tc.diagnostic, "fixture log: "+tc.scenario); strings.Join(got, ",") != "200" {
				t.Fatalf("requests: %v", got)
			}
		})
	}
}
