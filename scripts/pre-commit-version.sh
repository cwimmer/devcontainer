#!/usr/bin/env bash
set -euo pipefail

awk '
/^[[:space:]]*(#|$)/ { next }
{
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
        if ($i ~ /^PRE_COMMIT_VERSION(=|$)/) {
            count++
            if (NF == 2 && $i ~ /^PRE_COMMIT_VERSION=(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/)
                version = substr($i, index($i, "=") + 1)
        }
    }
}
END {
    if (length(pending) || count != 1 || !length(version)) {
        print "Expected one literal ARG PRE_COMMIT_VERSION=major.minor.patch" > "/dev/stderr"
        exit 1
    }
    print version
}' "$(dirname -- "${BASH_SOURCE[0]}")/../Dockerfile"
