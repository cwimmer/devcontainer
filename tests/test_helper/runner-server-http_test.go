package main

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"testing"
	"time"
)

const connectionData = `{"instanceId":"fixture","locationServiceData":{"serviceDefinitions":[]}}`

func response(status, body string) string {
	return fmt.Sprintf("HTTP/1.1 %s\r\nContent-Length: %d\r\n\r\n%s", status, len(body), body)
}

func fixturePort(t *testing.T, serve func(net.Conn)) int {
	t.Helper()
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan struct{})
	t.Cleanup(func() {
		listener.Close()
		<-done
	})
	go func() {
		defer close(done)
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		conn.SetDeadline(time.Now().Add(2 * time.Second))
		req, err := http.ReadRequest(bufio.NewReader(conn))
		if err != nil || req.Method != "GET" || req.URL.RequestURI() != "/_apis/ConnectionData" || !req.Close {
			t.Errorf("unexpected readiness request: %v, %v", req, err)
			return
		}
		serve(conn)
	}()
	return listener.Addr().(*net.TCPAddr).Port
}

func TestProbeConnectionData(t *testing.T) {
	t.Setenv("HTTP_PROXY", "http://invalid.invalid:1")
	t.Setenv("http_proxy", "http://invalid.invalid:1")
	t.Setenv("NO_PROXY", "")
	valid := response("200 OK", connectionData)
	closeDelimited := "HTTP/1.0 200 OK\r\n\r\n" + connectionData
	exact := closeDelimited + strings.Repeat(" ", (1<<20)-len(closeDelimited))
	for _, tc := range []struct {
		name, wire   string
		ready, retry bool
	}{
		{"length", valid, true, false},
		{"header_octets", "HTTP/1.1 200 OK \xff\r\nX-Label: \xe9\r\n\r\n" + connectionData, true, false},
		{"chunked", fmt.Sprintf("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n%x\r\n%s\r\n0\r\n\r\n", len(connectionData), connectionData), true, false},
		{"close", closeDelimited, true, false},
		{"exact_limit", exact, true, false},
		{"oversized", exact + " ", false, false},
		{"unavailable", response("503 Service Unavailable", "not ready"), false, true},
		{"empty_eof", "", false, true},
		{"redirect", "HTTP/1.1 302 Found\r\nLocation: /elsewhere\r\nContent-Length: 0\r\n\r\n", false, false},
		{"interim", "HTTP/1.1 100 Continue\r\n\r\n" + valid, false, false},
		{"unsupported_status", response("404 Not Found", ""), false, false},
		{"bad_status", "HTTP/1.1 0200 OK\r\n\r\n" + connectionData, false, false},
		{"bad_reason_octet", "HTTP/1.1 200 OK\x7f\r\n\r\n" + connectionData, false, false},
		{"bad_header", "HTTP/1.1 200 OK\r\nContent-Length : 71\r\n\r\n" + connectionData, false, false},
		{"bad_header_octet", "HTTP/1.1 200 OK\r\nX-Label: \x01\r\n\r\n" + connectionData, false, false},
		{"duplicate_length", strings.Replace(valid, "\r\n\r\n", "\r\nContent-Length: 71\r\n\r\n", 1), false, false},
		{"bad_length", "HTTP/1.1 200 OK\r\nContent-Length: garbage\r\n\r\n" + connectionData, false, false},
		{"truncated", valid[:len(valid)-1], false, false},
		{"extra_data", valid + "!", false, false},
		{"length_and_chunked", strings.Replace(valid, "\r\n\r\n", "\r\nTransfer-Encoding: chunked\r\n\r\n", 1), false, false},
		{"duplicate_transfer", "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n", false, false},
		{"unsupported_transfer", "HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip\r\n\r\n" + connectionData, false, false},
		{"malformed_503", "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nContent-Length: 0\r\n\r\n", false, false},
		{"bad_json", response("200 OK", "{"), false, false},
		{"invalid_utf8", response("200 OK", strings.Replace(connectionData, "fixture", "\xff", 1)), false, false},
		{"extra_json", response("200 OK", connectionData+"{}"), false, false},
		{"missing_instance", response("200 OK", `{"locationServiceData":{"serviceDefinitions":[]}}`), false, false},
		{"empty_instance", response("200 OK", strings.Replace(connectionData, `"fixture"`, `""`, 1)), false, false},
		{"typed_instance", response("200 OK", strings.Replace(connectionData, `"fixture"`, `1`, 1)), false, false},
		{"missing_array", response("200 OK", strings.Replace(connectionData, `"serviceDefinitions"`, `"other"`, 1)), false, false},
		{"null_array", response("200 OK", strings.Replace(connectionData, `[]`, `null`, 1)), false, false},
		{"typed_array", response("200 OK", strings.Replace(connectionData, `[]`, `{}`, 1)), false, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			port := fixturePort(t, func(conn net.Conn) { io.WriteString(conn, tc.wire) })
			retry, err := probeConnectionData(context.Background(), port, time.Second)
			if tc.name == "unavailable" && (err == nil || !strings.Contains(err.Error(), "503")) {
				t.Fatalf("missing HTTP 503 diagnostic: %v", err)
			}
			if (err == nil) != tc.ready || retry != tc.retry {
				t.Fatalf("retry = %t, err = %v; want retry = %t, ready = %t", retry, err, tc.retry, tc.ready)
			}
		})
	}
}

func TestProbeDeadlines(t *testing.T) {
	for _, trickle := range []bool{false, true} {
		port := fixturePort(t, func(conn net.Conn) {
			if trickle {
				for range 100 {
					if _, err := io.WriteString(conn, "H"); err != nil {
						return
					}
					time.Sleep(15 * time.Millisecond)
				}
				return
			}
			io.Copy(io.Discard, conn)
		})
		ctx, cancel := context.WithTimeout(context.Background(), 125*time.Millisecond)
		start := time.Now()
		timeout := time.Second
		if trickle {
			cancel()
			ctx, cancel = context.WithCancel(context.Background())
			timeout = 125 * time.Millisecond
		}
		retry, err := probeConnectionData(ctx, port, timeout)
		cancel()
		if err == nil || retry == trickle || time.Since(start) > 750*time.Millisecond {
			t.Errorf("trickle=%t: retry=%t, err=%v, elapsed=%v", trickle, retry, err, time.Since(start))
		}
	}
}

func TestProbeRefusedConnection(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := listener.Addr().(*net.TCPAddr).Port
	listener.Close()
	retry, err := probeConnectionData(context.Background(), port, time.Second)
	if !retry || err == nil {
		t.Fatalf("connection refusal: retry=%t, err=%v", retry, err)
	}
}
