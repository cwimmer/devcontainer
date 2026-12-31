#!/usr/bin/env bash
set +x
set -euo pipefail
export LC_ALL=C GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1
umask 077
# shellcheck source=scripts/ci/registry.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/registry.sh"

scripts=$(cd -- "$here" && pwd)
readonly workflow_path=.github/workflows/image-build.yaml
readonly exact='^v(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}$'
# shellcheck disable=SC2016
readonly prepare_defs='
    def sha: type=="string" and test("^[0-9a-f]{40}\\z") and .!="0"*40;
    def posint: type=="number" and (tostring|test("^[1-9][0-9]*\\z"));
    def hex: type=="string" and test("^[0-9a-f]{64}\\z");
    def owner: type=="object" and keys==["digest","id"] and
        (.id|posint) and (.digest|type=="string" and test("^sha256:[0-9a-f]{64}\\z"));
    def admission:
        keys==["action","identity_sha256","owner","readiness_attempt","readiness_job_id","run_id","schema"] and
        .schema==1 and (.identity_sha256|hex) and
        (.run_id|posint) and (.readiness_job_id|posint) and (.readiness_attempt|posint) and
        (if .action=="prepare" then .owner==null elif .action=="resume" then (.owner|owner) else false end);
'
context=${GITHUB_SHA:-unknown}
context_run=${GITHUB_RUN_ID:-unknown}

decision() {
    jq -cnS --arg action "$1" --arg reason "$2" --arg run "$context_run" --arg version "${3-}" '
        {$action,$reason,run_id:($run|try tonumber catch null),
         version:(if $version=="" then null else $version end)}
    ' > "$scratch/decision" && mv -T -- "$scratch/decision" "$destination/decision.json"
}

fail() {
    if [[ ${command-} == decide || ${command-} == ready ]]; then decision blocked "$1"; fi
    printf 'Release preparation: %s (push %s, run %s)\n' "$1" "$context" "$context_run" >&2
    exit 2
}

read_push_context() (
    # Evidence and the OCI walker use different meanings for repo/remote.
    # Keep the evidence collector's readonly globals out of the walker.
    # shellcheck source=scripts/ci/release-evidence.sh
    source "$scripts/release-evidence.sh"
    local operation=$1
    shift
    "$operation" "$@"
)

load_context() {
    local live advertised
    [[ ${GITHUB_WORKFLOW_REF-} == "cwimmer/devcontainer/$workflow_path@refs/heads/main" ]] || fail wrong_workflow
    live=$(read_push_context read_original_event) || fail invalid_original_event
    jq -ces "$prepare_defs"'
        select(length==1) | .[0] |
        select(.=={before,after} and (.before|sha) and (.after|sha) and .before!=.after)
    ' <<< "${RELEASE_ACTIVATION-}" > "$scratch/activation" || fail invalid_activation_pair
    jq -ces --argjson live "$live" --slurpfile activation "$scratch/activation" "$prepare_defs"'
        select(length==1) | .[0] |
        select(.event==$live and .activation==$activation[0] and (.head|sha) and
            (.tags|type=="array") and (.pushes|type=="array"))
    ' "$destination/evidence.json" > "$scratch/evidence" || fail 'invalid original Activity or activation evidence'
    jq -ce --arg run "$context_run" --arg number "${GITHUB_RUN_NUMBER-}" \
        --arg attempt "${GITHUB_RUN_ATTEMPT-}" "$prepare_defs"'
        .event as $event |
        [.pushes[] | select(.before==$event.before and .after==$event.after and
            ((has("ref")|not) or .ref==$event.ref))] |
        select(length==1) | .[0] |
        select((.activity_id|posint) and .run.head_sha==$event.after and
            (.run.id|posint and tostring==$run) and
            (.run.run_number|posint and tostring==$number) and
            (.run.run_attempt|posint and tostring==$attempt))
    ' "$scratch/evidence" > "$scratch/push" || fail 'missing or inconsistent original Activity or run'
    read -r before after head < <(jq -r '[.event.before,.event.after,.head]|@tsv' "$scratch/evidence")
    advertised=$(read_push_context advertise) || fail cannot_verify_main
    if [[ $advertised != "$head" || $(git rev-parse --verify HEAD) != "$after" ||
        $(git rev-parse --is-shallow-repository) != false ]] ||
        ! git merge-base --is-ancestor "$before" "$after" ||
        ! git merge-base --is-ancestor "$after" "$head"; then
        fail invalid_main_ancestry
    fi
    printf '%s\n' "$live" > "$scratch/event"
}

load_inventory() {
    jq -ces --arg exact "$exact" --slurpfile e "$scratch/evidence" '
        select(length==1) | .[0] |
        def canonical: [.[]|select(.ref|test("^refs/tags/"+($exact|ltrimstr("^"))))|{ref,oid}]|sort_by(.ref);
        select(.git.head==$e[0].head and
            (.git.tags|canonical)==($e[0].tags|canonical) and
            (.unpaired|type=="array") and (.completed|type=="object") and
            (.aliases|type=="array") and (.registry|type=="array") and (.migration|type=="array"))
    ' "$destination/inventory.json" > "$scratch/inventory" || fail inconsistent_inventory
}

release_history() {
    local sha row status
    jq -cr --slurpfile facts "$scratch/facts" --slurpfile evidence "$scratch/evidence" '
        .completed | to_entries as $entries |
        if all($entries[]; .key as $sha | .value |
            length==1 and .[0].sha==$sha and
            (if any($evidence[0].pushes[]; .after==$sha) then
                $facts[0][$sha].writes=="complete" and
                $facts[0][$sha].covering_release==(.[0]|{tag,sha})
             else true end)) then
            if all($facts[0]|to_entries[]|select(.value.writes=="complete");
                .key as $sha | any($entries[]; .key==$sha))
            then $entries[].value[0] else error("missing completion") end
        else error("inconsistent completion") end
    ' "$scratch/inventory" > "$scratch/completions" || fail inconsistent_release_history

    # Restore the baseline at this push, even when main has since moved on.
    # RM-022 checks the resulting ordered set against the direct Git inventory.
    : > "$scratch/prior"
    while IFS= read -r row; do
        sha=$(jq -er .sha <<< "$row")
        status=0
        git merge-base --is-ancestor "$sha" "$before" || status=$?
        case $status in
            0) printf '%s\n' "$row" >> "$scratch/prior" ;;
            1) ;;
            *) fail unreadable_release_history ;;
        esac
    done < "$scratch/completions"
    jq -cs 'sort_by(.tag|ltrimstr("v")|split(".")|map([length,.]))' \
        "$scratch/prior" > "$scratch/history"
}

decide() {
    local mode=active writes disposition status=0 version
    rm -f -- "$destination"/{request,result,decision}.json
    load_context
    load_inventory
    jq -ces 'select(length==1 and (.[0]|type=="object")) | .[0]' \
        "$destination/facts.json" > "$scratch/facts" || fail missing_publication_facts
    jq -ces 'select(length==1) | .[0] |
        select(keys==["blocker","disposition","predecessors"] and (.predecessors|type=="array") and
            (.disposition==null or (.disposition.kind|IN("completed","included"))) and
            (.blocker==null or (.blocker.reason|type=="string" and length>0)))
    ' "$destination/classification.json" > "$scratch/classification" || fail invalid_classification
    if jq -e '.blocker!=null' "$scratch/classification" >/dev/null; then
        fail "$(jq -r '.blocker |
            (if .reason=="possible_write" then "awaiting_publication: " else "" end) +
            "\(.reason): blocking push \(.after), run \(.run_id)"' "$scratch/classification")"
    fi
    writes=$(jq -er --arg sha "$after" '.[$sha].writes' "$scratch/facts") || fail missing_original_fact
    disposition=$(jq -r '.disposition.kind // "new"' "$scratch/classification")
    case "$disposition/$writes" in
        new/zero|completed/complete|included/zero) ;;
        new/partial|new/uncertain)
            local original_version
            original_version=$(jq -er '.data.version' "$destination/owner.json") ||
                fail resume_requires_reconciliation
            decision resume possible_write "$original_version"
            return ;;
        *) fail inconsistent_original_fact ;;
    esac
    jq -e '.unpaired==[]' "$scratch/inventory" >/dev/null || fail unpaired_release_inventory
    release_history
    if jq -e '.activation==(.event|{before,after})' "$scratch/evidence" >/dev/null; then
        mode=activate
        git cat-file blob "$after:Dockerfile" > "$scratch/Dockerfile" || fail missing_base_recipe
        grep -Exq 'FROM ubuntu\.azurecr\.io/ubuntu:24\.04_stable' "$scratch/Dockerfile" || fail activation_requires_u24
        if [[ $disposition == new ]]; then
            jq -e --arg exact "$exact" '.completed=={} and
                all(.aliases[]; .present==false or (.ref|endswith(":latest"))) and
                all(.registry[]; .present==false or (.ref|split(":")|last|test($exact)|not)) and
                all(.git.tags[]; .tag|test($exact)|not)
            ' "$scratch/inventory" >/dev/null || fail activation_requires_empty_version_inventory
        fi
    fi

    jq -cnS --arg mode "$mode" --slurpfile evidence "$scratch/evidence" \
        --slurpfile classification "$scratch/classification" --slurpfile history "$scratch/history" '
        $evidence[0] | .event + {$mode,activation,tags,
            main_releases:[$history[0][] | {tag,sha}],
            prior_release:($history[0][-1] | if .==null then null else {tag,sha} end)} +
            ($classification[0]|{predecessors,disposition})
    ' > "$scratch/request"
    mv -T -- "$scratch/request" "$destination/request.json"
    bash "$scripts/version-preview.sh" < "$destination/request.json" > "$scratch/calculator" || status=$?
    jq -cesS 'select(length==1 and (.[0]|type=="object")) | .[0]' \
        "$scratch/calculator" > "$scratch/result" || fail invalid_calculator_result
    mv -T -- "$scratch/result" "$destination/result.json"
    version=$(jq -r '.proposed_version // .covering_release.tag // ""' "$destination/result.json")
    case "$status/$(jq -r .status "$destination/result.json")/$disposition" in
        0/preview/new)
            [[ $version =~ $exact ]] || fail invalid_proposed_version
            # The migration identity is supplied independently by the
            # reconciler. For subsequent releases derive the baseline here.
            if [[ $mode == active ]]; then
                jq -cS '{prior_release:(.[-1]|{tag,oid,sha}),migration:null}' "$scratch/history" \
                    > "$scratch/baseline"
                mv -T -- "$scratch/baseline" "$destination/baseline.json"
            fi
            decision prepare eligible "$version" ;;
        0/replay/completed)
            [[ $version =~ $exact ]] || fail invalid_completed_version
            decision replay completed "$version" ;;
        1/refused/included)
            if ! jq -e '.refusal_reason=="already_included"' "$destination/result.json" >/dev/null ||
                [[ ! $version =~ $exact ]]; then
                fail invalid_covering_release
            fi
            decision included already_included "$version" ;;
        0/pending/new|1/refused/*|2/refused/*)
            fail "$(jq -r '.refusal_reason // "unresolved_predecessor"' "$destination/result.json")" ;;
        *) fail inconsistent_calculator_result ;;
    esac
}

activity_clock() {
    local timestamp
    timestamp=$(jq -er '.timestamp | strings | select(test(
        "^[0-9]{4}-(0[1-9]|1[0-2])-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\\.[0-9]+)?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])\\z"))' \
        "$scratch/push") || fail 'invalid original Activity timestamp'
    epoch=$(LC_ALL=C TZ=UTC0 date -u --date="$timestamp" +%s 2>/dev/null) ||
        fail 'invalid original Activity calendar time'
    jq -c '{id:.activity_id,timestamp}' "$scratch/push" > "$scratch/activity"
}

hash_file() {
    local sum
    sum=$(sha256sum < "$1") || return
    printf '%s' "${sum%% *}"
}

restore_identity() {
    jq -ceS --slurpfile e "$scratch/evidence" --slurpfile push "$scratch/push" \
        --slurpfile classification "$destination/classification.json" '
        $push[0] as $p | .data.identity |
        select(.event==$e[0].event and .activation==$e[0].activation and
            .activity==($p|{id:.activity_id,timestamp}) and
            .run_id==$p.run.id and .run_number==$p.run.run_number and
            .predecessors==$classification[0].predecessors)
    ' "$destination/owner.json" > "$scratch/identity" || fail mismatched_original_identity
    mv -T -- "$scratch/identity" "$destination/identity.json"
}

emit_readiness() {
    local action=$1 identity_sha256 read_job owner=null
    # `ready` runs in both jobs. Only a currently executing readiness
    # gate may grant approval on behalf of that job.
    read_job=$(jq -ce '
        [.run.attempts[-1].jobs[] | select(.name=="publication_ready" and .status=="in_progress")] |
        select(length==1) | .[0].id
    ' "$scratch/push") || return 0
    printf 'action=%s\n' "$action" >> "${GITHUB_OUTPUT:-/dev/null}"
    [[ $action == prepare || $action == resume ]] || return 0
    if [[ $action == resume ]]; then
        owner=$(jq -ce '{id,digest}' "$destination/owner.json") || fail missing_resume_owner
    fi
    identity_sha256=$(hash_file "$destination/identity.json") || fail missing_current_identity
    jq -cnS --arg action "$action" --arg identity_sha256 "$identity_sha256" \
        --argjson run_id "$context_run" --argjson readiness_job_id "$read_job" \
        --argjson readiness_attempt "$GITHUB_RUN_ATTEMPT" --argjson owner "$owner" '
        {schema:1,$readiness_job_id,$readiness_attempt,$run_id,$action,$identity_sha256,$owner}
    ' > "$scratch/gate"
    {
        printf 'admission_b64='
        base64 -w0 "$scratch/gate"
        printf '\nadmission_sha256=%s\n' "$(hash_file "$scratch/gate")"
    } >> "${GITHUB_OUTPUT:-/dev/null}"
}

ready() {
    local action version digest start status=0
    rm -f -- "$destination"/{admitted,admission,baseline,classification,decision,facts,identity,owner,superseded}.json
    bash "$scripts/release-inventory.sh" scan "$destination"
    start=$(bash "$scripts/release-inventory.sh" boundary "$destination") || fail invalid_discovery_boundary
    if [[ $command == recovery ]]; then
        read_push_context collect "$destination" "$start" "$(jq -ce .event "$destination/origin.json")"
    else
        bash "$scripts/release-evidence.sh" collect "$destination" "$start"
    fi
    bash "$scripts/release-artifacts.sh" select "$destination" evidence-only
    bash "$scripts/release-publish.sh" reconcile "$destination"
    bash "$scripts/release-evidence.sh" classify "$destination" > "$scratch/classification"
    mv -T -- "$scratch/classification" "$destination/classification.json"
    decide
    action=$(jq -er .action "$destination/decision.json")
    case $action in
        prepare|resume)
            bash "$scripts/release-evidence.sh" authority "$destination" || status=$?
            if (( status != 0 )); then
                [[ $command == recovery && $status == 3 ]] || fail authority_denied
            fi ;;
    esac
    case $action in
        prepare)
            if [[ ! -e $destination/baseline.json ]]; then
                bash "$scripts/release-evidence.sh" migration "$destination" > "$scratch/baseline"
                mv -T -- "$scratch/baseline" "$destination/baseline.json"
            fi
            bash "$scripts/release-artifacts.sh" select "$destination"
            render
            version=$(jq -er .version "$destination/decision.json")
            digest=$(hash_file "$destination/identity.json")
            jq -ce --arg hash "$digest" --arg sha "$after" '
                [.bundles[]|select(.data.event.after==$sha)] | max_by(.attempt) |
                select(.data.identity_sha256==$hash)
            ' "$destination/selection.json" > "$scratch/reusable" || {
                [[ $? == 4 ]] || fail ambiguous_reusable_proposal
            }
            if [[ -s $scratch/reusable ]]; then
                mv -T -- "$scratch/reusable" "$destination/owner.json"
                decision resume identical_proposal "$version"
                action=resume
            else
                jq -ce --arg sha "$after" --slurpfile facts "$destination/facts.json" '
                    [.bundles[]|select(.data.event.after==$sha)] | max_by(.attempt) |
                    select(.!=null and $facts[0][$sha].writes=="zero") |
                    {id,digest,attempt,proof:$facts[0][$sha].proof}
                ' "$destination/selection.json" > "$scratch/superseded" ||
                    { [[ $? == 4 ]] || fail invalid_supersession; }
                if [[ -s $scratch/superseded ]]; then
                    mv -T -- "$scratch/superseded" "$destination/superseded.json"
                fi
            fi ;;
        resume|replay)
            if [[ -e $destination/owner.json ]]; then restore_identity; fi ;;
    esac
    if [[ $command == recovery ]]; then
        recovery_validation "$action" "$status"
    else
        emit_readiness "$action"
    fi
}

recovery_validation() {
    local action=$1 authority_status=$2
    [[ $action == prepare || $action == resume ]] || fail 'original run does not require publication'
    jq -e --arg action "$action" --slurpfile origin "$destination/origin.json" \
        --slurpfile facts "$destination/facts.json" --slurpfile selection "$destination/selection.json" '
        def passed: .status=="completed" and .conclusion=="success";
        $origin[0] as $o |
        select(.event==$o.event) | .pushes[] | select(.after==$o.event.after) |
        select({id:.activity_id,timestamp}==$o.activity and
            (.run|{id,run_number,run_attempt,head_sha})==($o.run|del(.created_at))) |
        ([.run.attempts[].jobs[]|select(.name=="source")]|last) as $source |
        ([.run.attempts[].jobs[]|select(.name=="build")]|last) as $build |
        ($source|passed and
            ([.steps[]|select(.name=="Validate pushed commit messages")]|length==1 and all(.[];passed))) and
        ($build|passed) and
        all(.run.attempts[]; .status=="completed") and
        (if $action=="prepare" then
            $selection[0].bundles==[] and
            all(.run.attempts[].jobs[]|select(.name=="release"); .status=="completed" and .conclusion=="skipped") and
            $facts[0][$o.event.after].writes=="zero" and
            all(["amd64","arm64"][]; $selection[0].producers[.].data.event==$o.event)
         else true end)
    ' "$destination/evidence.json" >/dev/null || fail 'missing original validation or unreachable writer proof'
    jq -n --argjson status "$authority_status" '
        {historical_workflow_gap:($status==3),
         git:"maintainer with permission to create the exact annotated tag"}' > "$destination/rights.json"
}

recovery() {
    [[ ${GITHUB_ACTIONS-} != true ]] || fail 'local recovery is unavailable in Actions'
    ready
}

resume() {
    local job hash
    rm -f -- "$destination/resume.json"
    load_context
    hash=$(hash_file "$destination/admission.json") || fail missing_admission
    job=$(jq -er --arg attempt "$GITHUB_RUN_ATTEMPT" '
        .run.attempts[-1] | select((.run_attempt|tostring)==$attempt and .status=="in_progress") |
        [.jobs[]|select(.name=="release" and .status=="in_progress")] |
        select(length==1) | .[0].id
    ' "$scratch/push") || fail missing_running_publisher
    jq -ceS --arg hash "$hash" --argjson job_id "$job" --argjson attempt "$GITHUB_RUN_ATTEMPT" \
        --slurpfile approval "$destination/admission.json" --slurpfile admitted "$destination/admitted.json" '
        {id,digest} as $proposal | $approval[0] as $a |
        select($admitted==[{operation:"resume",identity_sha256:.data.identity_sha256,
            owner:$proposal,admission_sha256:$hash}]) |
        select(.attempt<$attempt and
            (if $a.action=="prepare" then .data.admission==$a
             else $a.owner==$proposal and .data.identity_sha256==$a.identity_sha256 end)) |
        .data | {event,run_id,run_number} + {schema:1,$attempt,$job_id,$proposal,admission:$a}
    ' "$destination/owner.json" > "$scratch/resume" || fail inconsistent_resume_envelope
    mv -T -- "$scratch/resume" "$destination/resume.json"
}

admit() {
    local identity_sha256 admission_sha256 action operation owner=null
    rm -f -- "$destination"/{admitted,admission}.json
    load_context
    [[ ${READY_ACTION-} =~ ^(prepare|resume)$ && ${ADMISSION_SHA256-} =~ ^[0-9a-f]{64}$ &&
        -n ${ADMISSION_B64-} && ${#ADMISSION_B64} -le 4096 ]] || fail missing_writable_admission
    base64 --decode <<< "$ADMISSION_B64" > "$scratch/decoded" 2>/dev/null ||
        fail invalid_admission_encoding
    [[ $(base64 -w0 "$scratch/decoded") == "$ADMISSION_B64" ]] || fail noncanonical_admission_encoding
    admission_sha256=$(hash_file "$scratch/decoded") || fail unreadable_admission
    [[ $admission_sha256 == "$ADMISSION_SHA256" ]] || fail admission_digest_mismatch
    jq -cesS --arg run "$context_run" --arg action "$READY_ACTION" "$prepare_defs"'
        select(length==1) | .[0] | select(admission and .action==$action and (.run_id|tostring)==$run)
    ' "$scratch/decoded" > "$scratch/admission" || fail invalid_admission
    cmp -s "$scratch/admission" "$scratch/decoded" || fail noncanonical_admission
    jq -e --slurpfile approval "$scratch/admission" '
        def jobs($name):
            [.run.attempts[] | .run_attempt as $attempt |
                [.jobs[]|select(.name==$name)] |
                if length>1 then error("ambiguous job") else .[] | . + {$attempt} end];
        def passed: .status=="completed" and .conclusion=="success";
        $approval[0] as $a | (jobs("publication_ready")|last) as $ready |
        ($ready|passed) and $ready.id==$a.readiness_job_id and $ready.attempt==$a.readiness_attempt and
        (jobs("build")|last|passed) and
        .run.run_attempt as $current |
        (jobs("release")|last | .status=="in_progress" and .attempt==$current)
    ' "$scratch/push" >/dev/null || fail invalid_effective_readiness_or_publisher
    action=$(jq -er --arg run "$context_run" 'select((.run_id|tostring)==$run)|.action' \
        "$destination/decision.json") || fail missing_current_decision
    [[ $action =~ ^(prepare|resume|replay)$ ]] || fail admission_cannot_authorize_current_decision
    identity_sha256=$(hash_file "$destination/identity.json") || fail missing_current_identity
    jq -e --arg hash "$identity_sha256" '.identity_sha256==$hash' "$scratch/admission" >/dev/null ||
        fail fresh_admission_required
    case "$READY_ACTION/$action" in
        prepare/prepare)
            [[ ! -e $destination/owner.json ]] || fail competing_proposal
            if [[ -e $destination/superseded.json ]]; then
                jq -e --slurpfile a "$scratch/admission" '.attempt<$a[0].readiness_attempt' \
                    "$destination/superseded.json" >/dev/null || fail fresh_admission_required
            fi
            operation=prepare ;;
        prepare/resume|resume/resume|prepare/replay|resume/replay)
            owner=$(jq -ce --arg hash "$identity_sha256" --arg attempt "$GITHUB_RUN_ATTEMPT" \
                --slurpfile a "$scratch/admission" "$prepare_defs"'
                select(.data.identity_sha256==$hash and .attempt<($attempt|tonumber) and
                    (if $a[0].action=="prepare" then .data.admission==$a[0]
                     else $a[0].owner=={id,digest} end)) |
                {id,digest} | select(owner)
            ' "$destination/owner.json") || fail inconsistent_admission_owner
            if [[ $action == replay ]]; then
                jq -e --arg observed "$after" --argjson owner "$owner" '
                    .[$observed] | .writes=="complete" and .owner==$owner and .git_attempted==true
                ' "$destination/facts.json" >/dev/null || fail unexplained_git_completion
                operation=complete
            else
                operation=resume
            fi ;;
        *) fail incompatible_admission_transition ;;
    esac
    jq -cnS --arg operation "$operation" --arg identity_sha256 "$identity_sha256" \
        --argjson owner "$owner" --arg admission_sha256 "$admission_sha256" \
        '{$operation,$identity_sha256,$owner,$admission_sha256}' > "$scratch/admitted"
    mv -T -- "$scratch/admission" "$destination/admission.json"
    mv -T -- "$scratch/admitted" "$destination/admitted.json"
    printf 'operation=%s\n' "$operation" >> "${GITHUB_OUTPUT:-/dev/null}"
}

escape_summary() {
    # Everything between the fixed pre tags is literal text. Strip control
    # bytes and encode the characters that could terminate the HTML block.
    LC_ALL=C tr -d '\000-\010\013-\037\177' |
        sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

tool_pins() {
    local revision=$1 file=$2 kind
    kind=$(git cat-file --batch-check='%(objecttype)' <<< "$revision:$file") || return
    if [[ $kind == "$revision:$file missing" ]]; then return 0; fi
    [[ $kind == blob ]] || return 1
    git cat-file blob "$revision:$file" |
        sed -nE 's/^ARG ([A-Z0-9_]+_VERSION|NODE_MAJOR)=([^[:space:]]+).*$/\1=\2/p' |
        sort
}

render_summary() {
    local start=$1 sha subject labels path edition changed=false
    local -A touched
    printf '## %s: Base, OpenCode 1 and OpenCode 2\n\n' "$version"
    printf 'Range: %s to %s\n\n### Changes\n\n<pre>\n' "$start" "$after"
    git log --no-show-signature --encoding=UTF-8 --topo-order --reverse \
        --format='%H%x00%s' -z "$start..$after" > "$scratch/subjects"
    while IFS= read -r -d '' sha && IFS= read -r -d '' subject; do
        git diff-tree --root --diff-merges=first-parent --no-commit-id -r \
            --no-ext-diff --name-only -z --no-renames "$sha" > "$scratch/paths"
        touched=()
        while IFS= read -r -d '' path; do
            case $path in
                Dockerfile) touched[base]=1 ;;
                Dockerfile.OpenCode) touched[opencode1]=1 ;;
                Dockerfile.OpenCode2) touched[opencode2]=1 ;;
                *) touched[shared]=1 ;;
            esac
        done < "$scratch/paths"
        labels=''
        for edition in "${editions[@]}" shared; do
            if [[ -v touched[$edition] ]]; then labels+="${labels:+, }$edition"; fi
        done
        printf '%s [%s] ' "$sha" "${labels:-shared}"
        printf '%s\n' "$subject" | escape_summary
    done < "$scratch/subjects"
    printf '</pre>\n\n### Published tool pin changes\n\n<pre>\n'
    for edition in "${editions[@]}"; do
        tool_pins "$start" "${recipe[$edition]}" > "$scratch/old-pins"
        tool_pins "$after" "${recipe[$edition]}" > "$scratch/new-pins"
        if ! cmp -s "$scratch/old-pins" "$scratch/new-pins"; then
            changed=true
            printf '%s\n' "$edition"
            comm -23 "$scratch/old-pins" "$scratch/new-pins" | sed 's/^/  old: /' | escape_summary
            comm -13 "$scratch/old-pins" "$scratch/new-pins" | sed 's/^/  new: /' | escape_summary
        fi
    done
    if [[ $changed == false ]]; then printf 'None.\n'; fi
    printf '</pre>\n\n### Invalid ancestor declarations\n\n<pre>\n'
    jq -er '.invalid_ancestor_shas | if .==[] then "None." else .[] end' "$destination/result.json"
    printf '</pre>\n'
}

prepare_records() {
    local arch edition tmp=$scratch
    for arch in amd64 arm64; do
        jq -ces --arg arch "$arch" --slurpfile selection "$destination/selection.json" \
            --slurpfile event "$scratch/event" --slurpfile push "$scratch/push" "$prepare_defs"'
            $selection[0].producers[$arch] as $p | $push[0].run as $run |
            select(length==1 and ($selection|length)==1 and .[0]==$p.data.records and
                $p.data.event==$event[0] and $p.data.run_id==$run.id and $p.data.run_number==$run.run_number and
                $p.data.arch==$arch and $p.data.job_id==$p.job_id and $p.data.attempt==$p.attempt and
                ($p.id|posint) and ($p.job_id|posint) and ($p.attempt|posint) and
                ($p.digest|test("^sha256:[0-9a-f]{64}\\z")) and
                any($run.attempts[]|select(.run_attempt==$p.attempt)|.jobs[];
                    .id==$p.job_id and .status=="completed" and .conclusion=="success")) | .[0]
        ' "$destination/records-$arch.json" > "$scratch/$arch.json" ||
            fail "inconsistent verified $arch records"
    done
    jq -ne --slurpfile amd64 "$scratch/amd64.json" --slurpfile arm64 "$scratch/arm64.json" \
        -f "$scripts/release.jq" > "$scratch/indexes" || fail invalid_release_records
    for edition in "${editions[@]}"; do
        jq -ceS --arg edition "$edition" '.[$edition]' "$scratch/indexes" > "$scratch/prepared/$edition"
        for arch in amd64 arm64; do
            jq -ec --arg edition "$edition" '.[]|select(.image==$edition)' \
                "$scratch/$arch.json" > "$scratch/$edition-$arch"
        done
    done
    # A plain function call preserves the walker's errexit checks. Inherit
    # the diagnostic trap into its nested calls for the affected reference.
    set -E
    trap 'fail "family verification failed for ${active_ref:-unknown}: ${failed_digest:-record or ancestry}"' ERR
    phase=release_preflight active_ref='' downloaded=0 unique=0 reused=0
    verify_family "$scratch" "$scratch/ledger"
    trap - ERR
    set +E
}

render() {
    local start version epoch edition oid digest
    rm -f -- "$destination"/{identity,targets}.json
    load_context
    load_inventory
    activity_clock
    version=$(jq -er --arg run "$context_run" '
        select(.action=="prepare" and (.run_id|tostring)==$run) | .version
    ' "$destination/decision.json") || fail not_a_fresh_preparation
    jq -e --arg version "$version" --slurpfile e "$scratch/evidence" '
        .status=="preview" and .proposed_version==$version and
        {before,after,repository,ref}==($e[0].event|{before,after,repository,ref})
    ' "$destination/result.json" >/dev/null || fail stale_calculator_result
    jq -e --slurpfile result "$destination/result.json" '
        (if .prior_release==null then null else .prior_release|{tag,sha} end)==$result[0].prior_release
    ' "$destination/baseline.json" >/dev/null || fail inconsistent_baseline
    [[ $version =~ $exact ]] || fail invalid_proposed_version
    start=$(jq -r '.prior_release.sha // .before' "$destination/result.json")
    mkdir -- "$scratch/prepared"
    prepare_records
    render_summary "$start" > "$scratch/summary"
    # Keep the annotation and the JSON field identical even if a commit
    # contains invalid UTF-8 despite Git's requested output encoding.
    jq -Rrsj . "$scratch/summary" > "$scratch/prepared/summary"
    for edition in "${editions[@]}"; do
        digest=$(hash_file "$scratch/prepared/$edition") || fail "cannot hash $edition index"
        printf '%s\tsha256:%s\n' "$edition" "$digest"
    done | jq -RnS '[inputs|split("\t")|{key:.[0],value:.[1]}]|from_entries' > "$scratch/digests"
    {
        printf 'object %s\ntype commit\ntag %s\n' "$after" "$version"
        printf 'tagger github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com> %s +0000\n\n' "$epoch"
        jq -cS --arg run_id "$context_run" --arg run_number "$GITHUB_RUN_NUMBER" \
            --slurpfile digests "$scratch/digests" '{before,after,$run_id,$run_number,digests:$digests[0]}' "$scratch/event"
        printf '\n'
        cat "$scratch/prepared/summary"
    } > "$scratch/prepared/tag"
    oid=$(git hash-object -t tag "$scratch/prepared/tag") || fail invalid_git_tag
    [[ $(git mktag < "$scratch/prepared/tag") == "$oid" ]] || fail invalid_git_tag

    cp -- "$scratch"/{amd64.json,arm64.json,digests} "$scratch/prepared/"
    rm -rf -- "$destination/prepared"
    mv -T -- "$scratch/prepared" "$destination/prepared"
    bash "$scripts/release-inventory.sh" snapshot "$destination" "$version"
    jq -ceS --arg oid "$oid" --arg workflow_path "$workflow_path" --arg version "$version" \
        --slurpfile event "$scratch/event" --slurpfile activity "$scratch/activity" \
        --slurpfile activation "$scratch/activation" --slurpfile push "$scratch/push" \
        --slurpfile baseline "$destination/baseline.json" --slurpfile request "$destination/request.json" \
        --slurpfile result "$destination/result.json" --slurpfile digests "$scratch/digests" \
        --slurpfile selection "$destination/selection.json" '
        select(.git.desired==$oid and (.registry|length)==14) |
        {repository:$event[0].repository,$workflow_path,ref:$event[0].ref,event:$event[0],activity:$activity[0],
         run_id:$push[0].run.id,run_number:$push[0].run.run_number,activation:$activation[0],
         prior_release:$baseline[0].prior_release,predecessors:$request[0].predecessors,
         producers:($selection[0].producers|map_values({id,digest,job_id,attempt})),
         winning_declaration:$result[0].winning_declaration,winning_sha:$result[0].winning_sha,
         $version,targets:.,digests:$digests[0]}
    ' "$destination/targets.json" > "$scratch/identity" || fail invalid_proposal_identity
    mv -T -- "$scratch/identity" "$destination/identity.json"
}

freeze() {
    local identity_sha256 admission_sha256=null edition publish_attempt=null attempt=null archive_id=''
    rm -f -- "$destination/release.json"
    if [[ $command == freeze ]]; then render; else archive_id=$3; fi
    identity_sha256=$(hash_file "$destination/identity.json") || fail unreadable_identity
    if [[ $command == freeze ]]; then
        admission_sha256=$(hash_file "$destination/admission.json") || fail missing_admission
        jq -cesS --arg identity_sha256 "$identity_sha256" --arg admission_sha256 "$admission_sha256" \
        --arg run "$context_run" --arg attempt "$GITHUB_RUN_ATTEMPT" \
        --slurpfile admitted "$destination/admitted.json" "$prepare_defs"'
        select(length==1) | .[0] |
        select(keys==["action","identity_sha256","owner","readiness_attempt","readiness_job_id","run_id","schema"] and
            .schema==1 and .action=="prepare" and .owner==null and .identity_sha256==$identity_sha256 and
            (.run_id|posint and tostring==$run) and (.readiness_job_id|posint) and
            (.readiness_attempt|posint and .<=($attempt|tonumber)) and
            $admitted==[{operation:"prepare",owner:null,$identity_sha256,$admission_sha256}])
    ' "$destination/admission.json" > "$scratch/admission" || fail admission_does_not_match_preparation
        cmp -s "$destination/admission.json" "$scratch/admission" || fail noncanonical_admission
        publish_attempt=$(jq -ce --arg attempt "$GITHUB_RUN_ATTEMPT" "$prepare_defs"'
        [.run.attempts[] | select((.run_attempt|tostring)==$attempt and .status=="in_progress")] |
        select(length==1) | .[0] |
        [.jobs[] | select(.name=="release")] |
        select(length==1) | .[0] | select(.status=="in_progress" and (.id|posint)) | .id
        ' "$scratch/push") || fail missing_running_publisher
        attempt=$GITHUB_RUN_ATTEMPT
    else
        [[ ${GITHUB_ACTIONS-} != true && $archive_id =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$ ]] ||
            fail invalid_owner_archive_id
        load_context
        load_inventory
        cp -- "$destination/prepared"/{amd64.json,arm64.json,digests} "$scratch/"
        printf 'null\n' > "$scratch/admission"
    fi
    base64 -w0 "$destination/prepared/tag" > "$scratch/tag-b64"
    if [[ -f $destination/superseded.json ]]; then
        cp -- "$destination/superseded.json" "$scratch/superseded"
    else
        printf 'null\n' > "$scratch/superseded"
    fi
    for edition in "${editions[@]}"; do
        base64 -w0 "$destination/prepared/$edition" > "$scratch/index-b64"
        jq -cn --arg edition "$edition" --rawfile bytes "$scratch/index-b64" --slurpfile digests "$scratch/digests" \
            '{key:$edition,value:{$bytes,digest:$digests[0][$edition]}}'
    done > "$scratch/index-rows"
    jq -cnS --arg admission_sha256 "$admission_sha256" --arg identity_sha256 "$identity_sha256" \
        --argjson attempt "$attempt" --argjson job_id "$publish_attempt" --arg archive_id "$archive_id" \
        --slurpfile identity "$destination/identity.json" --slurpfile admission "$scratch/admission" \
        --slurpfile baseline "$destination/baseline.json" --slurpfile inventory "$scratch/inventory" \
        --slurpfile request "$destination/request.json" --slurpfile result "$destination/result.json" \
        --slurpfile amd64 "$scratch/amd64.json" --slurpfile arm64 "$scratch/arm64.json" \
        --slurpfile push "$scratch/push" --slurpfile indexes "$scratch/index-rows" \
        --slurpfile superseded "$scratch/superseded" \
        --rawfile tag_bytes "$scratch/tag-b64" --rawfile summary "$destination/prepared/summary" '
        $identity[0] | {event,activity,activation,run_id,run_number,workflow_path,version,targets,producers,predecessors} +
        {schema:1,$attempt,$job_id,identity:$identity[0],$identity_sha256,admission:$admission[0],$admission_sha256,
          baseline:$baseline[0],migration:(if .prior_release==null then $inventory[0].migration else null end),
          superseded:$superseded[0],
         request:$request[0],result:$result[0],records:{amd64:$amd64[0],arm64:$arm64[0]},
         jobs:[$push[0].run.attempts[] | .run_attempt as $attempt |
             .jobs[] | select(.id as $id | (.name=="build" or .name=="publication_ready" or
                $id==$job_id or any($identity[0].producers[]; .job_id==$id))) | . + {$attempt}],
         indexes:($indexes|from_entries),tag:{bytes:$tag_bytes,oid:.targets.git.desired},$summary} +
         (if $archive_id=="" then {} else {$archive_id,admission_sha256:null} end)
    ' > "$scratch/release"
    mv -T -- "$scratch/release" "$destination/release.json"
    cat -- "$destination/prepared/summary" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
}

freeze_recovery() {
    freeze "$@"
}

[[ -d ${2-} && ( ($# == 2 && $1 =~ ^(decide|render|freeze|ready|admit|resume|recovery)$) ||
    ($# == 3 && $1 == freeze_recovery) ) ]] ||
    fail 'usage: decide D | render D | freeze D | ready D | admit D | resume D'
command=$1
destination=$(cd -- "$2" && pwd -P)
scratch=$(mktemp -d -- "$destination/.prepare.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
"$command" "$@"
