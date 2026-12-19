#!/usr/bin/env bats

load 'test_helper/common'
load_bats_helpers

setup() {
    config="$REPO_ROOT/.devcontainer/devcontainer.json"
    lock="$REPO_ROOT/.devcontainer/devcontainer-lock.json"
    fixture="$BATS_TEST_TMPDIR/config fixture"
    mkdir "$fixture"
}

check_devcontainer() {
    local file
    # jq replaces invalid UTF-8 bytes when it reads a file as text.
    for file in "$1" "$2"; do
        if ! cmp -s -- "$file" <(jq -Rsj . "$file"); then
            printf '%s: expected readable UTF-8 JSON\n' "$file" >&2
            return 1
        fi
    done
    jq -ne --rawfile config "$1" --rawfile lock "$2" \
        -f "$REPO_ROOT/tests/test_helper/devcontainer-contract.jq"
}

reject_mutation() {
    local file="$1" filter="$2" field="$3"
    shift 3
    echo "# reject ${file##*/}: $filter $*" >&3
    cp "$config" "$lock" "$fixture/"
    jq -e "$@" "$filter" "$file" > "$fixture/${file##*/}"
    reject_fixture "$field"
}

reject_fixture() {
    run check_devcontainer "$fixture/devcontainer.json" "$fixture/devcontainer-lock.json"
    assert_failure
    assert_output --partial "$1"
}

@test "checked-in devcontainer configuration passes" {
    run check_devcontainer "$config" "$lock"
    assert_success
}

@test "devcontainer accepts unrelated keys" {
    jq -e '.remoteUser = "root" | .unrelated = [true, false, null, "01, \"+1\" �"]' \
        "$config" > "$fixture/devcontainer.json"
    sed -i '$s/^}/,"rate":-0.5e+2}/' "$fixture/devcontainer.json"
    jq -e '.unrelated = true' "$lock" > "$fixture/devcontainer-lock.json"
    run check_devcontainer "$fixture/devcontainer.json" "$fixture/devcontainer-lock.json"
    assert_success
}

@test "devcontainer rejects wrong build and mounts" {
    reject_mutation "$config" '.build.dockerfile = "../Dockerfile.OpenCode"' 'build.dockerfile'
    reject_mutation "$config" '.build.context = "."' 'build.context'
    reject_mutation "$config" '.build.options = []' 'build.options'
    reject_mutation "$config" '.mounts = ["source=devcontainer-opencode-data,target=/root/.local/share/opencode,type=volume"]' mounts
    reject_mutation "$config" '.mounts = ["source=config,target=/root/.config/opencode,type=volume"]' mounts
    reject_mutation "$config" '.mounts += ["source=extra,target=/extra,type=volume"]' mounts
    reject_mutation "$config" '.mounts = [{}]' mounts
}

# The filter references jq variables supplied with --arg.
# shellcheck disable=SC2016
@test "devcontainer rejects wrong lifecycle" {
    local hook
    reject_mutation "$config" '.postStartCommand = "migrate"' postStartCommand
    reject_mutation "$config" '.postStartCommand += ["extra"]' postStartCommand
    reject_mutation "$config" '.waitFor = "postCreateCommand"' waitFor
    for hook in initializeCommand onCreateCommand updateContentCommand postCreateCommand postAttachCommand; do
        reject_mutation "$config" '.[$hook] = null' "$hook" --arg hook "$hook"
    done
}

# The filter references jq variables supplied with --arg.
# shellcheck disable=SC2016
@test "devcontainer rejects wrong feature and lock" {
    local feature='ghcr.io/devcontainers/features/docker-in-docker:4'
    reject_mutation "$config" 'del(.features[$feature])' "features.$feature" --arg feature "$feature"
    reject_mutation "$config" '.features = {"ghcr.io/devcontainers/features/docker-in-docker:2": {}}' "features.$feature"
    reject_mutation "$config" '.features[$feature].moby = false' "features.$feature" --arg feature "$feature"
    reject_mutation "$lock" '.features[$feature].version = "4.0.0"' "$feature.version" --arg feature "$feature"
    reject_mutation "$lock" '.features[$feature].integrity = "sha256:wrong"' "$feature.integrity" --arg feature "$feature"
    reject_mutation "$lock" '.features[$feature] |= (.resolved = ("example.com/other@" + .integrity))' "$feature.resolved" --arg feature "$feature"
}

@test "devcontainer rejects missing extension" {
    reject_mutation "$config" '.customizations.vscode.extensions -= ["Gruntfuggly.todo-tree"]' customizations.vscode.extensions
}

@test "devcontainer rejects invalid input" {
    local numeral
    reject_mutation "$config" '[]' devcontainer.json
    reject_mutation "$lock" '[]' devcontainer-lock.json
    reject_mutation "$config" '.build = []' build

    cp "$lock" "$fixture/"
    printf '%s\n' '{' > "$fixture/devcontainer.json"
    reject_fixture devcontainer.json
    : > "$fixture/devcontainer.json"
    reject_fixture devcontainer.json
    cp "$config" "$fixture/"
    printf '%s\n' '{}' >> "$fixture/devcontainer.json"
    reject_fixture devcontainer.json
    for numeral in 01 +1 1. .1; do
        echo "# reject non-JSON numeral: $numeral" >&3
        sed '$s/^}/,"unrelated":'"$numeral"'}/' "$config" > "$fixture/devcontainer.json"
        reject_fixture devcontainer.json
    done

    sed '$d' "$lock" > "$fixture/devcontainer-lock.json"
    printf ',"unrelated":"\377"}\n' >> "$fixture/devcontainer-lock.json"
    cp "$config" "$fixture/"
    reject_fixture devcontainer-lock.json
}
