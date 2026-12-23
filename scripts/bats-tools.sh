#!/usr/bin/env bash
# Standalone setup and offline verification of the Dockerfile's BATS tools.
set -euo pipefail

die() {
    printf 'bats tools: %s\n' "$*" >&2
    exit 1
}

read_pins() {
    LC_ALL=C awk '
        BEGIN {
            names[1] = "BATS_VERSION"
            names[2] = "BATS_SUPPORT_VERSION"
            names[3] = "BATS_ASSERT_VERSION"
        }
        function count_pin(declaration, i) {
            if (declaration !~ /^[[:blank:]]*[Aa][Rr][Gg][[:blank:]]+/)
                return
            sub(/^[[:blank:]]*[Aa][Rr][Gg][[:blank:]]+/, "", declaration)
            for (i = 1; i <= 3; i++) {
                if (declaration ~ ("^" names[i] "([=[:blank:]]|$)")) {
                    count[i]++
                    value[i] = substr(declaration, length(names[i]) + 1)
                }
            }
        }
        {
            sub(/\r$/, "")
            if ($0 ~ /^[[:blank:]]*(#|$)/)
                next
            if (sub(/\\[[:blank:]]*$/, "")) {
                pending = pending $0
                next
            }
            count_pin(pending $0)
            pending = ""
        }
        END {
            if (length(pending))
                count_pin(pending)
            for (i = 1; i <= 3; i++) {
                if (count[i] != 1 || value[i] !~ /^=[0-9]+\.[0-9]+\.[0-9]+$/) {
                    print "bats tools: expected exactly one numeric " names[i] " pin" > "/dev/stderr"
                    exit 1
                }
            }
            for (i = 1; i <= 3; i++)
                print substr(value[i], 2)
        }
    ' "$1"
}

clean_git() (
    unset "${!GIT_@}"
    export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_OPTIONAL_LOCKS=0
    export GIT_NO_REPLACE_OBJECTS=1 GIT_NO_LAZY_FETCH=1
    if [[ $1 == --probe-index ]]; then
        shift
        export GIT_INDEX_FILE="$probe/index"
        git -c core.splitIndex=false -c core.fsmonitor=false "$@"
        return
    fi
    git "$@"
)

safe_tree() {
    local special
    [[ -d $1 && ! -L $1 ]] &&
        special="$(find "$1" ! -type f ! -type d -print -quit)" &&
        [[ -z $special ]]
}

verify_tool() {
    local tool=$1 directory=$2 pin=$3 result root head tag
    safe_tree "$directory" || return 1
    if [[ $tool == bats ]]; then
        local executable="$directory/bin/bats"
        [[ -x $executable ]] || return 1
        result="$(env -i PATH="$probe/bin" TMPDIR="$probe" "$executable" --version 2>&1)" &&
            [[ $result == "Bats $pin" ]] || return 1
        result="$(env -i PATH="$probe/bin" TMPDIR="$probe" \
            "$executable" --formatter tap "$probe/runtime.bats" 2>&1)" &&
            [[ $result == $'1..1\nok 1 executes a test' ]]
        return
    fi

    [[ -d $directory/.git/objects && -f $directory/load.bash &&
        ! -e $directory/.git/commondir &&
        ! -e $directory/.git/objects/info/alternates &&
        ! -e $directory/.git/objects/info/http-alternates ]] &&
        root="$(clean_git -C "$directory" rev-parse --show-toplevel)" &&
        [[ $root == "$directory" ]] &&
        head="$(clean_git -C "$directory" rev-parse --verify HEAD)" &&
        tag="$(clean_git -C "$directory" rev-parse --verify "refs/tags/v$pin^{commit}")" &&
        [[ $head == "$tag" ]] || return 1
    # Ignore cached index flags and stat information without reading or refreshing
    # that index (including the shared files it may reference).
    rm -f -- "$probe/index" &&
        clean_git --probe-index -C "$directory" read-tree "$tag" &&
        clean_git --probe-index -C "$directory" diff --quiet --no-ext-diff --no-textconv "$tag" --
}

verify_environment() {
    local directory=$1 index tool
    problem="missing or unsafe cache entry: $directory"
    [[ -d $directory && ! -L $directory ]] || return 1
    for index in "${!tools[@]}"; do
        tool=${tools[index]}
        problem="incomplete or stale $tool in $directory"
        verify_tool "$tool" "$directory/$tool" "${pins[index]}" || return 1
    done
}

prepare_probe() {
    local temporary utility executable
    temporary="$(realpath -e -- "${TMPDIR:-/tmp}")" || die 'invalid temporary directory'
    [[ -z $cache || ( $temporary != "$cache" && $temporary != "$cache/"* ) ]] ||
        die 'temporary directory must be outside the BATS cache'
    probe="$(mktemp -d -- "$temporary/devcontainer-bats-probe.XXXXXX")"
    mkdir -- "$probe/bin"
    for utility in basename bash cat cut dirname env grep ln mkdir mktemp nl readlink rm sort touch uniq; do
        executable="$(type -P "$utility")" || die "$utility is required to verify BATS"
        ln -s -- "$(realpath -e -- "$executable")" "$probe/bin/$utility"
    done
    printf '%s\n' '@test "executes a test" { true; }' > "$probe/runtime.bats"
}

copy_core_runtime() {
    local source=$1 destination=$2
    # Upstream installs these runtime paths, not the symlinked test fixtures.
    [[ ! -L $source/bin && ! -L $source/lib && ! -L $source/libexec &&
        ! -L $source/bin/bats && -f $source/bin/bats ]] &&
        safe_tree "$source/lib/bats-core" &&
        safe_tree "$source/libexec/bats-core" || return 1
    mkdir -p -- "$destination"/{bin,lib,libexec} &&
        cp -a -- "$source/bin/bats" "$destination/bin/" &&
        cp -a -- "$source/lib/bats-core" "$destination/lib/" &&
        cp -a -- "$source/libexec/bats-core" "$destination/libexec/"
}

fetch_release() {
    local project=$1 pin=$2 directory=$3 ref="refs/tags/v$2"
    clean_git init --quiet --template= "$directory" &&
        clean_git -C "$directory" fetch --quiet --depth 1 -- \
            "https://github.com/bats-core/$project.git" "$ref:$ref" &&
        clean_git -C "$directory" checkout --quiet --detach "$ref^{commit}"
}

installed_path() {
    local tool=${tools[$1]} directory
    if [[ $tool == bats ]]; then
        directory="$(asdf where bats "${pins[0]}" 2>/dev/null)" || return 1
    else
        directory="${DEVCONTAINER_BATS_INSTALL_SHARE:-/usr/local/share}/$tool"
    fi
    [[ $directory == /* && $directory != *$'\n'* && -d $directory ]] || return 1
    printf '%s\n' "$directory"
}

verified_install() {
    local directory
    directory="$(installed_path "$1")" || return 1
    verify_tool "${tools[$1]}" "$directory" "${pins[$1]}" || return 1
    printf '%s\n' "$directory"
}

stage_tool() {
    local tool=${tools[$1]} pin=${pins[$1]}
    local destination="$stage/environment/$tool" installed
    if [[ -d $location && ! -L $location ]] &&
        verify_tool "$tool" "$location/$tool" "$pin"; then
        cp -a -- "$location/$tool" "$destination"
    elif installed="$(verified_install "$1")"; then
        cp -a -- "$installed" "$destination"
    elif [[ $tool == bats ]]; then
        fetch_release bats-core "$pin" "$stage/bats-source" >&2 &&
            copy_core_runtime "$stage/bats-source" "$destination"
    else
        fetch_release "$tool" "$pin" "$destination" >&2
    fi
}

cleanup() {
    if [[ -n $stage ]]; then rm -rf --one-file-system -- "$stage"; fi
    if [[ -n $probe ]]; then rm -rf -- "$probe"; fi
}

if [[ $# != 1 || ( $1 != setup && $1 != check && $1 != check-installed ) ]]; then
    printf 'usage: bash scripts/bats-tools.sh {setup|check|check-installed}\n' >&2
    exit 2
fi
action=$1
for utility in awk find git realpath; do
    command -v "$utility" >/dev/null || die "$utility is required"
done
repo="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
requested="$(read_pins "$repo/Dockerfile")" || exit 1
mapfile -t pins <<< "$requested"
tools=(bats bats-support bats-assert)

cache=
probe=
stage=
trap cleanup EXIT
if [[ $action == check-installed ]]; then
    prepare_probe
    for index in "${!tools[@]}"; do
        verified_install "$index" >/dev/null ||
            die "missing or invalid installed ${tools[index]}; expected ${pins[index]}"
    done
    exit 0
fi

command -v flock >/dev/null || die 'flock is required'
cache=${DEVCONTAINER_BATS_CACHE:-${XDG_CACHE_HOME:-${HOME:-}/.cache}/devcontainer-bats}
if [[ -z ${DEVCONTAINER_BATS_CACHE:-}${XDG_CACHE_HOME:-}${HOME:-} ]]; then
    die 'set HOME, XDG_CACHE_HOME or an absolute DEVCONTAINER_BATS_CACHE'
fi
[[ $cache == /* && $cache/ != */../* ]] || die "unsafe cache path: $cache"
cache="$(realpath -ms -- "$cache")"
[[ $cache != / && $cache != "$repo" && $cache != "$repo/"* ]] ||
    die "cache must be outside the checkout: $cache"
entry="${pins[0]}_${pins[1]}_${pins[2]}"
location="$cache/$entry"
[[ $repo != "$location" && $repo != "$location/"* ]] ||
    die "cache entry would contain the checkout: $location"
component=$cache
while [[ $component != / && -n $component ]]; do
    [[ ! -L $component && ( ! -e $component || -d $component ) ]] ||
        die "unsafe cache path: $component"
    component=${component%/*}
done

if [[ $action == setup ]]; then
    mkdir -p -- "$cache"
    lock_mode=-x
else
    [[ -d $cache ]] || die "missing cache: $cache; run bash scripts/bats-tools.sh setup"
    lock_mode=-s
fi
exec {lock_fd}<"$cache"
flock "$lock_mode" "$lock_fd"
prepare_probe

if verify_environment "$location"; then
    printf '%s\n' "$location"
    exit 0
fi
[[ $action == setup ]] || die "$problem; run bash scripts/bats-tools.sh setup"

stage="$(mktemp -d -- "$cache/.setup.XXXXXX")"
mkdir -- "$stage/environment"
for index in "${!tools[@]}"; do
    stage_tool "$index" || die "could not provision ${tools[index]}"
done
verify_environment "$stage/environment" || die "$problem; setup was not published"
rm -rf --one-file-system -- "$location"
mv -T -- "$stage/environment" "$location"
printf '%s\n' "$location"
