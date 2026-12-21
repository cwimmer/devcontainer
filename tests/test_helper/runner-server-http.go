package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unicode/utf8"
)

const maxWireResponse = 1 << 20

var (
	statusLine = regexp.MustCompile(`^HTTP/1\.[01] [1-5][0-9]{2}(?: .*)?$`)
	headerName = regexp.MustCompile("^[!#$%&'*+\\-.^_`|~0-9A-Za-z]+$")
	digits     = regexp.MustCompile(`^[0-9]+$`)
)

func probeConnectionData(parent context.Context, port int, requestTimeout time.Duration) (bool, error) {
	ctx, cancel := context.WithTimeout(parent, requestTimeout)
	defer cancel()
	address := net.JoinHostPort("127.0.0.1", strconv.Itoa(port))
	conn, err := (&net.Dialer{}).DialContext(ctx, "tcp4", address)
	if err != nil {
		return true, fmt.Errorf("connect to %s: %w", address, err)
	}
	defer conn.Close()
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	defer stop()
	deadline, _ := ctx.Deadline()
	if err := conn.SetDeadline(deadline); err != nil {
		return false, fmt.Errorf("set request deadline: %w", err)
	}
	if _, err := fmt.Fprintf(conn, "GET /_apis/ConnectionData HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n", address); err != nil {
		return true, fmt.Errorf("write readiness request: %w", err)
	}

	wire, err := io.ReadAll(io.LimitReader(conn, maxWireResponse+1))
	if len(wire) > maxWireResponse {
		return false, errors.New("HTTP response exceeds 1 MiB")
	}
	if err != nil {
		var networkError net.Error
		retry := len(wire) == 0 && (errors.Is(err, syscall.ECONNRESET) ||
			errors.Is(ctx.Err(), context.DeadlineExceeded) ||
			(errors.As(err, &networkError) && networkError.Timeout()))
		return retry, fmt.Errorf("read HTTP response: %w", err)
	}
	if len(wire) == 0 {
		return true, errors.New("HTTP peer closed without a response")
	}
	return checkConnectionData(wire)
}

func checkConnectionData(wire []byte) (bool, error) {
	headers, _, complete := bytes.Cut(wire, []byte("\r\n\r\n"))
	lines := bytes.Split(headers, []byte("\r\n"))
	if !complete || !statusLine.Match(lines[0]) || !validHTTPText(lines[0]) {
		return false, errors.New("malformed HTTP status or incomplete headers")
	}
	hasLength, hasEncoding := false, false
	for _, line := range lines[1:] {
		name, value, found := bytes.Cut(line, []byte(":"))
		if !found || !headerName.Match(name) || !validHTTPText(value) {
			return false, errors.New("malformed HTTP header")
		}
		switch strings.ToLower(string(name)) {
		case "content-length":
			if hasLength || !digits.Match(bytes.Trim(value, " \t")) {
				return false, errors.New("invalid or duplicate HTTP Content-Length")
			}
			hasLength = true
		case "transfer-encoding":
			if hasEncoding || !strings.EqualFold(strings.Trim(string(value), " \t"), "chunked") {
				return false, errors.New("invalid or duplicate HTTP Transfer-Encoding")
			}
			hasEncoding = true
		}
	}
	if hasLength && hasEncoding {
		return false, errors.New("conflicting HTTP Content-Length and Transfer-Encoding")
	}
	reader := bufio.NewReader(bytes.NewReader(wire))
	resp, err := http.ReadResponse(reader, nil)
	if err != nil {
		return false, fmt.Errorf("parse HTTP response: %w", err)
	}
	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusServiceUnavailable {
		return false, fmt.Errorf("unexpected HTTP status %s", resp.Status)
	}
	// Go ignores Transfer-Encoding on HTTP/1.0. Reject it rather than
	// treating an incorrectly framed response as close-delimited.
	if hasEncoding && resp.ProtoMinor == 0 {
		return false, errors.New("HTTP/1.0 response with Transfer-Encoding")
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return false, fmt.Errorf("decode HTTP body: %w", err)
	}
	if _, err := reader.Peek(1); !errors.Is(err, io.EOF) {
		return false, errors.New("extra data after HTTP body")
	}
	if resp.StatusCode == http.StatusServiceUnavailable {
		return true, fmt.Errorf("HTTP %s", resp.Status)
	}
	if !utf8.Valid(body) {
		return false, errors.New("connection data is not UTF-8 JSON")
	}
	// Map lookup keeps endpoint key names case-sensitive, unlike struct
	// decoding, while also distinguishing a missing value from an empty array.
	var root map[string]json.RawMessage
	if err := json.Unmarshal(body, &root); err != nil {
		return false, fmt.Errorf("invalid connection-data JSON: %w", err)
	}
	var location map[string]json.RawMessage
	var instanceID string
	var definitions []json.RawMessage
	if json.Unmarshal(root["instanceId"], &instanceID) != nil || instanceID == "" ||
		json.Unmarshal(root["locationServiceData"], &location) != nil ||
		json.Unmarshal(location["serviceDefinitions"], &definitions) != nil || definitions == nil {
		return false, errors.New("connection data requires nonempty instanceId and a serviceDefinitions array")
	}
	return false, nil
}

func validHTTPText(value []byte) bool {
	// HTTP permits obs-text bytes without requiring a UTF-8 encoding.
	for _, octet := range value {
		if (octet < ' ' && octet != '\t') || octet == 0x7f {
			return false
		}
	}
	return true
}
