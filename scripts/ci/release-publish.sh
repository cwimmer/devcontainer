#!/usr/bin/env bash
# jq expressions are literal. ShellCheck follows changes in source fixture
# scripts into this file's subshell even though their scope is isolated.
# shellcheck disable=SC2016,SC2031
set +x
set -euo pipefail
export LC_ALL=C GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1
umask 077
# shellcheck source=scripts/ci/release-inventory.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/release-inventory.sh"

scripts=$(cd -- "$here" && pwd)
context=${GITHUB_SHA:-unknown}
context_run=${GITHUB_RUN_ID:-unknown}

fail() {
    printf 'Release publication: %s (push %s, run %s)\n' "$1" "$context" "$context_run" >&2
    exit 2
}

hash_file() {
    local sum
    sum=$(sha256sum < "$1") || return
    printf '%s' "${sum%% *}"
}

verify_bundle() {
    local bundle=$1 edition version prior digest oid
    jq -ceS '.data.identity' "$bundle" > "$scratch/identity" || return
    jq -cS '.data.admission' "$bundle" > "$scratch/admission" || return
    jq -e --arg identity "$(hash_file "$scratch/identity")" \
        --arg admission "$(hash_file "$scratch/admission")" --slurpfile e "$destination/evidence.json" '
        .data as $b |
        ([$e[0].pushes[] | select(.after==$b.event.after and .before==$b.event.before)]|first) as $p |
        ([$p.run.attempts[] | select($b.archive_id!=null or .run_attempt<=$b.attempt) |
            .run_attempt as $attempt | .jobs[] | . + {$attempt}]) as $jobs |
        def job($name): [$jobs[]|select(.name==$name)]|last;
        def passed: .status=="completed" and .conclusion=="success";
        job("build") as $build |
        select($p!=null and $b.activity==($p|{id:.activity_id,timestamp}) and
            $b.activation==$e[0].activation and ($build|passed) and
            all($b.producers|to_entries[]; .value as $producer |
                job(if .key=="amd64" then "trusted (amd64, ubuntu-24.04)"
                    else "trusted (arm64, ubuntu-24.04-arm)" end) |
                passed and .id==$producer.job_id and .attempt==$producer.attempt and .attempt<=$build.attempt)) |
        .data | .identity_sha256==$identity and
        (if $b.archive_id==null then
            .admission_sha256==$admission and .admission.identity_sha256==$identity
         else .attempt==null and .job_id==null and .admission==null and .admission_sha256==null and
            .run_id==$p.run.id and .run_number==$p.run.run_number end) and
        ({event,activity,activation,run_id,run_number,workflow_path,version,targets,producers,predecessors} ==
          (.identity|{event,activity,activation,run_id,run_number,workflow_path,version,targets,producers,predecessors})) and
        .baseline.prior_release==.identity.prior_release and
        .tag.oid==.targets.git.desired and .targets.git=={ref:("refs/tags/"+.version),prior:null,desired:.tag.oid} and
        (.targets.registry|length)==14
    ' "$bundle" >/dev/null || return
    version=$(jq -er .data.version "$bundle") || return
    release_refs "$version" > "$scratch/refs" || return
    jq -er '.data.targets.registry[]|[.edition,.ref]|@tsv' "$bundle" > "$scratch/target-refs" || return
    cmp -s "$scratch/refs" "$scratch/target-refs" || return
    jq -er .data.tag.bytes "$bundle" | base64 -d > "$scratch/tag" || return
    oid=$(git hash-object -t tag "$scratch/tag") || return
    [[ $oid == "$(jq -er .data.tag.oid "$bundle")" &&
        $(head -n3 "$scratch/tag") == "object $(jq -er .data.event.after "$bundle")"$'\n'"type commit"$'\n'"tag $version" ]] ||
        return 1
    for edition in "${editions[@]}"; do
        jq -er --arg edition "$edition" '.data.indexes[$edition].bytes' "$bundle" |
            base64 -d > "$scratch/$edition" || return
        digest="sha256:$(hash_file "$scratch/$edition")"
        jq -e --arg edition "$edition" --arg digest "$digest" '
            .data | .indexes[$edition].digest==$digest and .identity.digests[$edition]==$digest and
            all(.targets.registry[]|select(.edition==$edition);
                .desired==$digest and (.prior==null or (.prior|test("^sha256:[0-9a-f]{64}\\z"))))
        ' "$bundle" >/dev/null || return
    done
    # Verify the machine-readable annotation separately from the human body.
    sed -n '6p' "$scratch/tag" | jq -e --slurpfile bundle "$bundle" '
        $bundle[0].data as $b |
        .==($b.event | {before,after} + {run_id:($b.run_id|tostring),
            run_number:($b.run_number|tostring),digests:$b.identity.digests})
    ' >/dev/null || return
    tail -n +8 "$scratch/tag" > "$scratch/annotation-summary"
    jq -rj .data.summary "$bundle" > "$scratch/bundle-summary" || return
    cmp -s "$scratch/annotation-summary" "$scratch/bundle-summary" || return
    if [[ $(jq -r .data.baseline.prior_release "$bundle") == null ]]; then
        jq -e '
            .data as $b | $b.migration | length==5 and (map(.ref)|unique|length)==5 and
            all(.[]; . as $p | .present and .graph.verified and
                .revision==$b.baseline.migration.revision and .run==$b.baseline.migration.run and
                any($b.targets.registry[];.ref==$p.ref and .edition==$p.edition and .prior==$p.digest))
        ' "$bundle" >/dev/null || return
        promotion_refs | sort > "$scratch/migration-refs"
        jq -r '.data.migration[]|[.edition,.ref]|@tsv' "$bundle" | sort > "$scratch/migration-targets" || return
        cmp -s "$scratch/migration-refs" "$scratch/migration-targets" || return
        jq -cr '.data.migration[]' "$bundle" > "$scratch/migration-rows" || return
        while IFS= read -r prior; do
            jq -er .bytes <<< "$prior" | base64 -d > "$scratch/prior" || return
            [[ "sha256:$(hash_file "$scratch/prior")" == "$(jq -er .digest <<< "$prior")" ]] || return 1
        done < "$scratch/migration-rows"
    fi
    jq -c '{key:(.id|tostring),value:(.data|{admission_sha256})}' "$bundle"
}

recovery_targets() {
    [[ ${GITHUB_ACTIONS-} != true ]] || fail local_recovery_is_unavailable_in_actions
    local ref prior desired actual observed oid git_status=null ordinal=0
    bundle=$destination/recovery-owner.json
    verify_bundle "$bundle" >/dev/null || fail invalid_recovery_bundle
    verify_graphs
    : > "$scratch/recovery-targets"
    while IFS=$'\t' read -r ref prior desired; do
        ordinal=$((ordinal+1))
        actual=$(registry_digest "$ref") || fail "cannot read $ref for recovery"
        [[ $actual == "$desired" || $actual == "$prior" ]] || fail "conflicting recovery destination $ref"
        jq -cn --arg ref "$ref" --arg observed "$actual" --arg desired "$desired" --argjson ordinal "$ordinal" '
            {$ordinal,$ref,observed:(if $observed=="null" then null else $observed end),$desired}
        ' >> "$scratch/recovery-targets"
    done < <(jq -r '.data.targets.registry[] | [.ref,(.prior // "null"),.desired]|@tsv' "$bundle")
    read -r ref oid < <(jq -er '.data.targets.git|[.ref,.desired]|@tsv' "$bundle")
    observed=$(git_state "$ref") || fail cannot_verify_git_destination
    if [[ -n $observed ]]; then
        if [[ $# != 1 || $1 != restart || $observed != "$oid"$'\t'"$ref"$'\n'"$context"$'\t'"$ref^{}" ]] ||
            ! git cat-file tag "$oid" > "$scratch/readback-tag" ||
            ! cmp -s "$scratch/tag" "$scratch/readback-tag"; then
            fail git_destination_changed_before_recovery
        fi
        git_status=$oid
    fi
    jq -s --arg git "$git_status" '
        {observations:.,git:(if $git=="null" then null else $git end),
         remaining:([.[]|select(.observed!=.desired)|.ref]+(if $git=="null" then ["git"] else [] end))}
    ' "$scratch/recovery-targets"
}

verify_migration_graphs() {
    local row ref edition n=0
    jq -c '.data.migration[]?' "$bundle" > "$scratch/frozen-migration"
    [[ -s $scratch/frozen-migration ]] || return 0
    bash "$scripts/release-evidence.sh" migration "$destination" > "$scratch/migration-origin"
    jq -e --slurpfile origin "$scratch/migration-origin" '.data.baseline==$origin[0]' "$bundle" >/dev/null ||
        fail changed_migration_origin
    : > "$scratch/verified-migration"
    while IFS= read -r row; do
        n=$((n+1))
        read -r edition ref < <(jq -r '[.edition,.ref]|@tsv' <<< "$row")
        jq -er .bytes <<< "$row" | base64 -d > "$scratch/migration-index"
        parse_index "$scratch/migration-index" > "$scratch/migration-metadata" ||
            fail "invalid frozen migration index for $ref"
        jq -e --argjson row "$row" '.==($row|{revision,run,platforms})' \
            "$scratch/migration-metadata" >/dev/null || fail "migration metadata drift for $ref"
        set -E
        trap 'fail "cannot verify frozen migration graph for $ref"' ERR
        read_graph "${ref%:*}" "$edition" "$scratch/migration-index" \
            "$scratch/migration-metadata" "$scratch/migration-$n"
        trap - ERR
        set +E
        jq -cn --argjson row "$row" --slurpfile graph "$scratch/migration-$n/graph" '
            $row + {graph:$graph[0]}
        ' >> "$scratch/verified-migration"
    done < "$scratch/frozen-migration"
    jq -ces 'group_by(.edition) |
        select(all(.[];(map(.digest)|unique|length)==1)) |
        map({key:.[0].edition,value:.[0]})|from_entries
    ' "$scratch/verified-migration" > "$scratch/migration-family" || fail inconsistent_frozen_migration
    family_ancestry "$scratch/migration-family" || fail invalid_frozen_migration_ancestry
}

# Only retain the exact credential-free response when every byte is an
# allowlisted OCI error. Diagnostic details can echo arbitrary input.
safe_rejection() {
    [[ $(stat -c %s -- "$1") -le 1024 ]] &&
        jq -eRs 'test("\\A\\s*\\{\\s*\"errors\"\\s*:\\s*\\[\\s*\\{\\s*\"code\"\\s*:\\s*\"MANIFEST_INVALID\"\\s*" +
            "(,\\s*\"message\"\\s*:\\s*\"(manifest invalid|manifest is invalid|invalid manifest)\"\\s*)?" +
            "\\}\\s*\\]\\s*\\}\\s*\\z")' "$1" >/dev/null
}

check_receipt() {
    local receipt=$1 owner rejected=false
    owner=$(jq -c --slurpfile r "$receipt" '
        $r[0].data.proposal as $p | .bundles[] | select(.id==$p.id and .digest==$p.digest)
    ' "$destination/selection.json") || return
    jq -e --argjson owner "${owner:-null}" '
        .data as $r | ($owner.data.targets|.registry+[.git]) as $targets |
        def target: .ordinal as $n | $targets[$n-1];
        all($r.verified[]; target as $target | .ref==$target.ref and .observed==$target.desired) and
        ($r.request==null or ($r.request|target as $target | .ref==$target.ref and .desired==$target.desired))
    ' "$receipt" >/dev/null || return
    if jq -e '.data | .reason=="definitive_rejection" and .phase=="registry-01" and
        .verified==[] and (.request | .ordinal==1 and .sends==1 and .redirects==0 and .retries==0 and
            .transport_exit==0 and .http_status==400 and .registry_code=="MANIFEST_INVALID")' \
        "$receipt" >/dev/null; then
        jq -er '.data.request.rejection_body_base64' "$receipt" | base64 -d > "$scratch/rejection" || return
        [[ $(hash_file "$scratch/rejection") == "$(jq -er '.data.request.response_sha256' "$receipt")" ]] &&
            safe_rejection "$scratch/rejection" || return 1
        rejected=true
    fi
    jq -c --argjson rejected "$rejected" '{key:(.id|tostring),value:{$rejected}}' "$receipt"
}

block_fact() {
    local reason=$1 target=${2:-null} file="$destination/facts.json"
    if [[ ! -s $file ]]; then printf '{}\n' > "$file"; fi
    jq --arg sha "$context" --arg run "$context_run" --arg reason "$reason" --argjson target "$target" '
        .[$sha] = {writes:"unknown",publication:"blocked",$reason,proof:[],run_id:$run} +
            (if $target==null then {} else {$target} end)
    ' "$file" > "$scratch/blocked-facts" || return
    mv -T -- "$scratch/blocked-facts" "$file"
}

reconcile() {
    local archive row blocking completion=${1:-/dev/null}
    [[ $# == 0 || ${GITHUB_ACTIONS-} != true ]] || fail local_recovery_is_unavailable_in_actions
    rm -f -- "$destination"/{facts,owner}.json
    : > "$scratch/checks"
    jq -c '.bundles[], .resumes[], .outcomes[]' "$destination/selection.json" > "$scratch/entries"
    while IFS= read -r archive; do
        context=$(jq -r '.data.event.after // .data.after' <<< "$archive")
        context_run=$(jq -r '.data.run_id' <<< "$archive")
        printf '%s\n' "$archive" > "$scratch/entry"
        case $(jq -r '.name|split("-")[0]' <<< "$archive") in
            release) verify_bundle "$scratch/entry" >> "$scratch/checks" || {
                block_fact invalid_frozen_proposal
                fail invalid_frozen_proposal
            } ;;
            resume)
                jq -cS '.data.admission' "$scratch/entry" > "$scratch/admission"
                jq -cn --arg id "$(jq -er '.id|tostring' <<< "$archive")" \
                    --arg admission_sha256 "$(hash_file "$scratch/admission")" \
                    '{key:$id,value:{$admission_sha256}}' >> "$scratch/checks" ;;
            outcome) check_receipt "$scratch/entry" >> "$scratch/checks" || {
                block_fact invalid_outcome_evidence
                fail invalid_outcome_evidence
            } ;;
        esac
    done < "$scratch/entries"
    jq -cs from_entries "$scratch/checks" > "$scratch/checked"
    context=${GITHUB_SHA:-unknown} context_run=${GITHUB_RUN_ID:-unknown}
    jq -en --slurpfile evidence "$destination/evidence.json" --slurpfile inventory "$destination/inventory.json" \
        --slurpfile selection "$destination/selection.json" --slurpfile checked "$scratch/checked" \
        --slurpfile local_completion "$completion" \
        -f "$scripts/release-reconcile.jq" > "$scratch/facts" || {
        block_fact inconsistent_reconciliation_evidence
        fail inconsistent_reconciliation_evidence
    }
    mv -T -- "$scratch/facts" "$destination/facts.json"
    check_candidate_destinations
    row=$(jq -ce --slurpfile e "$destination/evidence.json" '.[$e[0].event.after]' "$destination/facts.json")
    if jq -e '.owner!=null and .reason!="unsettled_alias"' <<< "$row" >/dev/null; then
        jq -ce --argjson fact "$row" '.bundles[] | select({id,digest}==$fact.owner)' \
            "$destination/selection.json" > "$scratch/owner" || fail missing_authentic_owner
        mv -T -- "$scratch/owner" "$destination/owner.json"
    fi
    blocking=$(jq -cr --slurpfile facts "$destination/facts.json" '
        first(.pushes[] | .after as $sha | $facts[0][$sha] as $fact | select($fact.writes=="unknown") |
            [$sha,(.run.id|tostring),$fact.reason] | @tsv) // empty
    ' "$destination/evidence.json")
    if [[ -n $blocking ]]; then
        IFS=$'\t' read -r context context_run blocking <<< "$blocking"
        fail "$blocking"
    fi
}

check_candidate_destinations() {
    local ref hash scanned reason target
    jq -r '[.bundles[].data.targets.registry[].ref]|unique[]' \
        "$destination/selection.json" > "$scratch/candidate-refs"
    while IFS= read -r ref; do
        # Scan ordinarily reads listed tags. Direct reads of frozen names
        # also establish absence, even when neither transport listed them.
        scanned=$(jq -r --arg ref "$ref" \
            'first(.registry[]|select(.ref==$ref)|.digest) // "null"' "$destination/inventory.json")
        reason=registry_discovery_drift
        hash=$(registry_digest "$ref") || { hash=null; reason=candidate_read_failed; }
        if [[ $reason == candidate_read_failed || $hash != "$scanned" ]]; then
            read -r context context_run < <(jq -r --arg ref "$ref" '
                first(.bundles[] | select(any(.data.targets.registry[]; .ref==$ref))) |
                .data | [.event.after,(.run_id|tostring)] | @tsv
            ' "$destination/selection.json")
            target=$(jq -cn --arg ref "$ref" --arg expected "$scanned" --arg observed "$hash" \
                --arg reason "$reason" 'def digest: if .=="null" then null else . end;
                {$ref,expected:($expected|digest),observed:($observed|digest),
                observation:(if $reason=="candidate_read_failed" then "unreadable" else "direct" end)}')
            block_fact "$reason" "$target"
            fail "$reason for $ref"
        fi
    done < "$scratch/candidate-refs"
}

execution_context() {
    local event
    [[ ${GITHUB_WORKFLOW_REF-} == cwimmer/devcontainer/.github/workflows/image-build.yaml@refs/heads/main &&
        ${GITHUB_RUN_ATTEMPT-} =~ ^[1-9][0-9]*$ ]] || fail untrusted_workflow
    event=$(
        # shellcheck source=scripts/ci/release-evidence.sh
        source "$scripts/release-evidence.sh"
        read_original_event
    ) || fail invalid_original_event
    jq -e --argjson event "$event" '
        .event==$event
    ' "$destination/evidence.json" >/dev/null || fail stale_original_event
    [[ $(git rev-parse --verify HEAD) == "$context" ]] || fail incorrect_checkout
}

graph_failure() {
    local edition ref manifest
    local -a affected=()
    while IFS=$'\t' read -r edition ref; do
        [[ ${ref%:*} == "${active_repository:-}" ]] || continue
        if [[ $ref == "$active_ref" ]] ||
            jq -e --arg ref "$active_ref" --arg edition "$edition" '
                any(.data.targets.registry[]; .ref==$ref and .edition==$edition)
            ' "$bundle" >/dev/null; then
            affected+=("$ref")
        elif [[ -n ${failed_digest:-} ]]; then
            if jq -e --arg edition "$edition" --arg digest "$failed_digest" '
                any(.data.records[][] | select(.image==$edition) |
                   (.manifest,.config,.layers[],.attestations[]); .digest==$digest)
            ' "$bundle" >/dev/null; then
                affected+=("$ref")
                continue
            fi
            while IFS= read -r manifest; do
                if [[ $manifest == "$failed_digest" ]] ||
                    jq -e --arg digest "$failed_digest" 'any((.config, .layers[]); .digest==$digest)' \
                        "$scratch/ledger/$active_repository/blobs/sha256/${manifest#*:}" >/dev/null 2>&1; then
                    affected+=("$ref")
                    break
                fi
            done < <(jq -r '.manifests[].digest' "$scratch/$edition")
        fi
    done < <(jq -r '.data.targets.registry[]|[.edition,.ref]|@tsv' "$bundle")
    printf '%s\n' "${affected[@]}" | jq -n --arg ref "${active_ref:-}" --arg digest "${failed_digest:-}" '
        {phase:"release_verification",$ref,$digest,affected:[inputs | select(length>0)]}
    ' --raw-input > "$scratch/descriptor-failure" &&
        mv -T -- "$scratch/descriptor-failure" "$destination/descriptor-failure.json" || :
    fail "live family verification failed for ${active_ref:-unknown}: ${failed_digest:-record or ancestry}"
}

verify_graphs() {
    local edition arch
    for arch in amd64 arm64; do
        jq -ce --arg arch "$arch" '.data.records[$arch]' "$bundle" > "$scratch/records-$arch.json"
    done
    jq -ne --slurpfile amd64 "$scratch/records-amd64.json" --slurpfile arm64 "$scratch/records-arm64.json" \
        -f "$scripts/release.jq" > "$scratch/reconstructed" || fail invalid_frozen_records
    for edition in "${editions[@]}"; do
        jq -ceS --arg edition "$edition" '.[$edition]' "$scratch/reconstructed" > "$scratch/reconstructed-index"
        cmp -s "$scratch/reconstructed-index" "$scratch/$edition" ||
            fail "frozen records do not reconstruct the $edition index"
        for arch in amd64 arm64; do
            jq -ce --arg edition "$edition" --arg arch "$arch" '
                [.data.records[$arch][]|select(.image==$edition)] | select(length==1)|.[0]
            ' "$bundle" > "$scratch/$edition-$arch"
        done
    done
    # Cache only within this invocation. The last check requests live
    # descriptors even when the walker has already checked a shared blob.
    phase=release_verification active_ref='' downloaded=0 unique=0 reused=0
    set -E
    trap graph_failure ERR
    verify_family "$scratch" "$scratch/ledger"
    trap - ERR
    set +E
}

registry_digest() {
    local status
    if tag_read "$1"; then
        digest_file "$tmp/body"
    else
        status=$?
        [[ $status == 1 ]] || return "$status"
        printf 'null'
    fi
}

git_state() {
    local ref=$1
    git ls-remote --tags "$remote_git" > "$scratch/git-list" 2>/dev/null || return
    awk -v ref="$ref" '$2==ref || $2==ref "^{}" {print}' "$scratch/git-list"
}

prearm_projection() {
    local dir=$1 job=$2
    jq -cS --argjson job "$job" '
        (.pushes[].run.attempts[].jobs[] | select(.id==$job)) |=
            {id,name,status,conclusion,started_at,completed_at}
    ' "$dir/evidence.json"
}

preflight_receipt() {
    local reason=$1 job
    job=$(jq -er --arg sha "$context" --arg attempt "$GITHUB_RUN_ATTEMPT" '
        .pushes[]|select(.after==$sha) | .run.attempts[-1] |
        select((.run_attempt|tostring)==$attempt) |
        [.jobs[]|select(.name=="release" and .status=="in_progress")] | select(length==1) | .[0].id
    ' "$destination/evidence.json") || fail missing_running_publisher
    jq -cS --slurpfile e "$destination/evidence.json" --slurpfile a "$destination/admission.json" \
        --slurpfile admitted "$destination/admitted.json" --argjson job_id "$job" \
        --argjson attempt "$GITHUB_RUN_ATTEMPT" --arg reason "$reason" '
        ($e[0].event | {repository,ref,before,after}) +
        ($a[0] | {run_id,readiness_job_id,readiness_attempt}) +
        {schema:1,workflow_path:".github/workflows/image-build.yaml",$attempt,$job_id,
         admission_sha256:$admitted[0].admission_sha256,
         proposal:null,phase:"preflight",$reason,request:null,verified:[]}
    ' "$destination/admitted.json" > "$scratch/preflight"
    mv -T -- "$scratch/preflight" "$destination/preflight-outcome.json"
}

arm() {
    local operation kind name id digest admitted attempt job original observed r ordinal=0
    [[ ! -e $destination/progress.json && ! -e $destination/armed.json ]] || fail already_armed
    execution_context
    operation=$(jq -er '.operation|select(IN("prepare","resume"))' "$destination/admitted.json") ||
        fail no_writable_operation
    admitted=$(hash_file "$destination/admission.json") || fail missing_admission
    [[ $admitted == "$(jq -er '.admission_sha256' "$destination/admitted.json")" ]] ||
        fail admission_changed_since_validation
    preflight_receipt invalid_evidence
    rm -f -- "$destination"/{descriptor-failure,verified-upload}.json
    if [[ $operation == prepare ]]; then kind=release; else kind=resume; fi
    name="$kind-$context_run-$GITHUB_RUN_ATTEMPT"
    id=${ARTIFACT_ID-}
    digest=${ARTIFACT_DIGEST-}
    bash "$scripts/release-artifacts.sh" verify "$destination" "$name" "$id" "$digest" > "$scratch/upload"
    read -r attempt job < <(jq -r '[.attempt,(.job_id|tostring)]|@tsv' "$scratch/upload")
    jq -e --slurpfile a "$destination/admission.json" --argjson attempt "$attempt" --argjson job "$job" '
        .admission==$a[0] and .attempt==$attempt and .job_id==$job
    ' "$destination/$kind.json" >/dev/null || fail uploaded_admission_mismatch
    if [[ $operation == prepare ]]; then
        jq -c --slurpfile data "$destination/release.json" '. + {data:$data[0]}' "$scratch/upload" > "$scratch/original"
    else
        jq -e --slurpfile admitted "$destination/admitted.json" '.proposal==$admitted[0].owner' \
            "$destination/resume.json" >/dev/null || fail uploaded_owner_mismatch
        cp -- "$destination/owner.json" "$scratch/original"
    fi
    bundle=$scratch/original
    verify_bundle "$bundle" > /dev/null || fail invalid_frozen_proposal
    jq -e --slurpfile admitted "$destination/admitted.json" '.data.identity_sha256==$admitted[0].identity_sha256' \
        "$bundle" >/dev/null || fail uploaded_identity_mismatch
    jq '{id,digest,data:(.data|{version,run_id,targets})}' "$bundle" > "$destination/verified-upload.json"

    local fresh="$scratch/recheck" start
    mkdir -- "$fresh"
    cp -- "$scratch/upload" "$fresh/arming.json"
    cp -- "$destination/$kind.json" "$fresh/"
    bash "$scripts/release-inventory.sh" scan "$fresh"
    start=$(bash "$scripts/release-inventory.sh" boundary "$fresh") || fail invalid_discovery_boundary
    bash "$scripts/release-evidence.sh" collect "$fresh" "$start"
    jq -e --arg run "$context_run" --arg attempt "$attempt" --arg job "$job" '
        .event.after as $sha | .pushes[] | select(.after==$sha and (.run.id|tostring)==$run) |
        .run.attempts[-1] | select((.run_attempt|tostring)==$attempt) |
        [.jobs[]|select(.name=="release" and (.id|tostring)==$job and .status=="in_progress")] |
        length==1 and all(.[0].steps[]; if (.name|test("^(registry-|git-final$)")) then
            (.status=="queued" or .status=="pending" or .conclusion=="skipped")
            elif .name=="armed" then .status!="completed" or .conclusion=="skipped"
            else true end)
    ' "$fresh/evidence.json" >/dev/null || fail writer_already_started_mutations
    prearm_projection "$destination" "$job" > "$scratch/old-evidence"
    prearm_projection "$fresh" "$job" > "$scratch/new-evidence"
    if ! cmp -s "$scratch/old-evidence" "$scratch/new-evidence" ||
       ! cmp -s "$fresh/inventory.json" "$destination/inventory.json"; then
        preflight_receipt stale
        fail stale_prearm_evidence_or_inventory
    fi
    if ! bash "$scripts/release-artifacts.sh" select-arming "$fresh"; then
        if [[ -s $fresh/facts.json ]]; then cp -- "$fresh/facts.json" "$destination/facts.json"; fi
        fail prearm_binding_verification_failed
    fi
    if [[ $operation == prepare ]]; then
        jq -e --slurpfile frozen "$bundle" '
            (.producers|map_values({id,digest,job_id,attempt}))==$frozen[0].data.producers
        ' "$fresh/selection.json" >/dev/null || fail stale_prearm_producers
    fi
    local projection='{bundles,resumes,outcomes,historical:(.historical // [])} |
        map_values(map(if type=="object" then del(.archive,.proof) else . end))'
    jq -cS "$projection" "$destination/selection.json" > "$scratch/old-artifacts"
    jq -cS "$projection" "$fresh/selection.json" > "$scratch/new-artifacts"
    cmp -s "$scratch/old-artifacts" "$scratch/new-artifacts" || fail stale_prearm_artifacts
    if ! bash "$scripts/release-publish.sh" reconcile "$fresh"; then
        if [[ -s $fresh/facts.json ]]; then cp -- "$fresh/facts.json" "$destination/facts.json"; fi
        fail prearm_reconciliation_failed
    fi
    if ! bash "$scripts/release-evidence.sh" authority "$fresh"; then
        preflight_receipt authority
        fail authority_denied
    fi
    if [[ $operation == resume ]]; then verify_migration_graphs; fi
    verify_graphs

    # Read every target directly, including absent refs omitted by discovery.
    # Persist only this attempt's observations; retries reconstruct progress.
    : > "$scratch/initial"
    jq -c '.data.targets.registry[]' "$bundle" > "$scratch/targets"
    while IFS= read -r r; do
        ordinal=$((ordinal+1))
        local ref actual scan
        ref=$(jq -r .ref <<< "$r")
        actual=$(registry_digest "$ref") || fail "cannot read $ref before arming"
        scan=$(jq -r --arg ref "$ref" 'first(.registry[]|select(.ref==$ref)|.digest) // "null"' \
            "$fresh/inventory.json")
        [[ $actual == "$scan" ]] || fail "stale destination $ref"
        jq -cne --arg observed "$actual" --argjson ordinal "$ordinal" --argjson target "$r" '
            $target + {$ordinal,observed:(if $observed=="null" then null else $observed end)} |
            select(.observed==.desired or .observed==.prior)
        ' >> "$scratch/initial" || fail "destination drift for $ref"
    done < "$scratch/targets"
    r=$(jq -er .data.targets.git.ref "$bundle")
    observed=$(git_state "$r") || fail cannot_verify_git_destination
    [[ -z $observed ]] || fail git_destination_already_exists
    original=$(jq -c '{id,digest}' "$bundle")
    jq -cnS --argjson attempt "$attempt" --argjson job_id "$job" --argjson proposal "$original" \
        --argjson run_id "$context_run" --arg admission_sha256 "$admitted" --slurpfile initial "$scratch/initial" '
        {schema:1,$run_id,$attempt,$job_id,$proposal,$admission_sha256,$initial,verified:[],
          phase:"armed",reason:"cancelled_before_send",request:null}
    ' > "$scratch/progress"
    mv -T -- "$bundle" "$destination/armed.json"
    mv -T -- "$scratch/progress" "$destination/progress.json"
}

load_armed() {
    execution_context
    bundle=$destination/armed.json
    progress=$destination/progress.json
    jq -e --arg run "$context_run" --arg attempt "$GITHUB_RUN_ATTEMPT" --slurpfile b "$bundle" \
        --slurpfile a "$destination/admitted.json" '
        (.run_id|tostring)==$run and (.attempt|tostring)==$attempt and
        .proposal==($b[0]|{id,digest}) and .admission_sha256==$a[0].admission_sha256 and
        $b[0].data.identity_sha256==$a[0].identity_sha256 and ($a[0].operation|IN("prepare","resume"))
    ' "$progress" >/dev/null || fail no_matching_armed_bundle
    verify_bundle "$bundle" >/dev/null || fail invalid_armed_bundle
}

mutation_phase() {
    if [[ $1 == 15 ]]; then printf 'git-final'; else printf 'registry-%02d' "$1"; fi
}

record_progress() {
    jq "$@" "$progress" > "$scratch/progress" && mv -T -- "$scratch/progress" "$progress"
}

begin_mutation() {
    local ordinal=$1
    jq -e --argjson ordinal "$ordinal" '
        ([.verified[].ordinal]==[range(1;$ordinal)]) and (.phase=="armed" or .reason=="verified")
    ' "$progress" >/dev/null || fail "out-of-order mutation $ordinal"
    record_progress --arg phase "$(mutation_phase "$ordinal")" '.phase=$phase |
        .request=null | .reason="failed_before_send"'
}

record_verified() {
    local ordinal=$1 ref=$2 observed=$3
    record_progress --argjson ordinal "$ordinal" --arg ref "$ref" --arg observed "$observed" '
        .verified += [{$ordinal,$ref,$observed}]
    '
}

record_observation() {
    local ordinal=$1 observed=$2 peeled=${3:-}
    record_progress --arg ordinal "$ordinal" --arg observed "$observed" --arg peeled "$peeled" '
        .observations[$ordinal] = {$observed,peeled:(if $peeled=="" then null else $peeled end)}
    '
}

verify_prefix() {
    local limit=$1 ordinal ref expected actual
    jq -r --argjson limit "$limit" '.verified[] | select(.ordinal<=$limit) | [.ordinal,.ref,.observed]|@tsv' \
        "$progress" > "$scratch/verified"
    while IFS=$'\t' read -r ordinal ref expected; do
        actual=$(registry_digest "$ref") || {
            record_observation "$ordinal" unreadable
            fail "cannot verify $ref"
        }
        record_observation "$ordinal" "$actual"
        [[ $actual == "$expected" ]] || fail "verified destination drift: $ref"
    done < "$scratch/verified"
}

mark_send() {
    local ordinal=$1 ref=$2 desired=$3
    record_progress --argjson ordinal "$ordinal" --arg ref "$ref" --arg desired "$desired" '
        .reason="possible_write" |
        .request={$ordinal,$ref,$desired,sends:1,redirects:0,retries:0,transport_exit:1,http_status:null,
            registry_code:null,response_sha256:null,rejection_body_base64:null}
    '
    if declare -F recovery_before_send >/dev/null; then recovery_before_send "$ordinal"; fi
}

put_index() {
    local ordinal=$1 ref=$2 desired=$3 edition=$4 repo=${2%:*} status transport=0
    registry_token "$repo" pull,push || {
        record_progress '.reason="authority"'
        fail "cannot authenticate upload for $ref"
    }
    mark_send "$ordinal" "$ref" "$desired"
    status=$(curl -q --config - --proto =https --silent --show-error --max-time 60 \
        --output "$scratch/response" --write-out '%{http_code}' --request PUT \
        --data-binary "@$scratch/$edition" \
        "https://ghcr.io/v2/${repo#ghcr.io/}/manifests/${ref##*:}" 2>/dev/null <<EOF
header = "Authorization: Bearer ${tokens[$repo/pull,push]}"
header = "Content-Type: application/vnd.oci.image.index.v1+json"
EOF
    ) || transport=$?
    if [[ ! $status =~ ^[1-5][0-9][0-9]$ ]]; then status=null; fi
    record_progress --argjson code "$status" --argjson exit_code "$transport" '
        .request.http_status=$code | .request.transport_exit=$exit_code
    '
    local actual
    actual=$(registry_digest "$ref") || {
        record_observation "$ordinal" unreadable
        fail "uncertain registry readback for $ref"
    }
    record_observation "$ordinal" "$actual"
    if [[ $actual == "$desired" ]]; then
        record_verified "$ordinal" "$ref" "$actual"
        if declare -F recovery_readback >/dev/null; then recovery_readback "$ordinal"; fi
    fi
    if [[ $transport == 0 && $status == 201 && $actual == "$desired" ]]; then
        record_progress '.reason="verified"'
        return
    fi
    if [[ $ordinal == 1 && $transport == 0 && $status == 400 && $actual == null ]] &&
        safe_rejection "$scratch/response"; then
        record_progress --arg body "$(base64 -w0 "$scratch/response")" \
            --arg hash "$(hash_file "$scratch/response")" '
            .reason="definitive_rejection" | .request += {registry_code:"MANIFEST_INVALID",
                rejection_body_base64:$body,response_sha256:$hash}
        '
    elif [[ $status == 401 || $status == 403 ]]; then
        record_progress '.reason="authority"'
    fi
    fail "registry write not verified for $ref (transport $transport, HTTP $status, observed $actual)"
}

write_index() {
    local ordinal=$1
    [[ $ordinal =~ ^([1-9]|1[0-4])$ ]] || fail invalid_registry_ordinal
    load_armed
    write_verified_index "$ordinal"
}

write_verified_index() {
    local ordinal=$1 edition ref prior desired initial actual status
    begin_mutation "$ordinal"
    if [[ $ordinal == 4 ]]; then verify_prefix 3; fi
    read -r edition ref prior desired < <(jq -r --argjson n "$ordinal" '
        .data.targets.registry[$n-1] | [.edition,.ref,(.prior // "null"),.desired]|@tsv
    ' "$bundle")
    initial=$(jq -r --argjson n "$ordinal" '.initial[$n-1].observed // "null"' "$progress")
    actual=$(registry_digest "$ref") || {
        status=$?
        record_observation "$ordinal" unreadable
        if [[ $status == 3 ]]; then
            record_progress '.reason="authority"'
        else
            record_progress '.reason="invalid_evidence"'
        fi
        fail "cannot read destination $ref"
    }
    record_observation "$ordinal" "$actual"
    if [[ $actual != "$initial" ]]; then
        record_progress '.reason="stale"'
        fail "destination drift after arming: $ref"
    fi
    if [[ $actual == "$desired" ]]; then
        record_verified "$ordinal" "$ref" "$actual"
        record_progress '.reason="verified"'
    elif [[ $actual == "$prior" ]]; then
        put_index "$ordinal" "$ref" "$desired" "$edition"
    else
        record_progress '.reason="collision"'
        fail "conflicting destination $ref"
    fi
}

read_git_progress() {
    local ref=$1 direct peeled
    observed=$(git_state "$ref") || {
        record_observation 15 unreadable
        return 1
    }
    direct=$(awk -v ref="$ref" '$2==ref {print $1}' <<< "$observed")
    peeled=$(awk -v ref="$ref^{}" '$2==ref {print $1}' <<< "$observed")
    [[ -z $direct || $direct =~ ^[a-f0-9]{40}$ ]] || return 1
    [[ -z $peeled || $peeled =~ ^[a-f0-9]{40}$ ]] || return 1
    record_observation 15 "${direct:-null}" "$peeled"
}

finalize_git() {
    load_armed
    begin_mutation 15
    verify_prefix 14
    verify_graphs
    bash "$scripts/release-evidence.sh" authority "$destination"
    push_git "${GH_TOKEN-}"
}

push_git() {
    local credential=$1 ref oid observed status=0
    read -r ref oid < <(jq -r '.data.targets.git|[.ref,.desired]|@tsv' "$bundle")
    read_git_progress "$ref" || fail cannot_verify_git_destination
    [[ -z $observed ]] || fail git_destination_changed_after_arming
    [[ $(git mktag < "$scratch/tag") == "$oid" ]] || fail git_object_verification_failed
    [[ -n $credential ]] || fail git_credential_unavailable
    cat > "$scratch/askpass" <<'ASKPASS'
#!/usr/bin/env bash
case $1 in
    "Username for 'https://github.com': "*) printf '%s\n' x-access-token ;;
    "Password for 'https://x-access-token@github.com': "*) printf '%s\n' "$GIT_TAG_TOKEN" ;;
    *) exit 1 ;;
esac
ASKPASS
    chmod 700 "$scratch/askpass"
    mark_send 15 "$ref" "$oid"
    GIT_TRACE=0 GIT_TRACE_PACKET=0 GIT_TRACE_CURL=0 GIT_TRACE2=0 GIT_TRACE2_EVENT=0 GIT_TRACE2_PERF=0 \
        GIT_TERMINAL_PROMPT=0 GIT_ASKPASS="$scratch/askpass" GIT_TAG_TOKEN="$credential" \
        git -c credential.helper= -c http.followRedirects=false push "$remote_git" "$oid:$ref" \
        >/dev/null 2>&1 || status=$?
    record_progress --argjson status "$status" '.request.transport_exit=$status'
    read_git_progress "$ref" || fail uncertain_git_readback
    [[ $observed == "$oid"$'\t'"$ref"$'\n'"$context"$'\t'"$ref^{}" ]] || fail git_completion_not_verified
    if ! git cat-file tag "$oid" > "$scratch/readback-tag" || ! cmp -s "$scratch/tag" "$scratch/readback-tag"; then
        fail git_annotation_mismatch
    fi
    record_verified 15 "$ref" "$oid"
    if declare -F recovery_readback >/dev/null; then recovery_readback 15; fi
    [[ $status == 0 ]] || fail git_acknowledgement_lost
    record_progress '.reason="verified"'
}

outcome() {
    rm -f -- "$destination/outcome.json"
    if [[ ! -s $destination/progress.json ]]; then
        execution_context
        jq -e --arg run "$context_run" --arg attempt "$GITHUB_RUN_ATTEMPT" \
            --slurpfile admitted "$destination/admitted.json" '
            (.run_id|tostring)==$run and (.attempt|tostring)==$attempt and
            .admission_sha256==$admitted[0].admission_sha256 and ($admitted[0].operation|IN("prepare","resume"))
        ' "$destination/preflight-outcome.json" >/dev/null || fail no_matching_preflight_outcome
        cp -- "$destination/preflight-outcome.json" "$destination/outcome.json"
        return
    fi
    load_armed
    jq -cS --slurpfile b "$bundle" --slurpfile a "$destination/admission.json" '
        {schema,run_id,attempt,job_id,admission_sha256,proposal,phase,reason,request,verified} +
        ($a[0]|{readiness_job_id,readiness_attempt}) +
        ($b[0].data|{workflow_path} + (.event|{repository,ref,before,after}))
    ' "$progress" > "$scratch/outcome"
    mv -T -- "$scratch/outcome" "$destination/outcome.json"
}

report() {
    local file="$destination/armed.json"
    if [[ ! -s $file ]]; then file=$destination/owner.json; fi
    if [[ ! -s $file ]]; then file=$destination/verified-upload.json; fi
    if [[ -s $file ]]; then
        jq -r '"## Release \(.data.version)\n\nOriginal run: \(.data.run_id)\n\nProposal: \(.id) \(.digest)\n"' \
            "$file"
    fi
    if [[ -s $destination/decision.json ]]; then
        jq -r '"Decision: \(.action) (\(.reason))\n"' "$destination/decision.json"
    fi
    if [[ -s $destination/facts.json ]]; then
        jq -r 'to_entries[] | select(.value.writes=="unknown") |
            "Blocking push: \(.key); run: \(.value.run_id // "see collected evidence"); \(.value.reason)",
            ((.value.targets // [.value.target])[] | select(.!=null) |
                "- `\(.ref)` — expected `\(.expected // "absent")`, observed `\(if .observation=="unreadable"
                     then "unreadable" else .observed // "absent" end)`")' "$destination/facts.json"
    fi
    if [[ -s $destination/descriptor-failure.json ]]; then
        jq -r '"Phase: \(.phase); graph check failed for `\(.ref)`" +
            (if .digest=="" then "" else " at `\(.digest)`" end)' "$destination/descriptor-failure.json"
    fi
    local descriptor=/dev/null
    if [[ -s $destination/descriptor-failure.json ]]; then descriptor=$destination/descriptor-failure.json; fi
    if [[ -s $destination/progress.json ]]; then
        jq -r --slurpfile bundle "$file" --slurpfile descriptor "$descriptor" '
            . as $p |
            "Phase: \(.phase); result: \(.reason)\n",
            ($bundle[0].data.targets | .registry + [.git] | to_entries[] |
                (.key+1) as $n | .value as $t |
                (first($p.verified[]|select(.ordinal==$n)) // null) as $v |
                $p.observations[$n|tostring] as $latest |
                ($latest.observed // $v.observed // $p.initial[$n-1].observed // "null") as $observed |
                (if (($descriptor[0].affected // [])|index($t.ref))!=null or $observed=="unreadable" or
                     ($v!=null and $observed!=$t.desired) or
                     ($v==null and $latest!=null and ($observed!="null" or $t.prior!=null)) or
                     ($p.request.ordinal==$n and ($p.reason|IN("possible_write","authority")) and $v==null)
                 then "Uncertain"
                 elif $v!=null then
                    if $p.initial[$n-1].observed==$t.desired then "Unchanged" else "Verified" end
                  else "Pending" end) as $state |
                "- \($state) `\($t.ref)` — expected `\($t.desired)`, observed `\(if $observed=="null" then "absent" else $observed end)`" +
                (if $n==15 then "; peeled `\($latest.peeled // "unverified")`" else "" end)),
            (if .phase!="git-final" or .reason!="verified" then
                "\nInspect the remote state and rerun the original release." else empty end)
        ' "$destination/progress.json"
    elif [[ -s $destination/preflight-outcome.json ]]; then
        jq -r '"Preflight: \(.reason)\n\nNo mutation started in this attempt."' "$destination/preflight-outcome.json"
        if [[ -s $file && -s $destination/inventory.json ]]; then report_inventory "$file" preflight; fi
        printf '\nResolve the blocking evidence before retrying the original release.\n'
    elif [[ -s $destination/inventory.json && -s $destination/decision.json ]]; then
        case $(jq -r .action "$destination/decision.json") in
            replay|included) report_inventory "$file" complete ;;
            resume) report_inventory "$file" partial ;;
        esac
    fi
}

report_inventory() {
    local file=$1 state=$2
    if [[ ! -s $file ]]; then file=/dev/null; fi
    jq -r --arg state "$state" --slurpfile bundle "$file" --slurpfile decision "$destination/decision.json" \
        --slurpfile descriptor "$descriptor" '
        . as $inventory | $decision[0].version as $tag |
        (first(.completed[][]|select(.tag==$tag)) // null) as $completion |
        def actual($ref):
            first(($inventory.registry[], $inventory.git.tags[])|select(.ref==$ref)) // null;
        (if $bundle!=[] then ($bundle[0].data.targets|.registry+[.git])
         else ((.completed_targets[$tag] // {}) | to_entries | map({ref:.key,desired:.value})) end) as $targets |
        (if $bundle==[] and $completion!=null then "## Release \($tag)\n\nOriginal run: \($completion.run.id)\n"
         else empty end),
        ($targets[] | . as $target | actual(.ref) as $row | ($row.digest // $row.oid) as $observed |
            (if (($descriptor[0].affected // [])|index($target.ref))!=null then "Uncertain"
             elif $observed==$target.desired then "Verified"
             elif $state=="complete" then "Advanced by later release"
             elif $observed==$target.prior then "Pending" else "Uncertain" end) as $label |
            "- \($label) `\(.ref)` — expected `\(.desired)`, observed `\($observed // "absent")`" +
            (if $row.sha!=null then "; peeled `\($row.sha)`" else "" end)),
        (if $state=="partial" then "\nRerun the original release using the verified proposal." else empty end)
    ' "$destination/inventory.json"
}

if [[ ${BASH_SOURCE[0]} != "$0" ]]; then return; fi
[[ -d ${2-} ]] || fail 'expected private publication directory'
destination=$(cd -- "$2" && pwd -P)
scratch=$(mktemp -d -- "$destination/.publish.XXXXXX")
tmp=$scratch
trap 'rm -rf -- "$scratch"' EXIT
case $1/$# in
    reconcile/2|outcome/2|recovery_targets/2) "$1" ;;
    recovery_targets/3) recovery_targets "$3" ;;
    arm/2|write/3|git/2)
        exec 9>"$destination/.publication.lock"
        flock -n 9 || fail another_publication_step_is_running
        case $1 in
            arm) arm ;;
            write) write_index "$3" ;;
            git) finalize_git ;;
        esac ;;
    report/2) report | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}" ;;
    *) fail 'usage: reconcile D | arm D | write D N | git D | outcome D | report D' ;;
esac
