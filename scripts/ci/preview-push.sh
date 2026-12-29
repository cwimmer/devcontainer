#!/usr/bin/env bash
set -euo pipefail

[[ ${GITHUB_EVENT_NAME-} == push && ${GITHUB_REF-} == refs/heads/main ]] || exit 0

warn() {
    echo '::warning::Image version preview refused; see the step summary.'
}

# Only fixed adapter diagnostics go directly to Markdown. Keep Git and
# calculator diagnostics (which can include untrusted ref names) out of Actions.
refuse() {
    warn
    printf 'Status: refused\n\nReason: %s\n' "$1" >> "$GITHUB_STEP_SUMMARY"
    exit 1
}

echo '## PREVIEW — conditional on successful checks and builds' >> "$GITHUB_STEP_SUMMARY"
[[ ${VALIDATION_OUTCOME-} == success ]] || refuse validation_failed
[[ ${GITHUB_REPOSITORY-} =~ ^[[:alnum:]_-]+/[[:alnum:]_.-]+$ ]] || refuse invalid_repository
[[ $(git rev-parse --verify HEAD 2>/dev/null) == "${GITHUB_SHA-}" ]] || refuse wrong_head

dir=$(mktemp -d) || refuse scratch_error
trap 'rm -rf -- "$dir"' EXIT
jq -ces --arg repo "$GITHUB_REPOSITORY" --arg sha "$GITHUB_SHA" '
    select(length==1) | .[0] |
    select(.repository.full_name==$repo and .ref=="refs/heads/main" and .after==$sha
        and .created==false and .deleted==false and .forced==false) |
    {event:"push",repository:$repo,ref,before,after,created,deleted,forced,
     mode:"preview",activation:null,prior_release:null,predecessors:[],disposition:null}
' "$GITHUB_EVENT_PATH" > "$dir/event" 2>/dev/null || refuse invalid_event

# Do not interpret a failed or partial advertisement as an empty inventory.
git ls-remote --refs --tags "https://github.com/$GITHUB_REPOSITORY.git" \
    > "$dir/refs" 2>/dev/null || refuse discovery_failed
jq -Rn --slurpfile event "$dir/event" '
    $event[0] + {tags:[inputs | split("\t") |
        if length==2 then {oid:.[0],ref:.[1]} else error("invalid row") end]}
' < "$dir/refs" > "$dir/request" 2>/dev/null || refuse invalid_advertisement

result=0
bash scripts/ci/version-preview.sh < "$dir/request" > "$dir/result" 2>/dev/null || result=$?
summary=$(jq -ers --argjson code "$result" '
    select(length==1) | .[0] |
    select(if $code==0 then (.status|IN("preview","pending","replay"))
           else .status=="refused" and .proposed_version==null end) |
    ["Status: \(.status)",
     "Prior: \(.prior_release.tag // "none") \(.prior_release.sha // "")",
     "Winner: \(.winning_declaration // "none") \(.winning_sha // "")",
     "Proposal: \(.proposed_version // "none")",
     "Reason: \(.refusal_reason // "none")",
     "Pending endpoint: \(.unresolved_predecessor.after // "none")"] |
    join("\n") | @html
' "$dir/result" 2>/dev/null) || refuse calculation_failed
printf '<pre>%s</pre>\n' "$summary" >> "$GITHUB_STEP_SUMMARY"
if (( result )); then warn; fi
exit "$result"
