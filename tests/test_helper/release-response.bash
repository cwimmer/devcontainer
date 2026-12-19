#!/usr/bin/env bash
# One HTTP request per socat child; mutable fixture files live outside checkout.
set -euo pipefail

IFS= read -r -t 5 request
request="${request%$'\r'}"
printf '%s\n' "$request" >> "$FINAL_REQUESTS"
while IFS= read -r -t 5 header; do
    [[ "$header" == $'\r' || -z "$header" ]] && break
done

case "$request" in
    'GET /redirect HTTP/1.1')
        printf 'HTTP/1.1 302 Fixture\r\nLocation: /release\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'
        ;;
    'GET /release HTTP/1.1')
        printf 'HTTP/1.1 200 Fixture\r\nContent-Type: application/octet-stream\r\nContent-Length: %s\r\nConnection: close\r\n\r\n' \
            "$(wc -c < "$FINAL_RESPONSE")"
        cat "$FINAL_RESPONSE"
        ;;
    *)
        printf 'HTTP/1.1 404 Fixture\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'
        ;;
esac
