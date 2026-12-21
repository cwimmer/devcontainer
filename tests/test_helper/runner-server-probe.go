package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

type probeLimits struct {
	startup, request, retryInterval, shutdown, forcedWait time.Duration
}

func smokeRunnerServer(executable string, limits probeLimits) error {
	path, err := filepath.Abs(executable)
	if err != nil {
		return fmt.Errorf("Runner.Server resolve apphost: %w", err)
	}
	tempRoot, err := filepath.Abs(os.TempDir())
	if err != nil {
		return fmt.Errorf("Runner.Server resolve temporary directory: %w", err)
	}
	dir, err := os.MkdirTemp(tempRoot, "runner-server-probe-")
	if err != nil {
		return fmt.Errorf("Runner.Server create working directory: %w", err)
	}
	defer os.RemoveAll(dir)
	log, err := os.Create(filepath.Join(dir, "startup.log"))
	if err != nil {
		return fmt.Errorf("Runner.Server open startup log: %w", err)
	}
	defer log.Close()

	cmd := exec.Command(path, "--urls", "http://127.0.0.1:0")
	cmd.Dir = dir
	cmd.Env = []string{
		"PATH=/usr/local/bin:/usr/bin:/bin", "LANG=C.UTF-8",
		"HOME=" + dir, "TMPDIR=" + dir,
		"XDG_DATA_HOME=" + filepath.Join(dir, "data"),
		"XDG_CONFIG_HOME=" + filepath.Join(dir, "config"),
		"XDG_CACHE_HOME=" + filepath.Join(dir, "cache"),
		"XDG_STATE_HOME=" + filepath.Join(dir, "state"),
	}
	cmd.Stdout, cmd.Stderr = log, log
	ctx, cancel := context.WithTimeout(context.Background(), limits.startup)
	defer cancel()
	if err := cmd.Start(); err != nil {
		return withRunnerLog(fmt.Errorf("Runner.Server launch failed: %w", err), log)
	}
	child := &runnerChild{process: cmd.Process, done: make(chan struct{})}
	go func() {
		child.result = cmd.Wait()
		close(child.done)
		cancel()
	}()

	startup := awaitRunnerReadiness(ctx, child, log, limits)
	shutdown := shutdownRunner(child, limits, startup == nil)
	if err := errors.Join(startup, shutdown); err != nil {
		return withRunnerLog(err, log)
	}
	return nil
}

type runnerChild struct {
	process *os.Process
	done    chan struct{}
	result  error // Published by closing done; Wait has exactly one owner.
}

func (child *runnerChild) wait(limit time.Duration) bool {
	timer := time.NewTimer(limit)
	defer timer.Stop()
	select {
	case <-child.done:
		return true
	case <-timer.C:
		select {
		case <-child.done:
			return true
		default:
			return false
		}
	}
}

func (child *runnerChild) exitDetail() string {
	if child.result == nil {
		return "status 0"
	}
	var err *exec.ExitError
	if errors.As(child.result, &err) {
		status := err.Sys().(syscall.WaitStatus)
		if status.Signal() == syscall.SIGTERM {
			return "signal SIGTERM"
		}
		if status.Signaled() {
			return "signal " + status.Signal().String()
		}
		return fmt.Sprintf("status %d", status.ExitStatus())
	}
	return child.result.Error()
}

func awaitRunnerReadiness(ctx context.Context, child *runnerChild, log *os.File, limits probeLimits) error {
	reader := listeningLog{}
	port := 0
	var lastError error
	deadline, _ := ctx.Deadline()
	for ctx.Err() == nil && time.Now().Before(deadline) {
		if port == 0 {
			var err error
			port, err = reader.readPort(log)
			if err != nil {
				return fmt.Errorf("Runner.Server read startup log: %w", err)
			}
		}
		if port != 0 {
			retry, err := probeConnectionData(ctx, port, limits.request)
			if ctx.Err() != nil || !time.Now().Before(deadline) {
				if err != nil {
					lastError = err
				}
				break
			}
			if err == nil {
				return nil
			}
			if !retry {
				return fmt.Errorf("Runner.Server readiness failed: %w", err)
			}
			lastError = err
		}
		timer := time.NewTimer(limits.retryInterval)
		select {
		case <-timer.C:
		case <-ctx.Done():
		}
		timer.Stop()
	}
	select {
	case <-child.done:
		return fmt.Errorf("Runner.Server exited during startup with %s", child.exitDetail())
	default:
		if lastError != nil {
			return fmt.Errorf("Runner.Server readiness timed out: %w", lastError)
		}
		return errors.New("Runner.Server readiness timed out")
	}
}

type listeningLog struct {
	offset      int64
	partial     string
	discardLine bool
}

func (reader *listeningLog) readPort(log *os.File) (int, error) {
	var block [4096]byte
	size, err := log.ReadAt(block[:], reader.offset)
	if err != nil && !errors.Is(err, io.EOF) {
		return 0, err
	}
	reader.offset += int64(size)
	text := reader.partial + string(block[:size])
	for {
		line, rest, complete := strings.Cut(text, "\n")
		if !complete {
			if len(line) > len(block) {
				reader.discardLine = true
			}
			reader.partial = ""
			if !reader.discardLine {
				reader.partial = line
			}
			return 0, nil
		}
		if !reader.discardLine {
			const prefix = "Now listening on: http://127.0.0.1:"
			if value, ok := strings.CutPrefix(strings.TrimSpace(line), prefix); ok && digits.MatchString(value) {
				port, err := strconv.ParseUint(value, 10, 16)
				if err == nil && port != 0 {
					return int(port), nil
				}
			}
		}
		reader.discardLine = false
		text = rest
	}
}

func requireLiveChild(pid int) error {
	// kill(pid, 0) succeeds for zombies. Check Linux process state before
	// requesting shutdown so a pending Wait notification cannot hide an exit.
	stat, err := os.ReadFile(fmt.Sprintf("/proc/%d/stat", pid))
	if err != nil {
		return err
	}
	end := strings.LastIndexByte(string(stat), ')')
	if end < 0 || end+2 >= len(stat) {
		return errors.New("unexpected Linux process status")
	}
	switch stat[end+2] {
	case 'Z', 'X', 'x':
		return os.ErrProcessDone
	default:
		return nil
	}
}

func shutdownRunner(child *runnerChild, limits probeLimits, ready bool) error {
	state := requireLiveChild(child.process.Pid)
	if state == nil {
		state = child.process.Signal(syscall.SIGTERM)
	}
	if child.wait(limits.shutdown) {
		if state != nil {
			if ready {
				return fmt.Errorf("Runner.Server exited before requested shutdown (%s): %w", child.exitDetail(), state)
			}
			return nil
		}
		if child.result != nil {
			return fmt.Errorf("Runner.Server abnormal shutdown: %s", child.exitDetail())
		}
		return nil
	}
	killErr := child.process.Kill()
	if errors.Is(killErr, os.ErrProcessDone) {
		killErr = nil
	}
	timeout := errors.New("Runner.Server shutdown timed out; forced kill")
	if !child.wait(limits.forcedWait) {
		return errors.Join(timeout, state, killErr, errors.New("Runner.Server could not be reaped within the final wait limit"))
	}
	return errors.Join(timeout, state, killErr)
}

func withRunnerLog(err error, log *os.File) error {
	info, statErr := log.Stat()
	if statErr != nil {
		return errors.Join(err, fmt.Errorf("Runner.Server stat captured log: %w", statErr))
	}
	// Keep failed runs readable even if the server floods stdout.
	const logTail = 64 << 10
	offset := max(0, info.Size()-logTail)
	output, readErr := io.ReadAll(io.NewSectionReader(log, offset, info.Size()-offset))
	if readErr != nil {
		return errors.Join(err, fmt.Errorf("Runner.Server read captured log: %w", readErr))
	}
	if offset > 0 {
		return fmt.Errorf("%w\nRunner.Server output (last 64 KiB):\n%s", err, output)
	}
	return fmt.Errorf("%w\nRunner.Server output:\n%s", err, output)
}

func main() {
	if len(os.Args) != 2 {
		fmt.Fprintln(os.Stderr, "usage: runner-server-probe EXECUTABLE")
		os.Exit(2)
	}
	limits := probeLimits{
		startup: 30 * time.Second, request: 2 * time.Second, retryInterval: 100 * time.Millisecond,
		shutdown: 5 * time.Second, forcedWait: 5 * time.Second,
	}
	if err := smokeRunnerServer(os.Args[1], limits); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
