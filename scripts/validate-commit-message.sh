#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
print_bump=false
if [[ ${1-} == --print-bump ]]; then
    print_bump=true
    shift
fi
label="Commit message${2:+ ($2)}"

reject() {
    printf '%s: %s\n' "$label" "$1" >&2
    printf 'Example:\nfix: update image tooling\n\nRelease-Bump: %s\n\n' "${2:-patch}" >&2
    echo 'Assess consumers: patch for compatible fixes or maintenance, minor for backward-compatible capabilities, major for incompatibilities.' >&2
    exit 1
}

if (( $# < 1 || $# > 2 )) || [[ ! -f $1 || ! -r $1 ]]; then
    echo "$label: expected a readable message file and optional SHA" >&2
    exit 2
fi
subject=$(sed -n '1p' -- "$1")
pattern='^[^[:space:]():!]+(\([^()]*[^()[:space:]][^()]*\))?(!)?: [[:space:]]*[^[:space:]]'
[[ $subject =~ $pattern ]] || reject 'invalid subject; use type(scope)!: description (scope and ! optional)'
bang=${BASH_REMATCH[2]}

# Git owns trailer parsing. Adapt only the spaced breaking key and ignore local Git settings.
if ! trailers=$(sed 's/^BREAKING CHANGE:/BREAKING-CHANGE:/' -- "$1" |
    env -i PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -C / interpret-trailers --parse); then
    echo "$label: Git trailer parser failed" >&2
    exit 2
fi

count=$(grep -ic '^Release-Bump:' <<< "$trailers" || true)
(( count )) || reject 'missing Release-Bump declaration'
(( count == 1 )) || reject 'duplicate Release-Bump; replace all declarations with one'
declaration=$(grep -Ex 'Release-Bump: (patch|minor|major)' <<< "$trailers") || reject 'invalid Release-Bump syntax or value'
if [[ -n $bang ]] || grep -Eq '^BREAKING[ -]CHANGE:' -- "$1"; then
    [[ $declaration == 'Release-Bump: major' ]] || reject 'breaking changes require Release-Bump: major' major
fi
if [[ $print_bump == true ]]; then
    printf '%s\n' "${declaration#Release-Bump: }"
fi
