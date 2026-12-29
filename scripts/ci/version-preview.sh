#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1 GIT_ALLOW_PROTOCOL=
source scripts/ci/push-range.sh
source scripts/ci/release-history.sh

identity='{}'
invalid=/dev/null
winner_sha=
winner_bump=

emit() {
    jq -cn --argjson identity "$identity" --arg status "$1" --arg reason "${2-}" \
        --arg version "${3-}" --arg sha "$winner_sha" --arg bump "$winner_bump" \
        --slurpfile invalid "$invalid" '
        def optional: if .=="" then null else . end;
        $identity | {mode, repository, ref, before, after, $status, prior_release:null,
            winning_sha:($sha|optional), winning_declaration:($bump|optional),
            proposed_version:($version|optional), unresolved_predecessor:null,
            refusal_reason:($reason|optional), invalid_ancestor_shas:$invalid}'
}

refuse() {
    printf 'Version preview: %s\n' "$1" >&2
    emit refused "$1"
    exit "${2:-2}"
}

dir=$(mktemp -d) || refuse scratch_error
trap 'rm -rf -- "$dir"' EXIT
request="$dir/request"
jq -ces 'if length==1 and (.[0]|type=="object") then .[0] else error("expected one push") end' \
    > "$request" || refuse invalid_request
identity=$(jq -c '{mode,repository,ref,before,after} | map_values(if type=="string" then . else null end)' "$request")
jq -e '
    def id: type=="string" and test("^[0-9a-f]{40}\\z") and .!="0"*40;
    .event=="push" and .ref=="refs/heads/main" and
    (.repository | test("^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+\\z")) and
    .created==false and .deleted==false and .forced==false and
    (.before|id) and (.after|id) and .before!=.after and
    has("prior_release") and has("activation") and has("disposition") and
    (.predecessors|type=="array") and (.mode|IN("preview","activate","active"))
' "$request" >/dev/null || refuse invalid_request

before=$(jq -r .before "$request")
after=$(jq -r .after "$request")
head=$(git rev-parse --verify HEAD) || refuse unreadable_head
[[ $head == "$after" ]] || refuse wrong_head
grafts=$(git rev-parse --git-path info/grafts) || refuse unreadable_history
[[ ! -s $grafts && ! -s ${GIT_GRAFT_FILE:-$grafts} ]] || refuse grafted_history
git merge-base --is-ancestor "$boundary" "$before" || refuse unreachable_boundary
git merge-base --is-ancestor "$before" "$after" || refuse non_forward_history
validate_range "$before" "$after" false "$dir" || {
    [[ $? == 1 ]] || refuse invalid_history
    jq -R . "$dir/invalid" > "$dir/invalid.jsonl" || refuse invalid_history
    invalid="$dir/invalid.jsonl"
    refuse invalid_messages 1
}

verify_inventory "$request" "$dir" || refuse invalid_inventory
[[ ! -s $dir/releases ]] || refuse unexpected_releases
jq -e '
    .prior_release==null and .predecessors==[] and .disposition==null and
    ((has("main_releases")|not) or .main_releases==[]) and
    ((.mode=="preview" and .activation==null) or
     (.mode=="activate" and .activation=={before,after}))
' "$request" >/dev/null || refuse invalid_activation

# Impact names sort in descending impact order, then bytewise by full SHA.
sort -k2,2 -k1,1 "$dir/valid" > "$dir/ranked" || refuse ranking_error
read -r winner_sha winner_bump < "$dir/ranked" || refuse missing_declaration
emit preview '' v1.0.0
