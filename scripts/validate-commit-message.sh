#!/usr/bin/env bash
set -eu
export LC_ALL=C

editor=false
if [[ ${1:-} == --commit-msg ]]; then
    shift
    # Git sets GIT_EDITOR=: for hooks when no editor will run.
    if [[ ${GIT_EDITOR:-} != : ]]; then editor=true; fi
fi
label="Commit message${2:+ ($2)}"
error() {
    printf '%s: %s\n' "$label" "$1" >&2
    exit 2
}

reject() {
    printf '%s: %s\n' "$label" "$1" >&2
    printf 'Example:\nfix: update image tooling\n\nRelease-Bump: %s\n\n' "${2:-patch}" >&2
    printf '%s\n' 'Assess consumers of the base and both OpenCode images:' \
        'patch for compatible fixes or maintenance, minor for backward-compatible capabilities, major for incompatibilities.' >&2
    exit 1
}

(( $# == 1 || $# == 2 )) || error 'usage: validate-commit-message.sh [--commit-msg] FILE [SHA]'
tmp=$(mktemp -d) || error 'cannot create temporary directory'
trap 'rm -rf -- "$tmp"' EXIT
[[ -f $1 ]] || error 'cannot read message'
cat -- "$1" > "$tmp/message" || error 'cannot read message'
# Bash's line reader silently drops NULs, potentially joining invalid bytes.
if IFS= read -r -d '' _ < "$tmp/message"; then
    reject 'invalid NUL in commit message'
fi

lines=()
after_scissors=false
while IFS= read -r line || [[ -n $line ]]; do
    # A literal scissors comment alone does not end an ordinary edit. Git -v
    # follows it with explanatory comments and then the generated diff.
    if $editor && [[ $line == '# ------------------------ >8 ------------------------' ]]; then
        after_scissors=true
    fi
    [[ $line == '#'* ]] && continue
    if $after_scissors && [[ $line == 'diff --git '* ]]; then break; fi
    after_scissors=false
    lines+=("$line")
done < "$tmp/message"

subject='^[^[:space:]():!]+(\([^()]*[^()[:space:]][^()]*\))?(!)?: [[:space:]]*[^[:space:]]'
[[ ${lines[0]:-} =~ $subject ]] || reject 'invalid subject; use type(scope)!: description (scope and ! optional)'
breaking=${BASH_REMATCH[2]}
[[ ${lines[1]:-} =~ ^[[:space:]]*$ ]] || reject 'expected a blank line after the subject'

# Count original headers across paragraphs before accepting any value. Keep
# the last nonempty paragraph's boundaries, even when it contains examples.
candidate='^release-bump([[:space:]]*[:=#]|[[:space:]]*$)'
# Backtick fences forbid backticks in the info string; tilde fences allow them.
fence_start="^[ ]{0,3}((\`{3,})[^\`]*|(~{3,}).*)$"
fence=''
count=0
start=0
end=0
for ((i=2; i<${#lines[@]}; i++)); do
    line=${lines[i]}
    [[ $line =~ ^[[:space:]]*$ ]] && continue
    if (( i > end + 1 )); then start=$i; fi
    end=$i
    if [[ -n $fence ]]; then
        if [[ $line =~ $fence ]]; then fence=''; fi
        continue
    elif [[ $line =~ $fence_start ]]; then
        run=${BASH_REMATCH[2]}${BASH_REMATCH[3]}
        fence="^[ ]{0,3}${run:0:1}{${#run},}[[:space:]]*$"
        continue
    fi
    if [[ ${line,,} =~ $candidate ]]; then
        count=$((count + 1))
        position=$i
    elif [[ $line == 'BREAKING CHANGE:'* || $line == 'BREAKING-CHANGE:'* ]]; then
        breaking=yes
    fi
done

(( count )) || reject 'missing Release-Bump declaration'
(( count == 1 )) || reject 'duplicate Release-Bump; replace all declarations with one'
(( position >= start )) || reject 'misplaced Release-Bump; put it in the final trailer block'
bump=${lines[position]}
[[ $bump =~ ^Release-Bump:\ (patch|minor|major)$ ]] || reject 'invalid Release-Bump syntax or value'
if [[ -n $breaking && $bump != 'Release-Bump: major' ]]; then
    reject 'breaking changes require Release-Bump: major' major
fi

# Adapt only recognized headers. Git can otherwise silently omit a spaced
# breaking header or a space-hash reference, depending on adjacent trailers.
header='^([[:alnum:]-]+)(: | #)(.*[^[:space:]].*)$'
keys=()
{
    printf 'subject\n\n'
    for ((i=start; i<=end; i++)); do
        line=${lines[i]}
        if [[ $line =~ ^[[:space:]] ]]; then
            (( i > start )) || reject 'expected a trailer before its continuation'
            (( i != position + 1 )) || reject 'folded Release-Bump; use one line'
            printf '%s\n' "$line"
            continue
        fi
        line=${line/#BREAKING CHANGE:/BREAKING-CHANGE:}
        [[ $line =~ $header ]] || reject 'invalid trailer block; separate prose with a blank line'
        key=${BASH_REMATCH[1]}
        keys+=("$key")
        if [[ ${BASH_REMATCH[2]} == ' #' ]]; then
            line="$key: #${BASH_REMATCH[3]}"
        fi
        printf '%s\n' "$line"
    done
} > "$tmp/block"

# TMPDIR may itself be inside the checkout. Stop discovery at the private
# directory's parent and discard Git's hook and command-line overrides.
parse_block() (
    unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_CONFIG \
        GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
    cd -P -- "$tmp" || exit 1
    export GIT_CEILING_DIRECTORIES="${PWD%/*}" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    git interpret-trailers --parse
)
parse_block < "$tmp/block" > "$tmp/parsed" 2>/dev/null || error 'Git trailer parser failed'
mapfile -t parsed < "$tmp/parsed"
(( ${#parsed[@]} == ${#keys[@]} )) || reject 'Git trailer count mismatch'
for i in "${!keys[@]}"; do
    [[ ${parsed[i]%%:*} == "${keys[i]}" ]] || reject 'Git trailer header mismatch'
    if [[ ${keys[i]} == Release-Bump && ${parsed[i]} != "$bump" ]]; then
        reject 'Git trailer value mismatch'
    fi
done
