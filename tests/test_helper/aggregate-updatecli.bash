# Literal order, independent of Makefile's UPGRADE_TARGETS.
aggregate_upgrade_tools() {
    cat <<'TOOLS'
terraform
golang
kubectl
tflint
trivy
terraform-docs
doctl
gh
bats
helm
kind
kubectx
updatecli
yq
runner-server
asdf
nodejs
opencode
opencode2
pre-commit
reuse
github-actions
TOOLS
}

setup_aggregate_upgrade() {
    setup_github_latest_make terraform || return
    stub_github_latest_updatecli || return
    export AGGREGATE_LOG="$GITHUB_LATEST_REPO.calls"
    export AGGREGATE_LOCK="$GITHUB_LATEST_REPO.lock"
    export AGGREGATE_OVERLAP="$GITHUB_LATEST_REPO.overlap"
    export AGGREGATE_FAIL_TOOL=
    : > "$AGGREGATE_LOG"
    # Simulated pins let the orchestration tests observe retained partial edits.
    # Native manifest pin destinations and byte preservation are tested separately.
    local tool file
    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
        printf '# unrelated dirty content: %s\n' "$file" > "$GITHUB_LATEST_REPO/$file"
        if [[ "$1" == present ]]; then
            printf 'owner backup: %s\n' "$file" > "$GITHUB_LATEST_REPO/$file.backup"
        fi
    done
    while read -r tool; do
        printf 'ARG %s=old\n' "$tool" >> "$GITHUB_LATEST_REPO/Dockerfile"
    done < <(aggregate_upgrade_tools)
    cat > "$GITHUB_LATEST_REPO/bin/updatecli" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if ! mkdir "$AGGREGATE_LOCK" 2>/dev/null; then
    touch "$AGGREGATE_OVERLAP"
    exit 98
fi
trap 'rmdir "$AGGREGATE_LOCK"' EXIT
printf '%s\n' "$*" >> "$AGGREGATE_LOG"
tool="${4##*/}"
tool="${tool%.yaml}"
# Widen the overlap window so a parallel-prerequisite regression is observable.
sleep 0.01
if [[ "$tool" == "$AGGREGATE_FAIL_TOOL" ]]; then
    exit 29
fi
sed -i "s/^ARG $tool=old$/ARG $tool=new/" Dockerfile
SH
    snapshot_github_latest_fixture || return
}

assert_aggregate_upgrade_result() {
    local failed_tool="${1:-}" tool
    local expected_log="$BATS_TEST_TMPDIR/expected-aggregate-calls"
    local expected_tree
    expected_tree="$(mktemp -d "$BATS_TEST_TMPDIR/expected-aggregate-tree.XXXXXX")" || return
    : > "$expected_log"
    cp -a "$GITHUB_LATEST_BEFORE/." "$expected_tree/" || return
    while read -r tool; do
        printf 'pipeline apply --config updatecli.d/%s.yaml --commit=false --push=false --disable-changelog --disable-version-check\n' \
            "$tool" >> "$expected_log"
        [[ "$tool" != "$failed_tool" ]] || break
        sed -i "s/^ARG $tool=old$/ARG $tool=new/" "$expected_tree/Dockerfile" || return
    done < <(aggregate_upgrade_tools)
    cmp "$expected_log" "$AGGREGATE_LOG" || return
    diff -r "$expected_tree" "$GITHUB_LATEST_REPO" || return
    test ! -e "$GITHUB_LATEST_FALLBACK" || return
    test ! -e "$AGGREGATE_OVERLAP"
}
