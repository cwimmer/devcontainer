source_runner_fixture() {
    local tool executable fixture
    fixture="$(cd -- "$BATS_TEST_TMPDIR" && pwd -P)" || return
    runner_checkout="$fixture/source checkout"
    runner_environment="$fixture/cached environment"
    runner_outside="$fixture/outside"
    runner_bin="$fixture/host tools"
    runner_tmp="$fixture/scratch space"
    runner_events="$fixture/events"
    runner_bats_args="$fixture/bats arguments"
    runner_fallback_log="$fixture/external fallback"
    mkdir -p -- "$runner_checkout/tests/test_helper" "$runner_outside" "$runner_bin" \
        "$runner_tmp" "$fixture/home" "$runner_environment"/{venv,bats}/bin || return
    cp -- "$REPO_ROOT/tests/"{run-bats.sh,run-source-tests.sh} "$runner_checkout/tests/" || return
    cp -- "$REPO_ROOT/tests/test_helper/deny-external.sh" "$runner_checkout/tests/test_helper/" || return

    for tool in bash cat dirname env ln mktemp rm; do
        executable="$(type -P "$tool")" || return
        if [[ $executable != /* ]]; then
            executable="$PWD/$executable"
        fi
        ln -s -- "$executable" "$runner_bin/$tool" || return
    done

    cat > "$runner_bin/record" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

case "${0##*/}" in
    docker|curl|wget)
        printf '%s\n' "${0##*/}" >> "$FALLBACK_LOG"
        exit 91
        ;;
    python3)
        [[ $# == 2 && $1 == "$CHECKOUT/tests/test_helper/test_environment.py" && $2 == check ]]
        stage=environment
        ;;
    python)
        # The fixture has no Python files, so the Ruff source glob stays literal.
        helper="$CHECKOUT/tests/test_helper"
        sources="$CHECKOUT/tests/test_*.py"
        case "$(printf '%q ' "$@")" in
            "$(printf '%q ' -m ruff check "$helper" "$sources")") stage=ruff-check ;;
            "$(printf '%q ' -m ruff format --check "$helper" "$sources")") stage=ruff-format ;;
            "$(printf '%q ' -m unittest discover -s "$CHECKOUT/tests" -p 'test_*.py' -v)") stage=unittest ;;
            *) printf 'unexpected cached Python call: %s\n' "$*" >&2; exit 92 ;;
        esac
        ;;
    bats) stage=bats ;;
esac
printf '%s\n' "$stage" >> "$EVENT_LOG"
if [[ ${CHECK_MAKE_ISOLATION:-} == 1 ]]; then
    for variable in MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES GNUMAKEFLAGS MAKEFILES; do
        if [[ -v $variable ]]; then
            printf 'inherited %s at %s\n' "$variable" "$stage" >&2
            exit 93
        fi
    done
fi

case "$stage" in
    environment)
        [[ ${FAIL_STAGE:-} != "$stage" ]] || exit 42
        printf '%s\n' "$ENVIRONMENT"
        ;;
    bats)
        if (( $# )); then
            printf '%s\0' "$@" >> "$BATS_ARGS"
        fi
        if [[ -n ${EXTERNAL_COMMAND:-} ]]; then
            "$EXTERNAL_COMMAND" ignored >/dev/null 2>&1 || :
        fi
        ;;
esac
[[ ${FAIL_STAGE:-} != "$stage" ]] || exit 42
SH
    chmod +x -- "$runner_bin/record" || return
    for tool in python3 docker curl wget; do
        ln -s -- record "$runner_bin/$tool" || return
    done
    ln -s -- "$runner_bin/record" "$runner_environment/venv/bin/python" || return
    ln -s -- "$runner_bin/record" "$runner_environment/bats/bin/bats"
}

run_source_runner() {
    local runner="$1" variable
    shift
    local -a controls=()
    for variable in FAIL_STAGE EXTERNAL_COMMAND CHECK_MAKE_ISOLATION \
        MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES GNUMAKEFLAGS MAKEFILES; do
        if [[ -v $variable ]]; then
            controls+=("$variable=${!variable}")
        fi
    done
    : > "$runner_events" && : > "$runner_bats_args" && : > "$runner_fallback_log" || return
    (
        cd -- "$runner_outside" || exit
        "$runner_bin/env" -i PATH="$runner_bin" HOME="${runner_outside%/*}/home" TMPDIR="$runner_tmp" \
            CHECKOUT="$runner_checkout" ENVIRONMENT="$runner_environment" \
            EVENT_LOG="$runner_events" BATS_ARGS="$runner_bats_args" FALLBACK_LOG="$runner_fallback_log" \
            "${controls[@]}" bash "$runner_checkout/tests/$runner" "$@"
    )
}

assert_runner_events() {
    local stage
    diff -u -- <(for stage in "$@"; do printf '%s\n' "$stage"; done) "$runner_events"
}

assert_runner_bats_args() {
    local actual="$runner_bats_args"
    if [[ ${1-} == --unordered ]]; then
        shift
        actual="$runner_bats_args.sorted"
        LC_ALL=C sort -z -- "$runner_bats_args" > "$actual" || return
        LC_ALL=C sort -z < <(printf '%s\0' "$@") > "$actual.expected" || return
    else
        printf '%s\0' "$@" > "$actual.expected" || return
    fi
    if ! cmp -s -- "$actual.expected" "$actual"; then
        diff -u -- <(tr '\0' '\n' < "$actual.expected") <(tr '\0' '\n' < "$actual") >&2 || :
        return 1
    fi
}
