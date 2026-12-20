#!/usr/bin/env bash
set -euo pipefail

awk '
/^[[:space:]]*(#|$)/ { next }
{
    # Count declarations in logical instructions, including continued ARGs.
    sub(/\r$/, "")
    if (sub(/\\[ \t]*$/, "")) {
        pending = pending $0
        next
    }
    $0 = pending $0
    pending = ""
}
toupper($1) == "ARG" {
    for (i=2; i<=NF; i++) {
        if ($i ~ /^UPDATECLI_VERSION(=|$)/) {
            count++
            if (NF == 2 && $i ~ /^UPDATECLI_VERSION=(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/)
                version = substr($i, index($i, "=") + 1)
        }
    }
}
END {
    if (length(pending) || count != 1 || !length(version)) {
        print "Expected one literal ARG UPDATECLI_VERSION=major.minor.patch" > "/dev/stderr"
        exit 1
    }
    print "updatecli=v" version
}' "$1"
