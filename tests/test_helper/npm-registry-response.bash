#!/usr/bin/env bash
# One HTTP request per socat child; registry controls live outside the checkout.
set -euo pipefail

IFS= read -r -t 5 request
request="${request%$'\r'}"
printf '%s\n' "$request" >> "$NPM_REQUESTS"
while IFS= read -r -t 5 header; do
    [[ "$header" == $'\r' || -z "$header" ]] && break
done

status="$(cat "$NPM_STATUS")"
body="$NPM_RESPONSE"
if [[ "$request" != "GET /opencode-ai HTTP/1.1" ]]; then
    status=404
fi
printf 'HTTP/1.1 %s Fixture\r\nContent-Type: application/json\r\nContent-Length: %s\r\nConnection: close\r\n\r\n' \
    "$status" "$(wc -c < "$body")"
cat "$body"
