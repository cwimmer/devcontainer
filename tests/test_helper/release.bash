# The loaded history fixture populates shell variables used here.
# shellcheck disable=SC2154

release_setup() {
    local tool executable
    cd "$REPO_ROOT" || return
    export RELEASE_TEST_ROOT="$BATS_TEST_TMPDIR" RELEASE_TEST_PATH="$PATH"
    for tool in git go svu; do
        executable=$(type -P "$tool") || return
        if [[ $executable == */shims/"$tool" ]]; then
            executable=$(asdf which "$tool") || return
        fi
        [[ $executable == /* && -x $executable ]] || return 1
        export "REAL_${tool^^}=$executable"
    done
}

release_git_adapter() {
    cat > "$1/git" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
target=https://github.com/cwimmer/devcontainer.git
case "$1" in
    ls-remote)
        case "$#" in
            4) [[ $2 == --refs && ( $3 == --tags || $4 == refs/heads/main ) ]] || exit 98 ;;
            *) exit 98 ;;
        esac
        if [[ $3 == --tags ]]; then index=4; else index=3; fi
        ;;
    fetch)
        [[ $# == 6 && $2 == --no-tags && $3 == --no-recurse-submodules &&
            $4 == --refmap= && $6 == refs/heads/main ]] || exit 98
        index=5
        ;;
    push)
        [[ $# == 3 && $3 =~ ^refs/tags/[a-zA-Z0-9._-]+$ ]] || exit 98
        index=2
        ;;
    -C)
        [[ $# == 4 && $2 == / && $3 == interpret-trailers && $4 == --parse ]] || exit 98
        exec "${0%/*}/real-git" "$@"
        ;;
    -c)
        case "$*" in
            '-c log.showSignature=false rev-parse --show-toplevel'|\
            '-c log.showSignature=false -c versionsort.suffix=- tag --sort=-version:refname')
                exec "$REAL_GIT" "$@" ;;
        esac
        exit 98
        ;;
    cat-file|rev-list|merge-base|rev-parse|for-each-ref|show-ref|tag|init|config|commit|checkout|\
    switch|add|status|reset|remote|update-ref|hash-object|mktag|merge|log|diff|worktree)
        exec "$REAL_GIT" "$@" ;;
    *) exit 98 ;;
esac

remote=${!index}
if [[ $remote == origin ]]; then
    remote=$("$REAL_GIT" remote get-url origin)
fi
[[ $remote == "$target" && -z ${GIT_ALLOW_PROTOCOL-unset} &&
    $REMOTE == "$(realpath -e -- "$REMOTE")" &&
    $REMOTE == "$BATS_TEST_TMPDIR/remote.git" ]] || exit 98
args=("$@")
args[index-1]=$REMOTE
printf '%s\n' "$1" >> "$GIT_TRANSPORT_LOG"
exec env GIT_ALLOW_PROTOCOL=file "$REAL_GIT" "${args[@]}"
SH
    ln -s "$REAL_GIT" "$1/real-git" && chmod +x "$1/git"
}

scenario() {
    local tool
    export CASE_NAME=$1 PATH="${REAL_GIT%/*}:${REAL_GO%/*}:${REAL_SVU%/*}:$RELEASE_TEST_PATH"
    BATS_TEST_TMPDIR=$(mktemp -d "$RELEASE_TEST_ROOT/case.XXXXXX") || return
    export BATS_TEST_TMPDIR
    unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN GH_HOST
    unset GH_DEBUG GH_REPO GIT_TRACE GIT_TRACE_PACKET GIT_TRACE_CURL GIT_CURL_VERBOSE
    unset DOCKER_CONFIG REGISTRY_AUTH_FILE ORAS_CONFIG SSH_AUTH_SOCK BASH_ENV ENV
    unset GITHUB_ENV GITHUB_OUTPUT GITHUB_PATH GITHUB_STEP_SUMMARY GITHUB_WORKFLOW_REF
    unset SCENARIO DISCOVERY VALIDATION_OUTCOME NEXT_SHA OVERRIDE_COMMAND OVERRIDE_UNTIL_WRITE
    unset LOOKUP_STDOUT LOOKUP_STATUS LOOKUP_REPLY HEAD_SHA PARENT V1 V2 layout OUT
    unset RELEASE_ACTIVATION START_SHA GITHUB_RUN_ID GITHUB_RUN_NUMBER GITHUB_RUN_ATTEMPT
    unset A B PRIOR_SHA
    new_history
    export CI_SCRIPTS="$PWD/scripts/ci" D="$BATS_TEST_TMPDIR/evidence"
    export REMOTE="$BATS_TEST_TMPDIR/remote.git" FIXTURE_API="$BATS_TEST_TMPDIR/api"
    export GH_CONFIG_DIR="$HOME/gh" XDG_CONFIG_HOME="$HOME/.config"
    export GH_TOKEN=fixture-token GIT_TRANSPORT_LOG="$BATS_TEST_TMPDIR/git-transports"
    export CLI_LOG="$BATS_TEST_TMPDIR/cli" GH_LOG="$BATS_TEST_TMPDIR/gh"

    mkdir -p "$D" "$FIXTURE_API" "$HOME/bin" || return
    cp "$REPO_ROOT"/scripts/ci/*.jq "$CI_SCRIPTS/" || return
    # The calculator's env -i retains only PATH. Keep the resolved executables
    # ahead of any host asdf shims, independently of the private HOME.
    ln -s "$REAL_SVU" "$HOME/bin/svu" || return
    ln -s "$REAL_GO" "$HOME/bin/go" || return
    : > "$GIT_TRANSPORT_LOG" || return
    : > "$CLI_LOG" || return
    : > "$GH_LOG" || return
    cp "$REPO_ROOT/tests/test_helper/release-gh.bash" "$HOME/bin/gh" || return
    chmod +x "$HOME/bin/gh" || return
    release_git_adapter "$HOME/bin" || return

    if [[ $CASE_NAME == gap ]]; then push_batch patch || return; fi
    case $CASE_NAME in
        invalid_ancestor|admitted_cancel_before_arm|first_covering_release)
            push_batch patch || return
            PRIOR_SHA=$after
            git tag -a v1.0.0 -m 'Fixture activation' || return ;;
    esac
    case $CASE_NAME in
        invalid_ancestor) push_batch minor missing || return ;;
        admitted_cancel_before_arm|first_covering_release) push_batch minor || return ;;
        *) push_batch patch || return ;;
    esac
    activation_before=$before activation_after=$after
    if [[ $CASE_NAME == calculator ]]; then
        seed_release v1.2.0 || return
    fi
    if [[ -n ${PRIOR_SHA-} ]]; then push_batch patch || return
    else push_batch patch minor || return; fi
    export GITHUB_EVENT_PATH="$BATS_TEST_TMPDIR/event" GITHUB_SHA="$after"
    export GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main GITHUB_REPOSITORY=cwimmer/devcontainer
    export GITHUB_RUN_ID=9007199254740993 GITHUB_RUN_NUMBER=8 GITHUB_RUN_ATTEMPT=2
    local approved_before=$activation_before approved_after=$activation_after
    if [[ -n ${PRIOR_SHA-} ]]; then approved_before=$boundary approved_after=$PRIOR_SHA; fi
    RELEASE_ACTIVATION=$(jq -cn --arg before "$approved_before" --arg after "$approved_after" \
        '{$before,$after}') || return
    export RELEASE_ACTIVATION
    jq '{repository:{full_name:.repository},ref,before,after,created,deleted,forced}' \
        "$request" > "$GITHUB_EVENT_PATH" || return
    tip=$after
    if [[ $CASE_NAME == later ]]; then
        push_batch major || return
        tip=$after
        git checkout -q --detach "$GITHUB_SHA" || return
        before=$activation_after after=$GITHUB_SHA
    fi
    case $CASE_NAME in
        recovered_A_blocked_B|cancelled_blocked_B|partial_successor|first_covering_release)
            B=$after
            push_batch patch || return
            tip=$after
            if [[ $CASE_NAME == partial_successor || $CASE_NAME == first_covering_release ]]; then
                git checkout -q --detach "$activation_after" || return
                export GITHUB_SHA=$activation_after GITHUB_RUN_ID=72 GITHUB_RUN_NUMBER=7
                jq --arg before "$activation_before" --arg after "$activation_after" \
                    '. + {$before,$after}' "$GITHUB_EVENT_PATH" > "$D/event-original" || return
            else
                export GITHUB_SHA=$after GITHUB_RUN_ID=92 GITHUB_RUN_NUMBER=9
                jq --arg before "$B" --arg after "$after" \
                    '. + {$before,$after}' "$GITHUB_EVENT_PATH" > "$D/event-original" || return
            fi
            mv "$D/event-original" "$GITHUB_EVENT_PATH" || return
            ;;
    esac
    git init --bare -q --template= -b main "$REMOTE" || return
    git remote add origin https://github.com/cwimmer/devcontainer.git || return
    local -a refs=("$tip:refs/heads/main")
    if [[ -n ${PRIOR_SHA-} ]]; then refs+=(refs/tags/v1.0.0); fi
    if [[ $CASE_NAME == later ]]; then
        git tag -a v1.0.0 "$activation_after" -m 'Fixture release' || return
        refs+=(refs/tags/v1.0.0)
    fi
    GIT_ALLOW_PROTOCOL='file' "$REAL_GIT" push -q "$REMOTE" "${refs[@]}" || return
    if [[ $CASE_NAME == tag_drift ]]; then git tag v1.0.0 "$activation_after" || return; fi
    if [[ $CASE_NAME == shallow ]]; then
        git rev-parse --git-path shallow > "$D/shallow-path" || return
        printf '%s\n' "$after" > "$(cat "$D/shallow-path")" || return
    fi
    registry_fixture || return
    export PATH="$HOME/bin:$PATH"
    for tool in curl wget ssh; do
        ln -s "$REPO_ROOT/tests/test_helper/deny-external.sh" "$HOME/bin/$tool" || return
    done
    release_api_fixture || return
    case $CASE_NAME in
        recovered_A_blocked_B|cancelled_blocked_B|partial_successor|first_covering_release|\
        queued_retry_of_failed_A|zero_authority_block|admitted_cancel_before_arm|\
        queued_predecessor|interrupted_readiness|invalid_ancestor|contradictory_zero|missing_fact|\
        retained_ready_failed_writer|denied_retry_of_failed_writer|missing_validation|\
        failed_retry_after_block|conflicting_write_history)
            classification_fixture ;;
    esac
}

fixture_job() {
    local id=$1 attempt=$2 job_id=$3 name=$4 conclusion=$5 mode=${6-}
    local path="$FIXTURE_API/jobs-$id-$attempt"
    jq --argjson job_id "$job_id" --arg name "$name" --arg conclusion "$conclusion" --arg mode "$mode" '
        .jobs[0] as $template |
        .jobs += [$template | . + {id:$job_id,$name,$conclusion,steps:(
            if $name=="release" then
                [{name:"Admit publication",number:1,status:"completed",
                    conclusion:(if $mode=="denied" then "failure" else "success" end)},
                 {name:"armed",number:2,status:"completed",conclusion:"skipped"}] +
                [range(1;16) | {name:(if .==15 then "git-final"
                    elif .<10 then "registry-0\(.)" else "registry-\(.)" end),
                    number:(.+2),status:"completed",conclusion:"skipped"}]
            else [] end)}] | .total_count=(.jobs|length)
    ' "$path" > "$D/jobs" && mv "$D/jobs" "$path"
}

fixture_clock() {
    local path="$FIXTURE_API/jobs-$1-$2" start=$3 finish=$4
    jq --arg started_at "$start" --arg completed_at "$finish" '
        def times:
            . + {$started_at,completed_at:(if .status=="completed" then $completed_at else null end)};
        .jobs |= map(times | .steps |= map(times))
    ' "$path" > "$D/jobs" && mv "$D/jobs" "$path"
}

fixture_git_final() {
    local id=${1:-$GITHUB_RUN_ID}
    local path="$FIXTURE_API/jobs-$id-1"
    fixture_job "$id" 1 813 release success || return
    jq '(.jobs[]|select(.name=="release")|.steps[]|select(.name=="git-final")|
           .conclusion)="success"' "$path" > "$D/jobs" &&
        mv "$D/jobs" "$path" &&
        fixture_clock "$id" 1 '2026-12-30T16:30:00Z' '2026-12-30T16:31:00Z'
}

fixture_fact() {
    local sha=$1 writes=$2 publication=$3 reason=$4 proof=${5:-[]} tag=${6-}
    jq --arg sha "$sha" --arg writes "$writes" --arg publication "$publication" \
        --arg reason "$reason" --argjson proof "$proof" --arg tag "$tag" '
        .[$sha] = ({$writes,$publication,$reason,$proof} +
            if $tag=="" then {} else {covering_release:{$tag,$sha}} end)
    ' "$D/facts.json" > "$D/facts-next" && mv "$D/facts-next" "$D/facts.json"
}

classification_fixture() {
    A=$activation_after
    B=${B:-$GITHUB_SHA}
    local unreachable='[{"attempt":1,"job_id":701,"steps":[],"basis":"unreachable"}]'
    local skipped='[{"attempt":1,"job_id":703,"steps":[3,4,5,6,7,8,9,10,11,12,13,14,15,16,17],"basis":"all_skipped"}]'

    fixture_activity 9007199254741003 "$A" "$B" '2026-12-30T15:52:29Z' |
        jq -cs '.' > "$FIXTURE_API/activity-first" || return
    case $CASE_NAME in
        recovered_A_blocked_B|cancelled_blocked_B|partial_successor|first_covering_release)
            fixture_activity 9007199254741004 "$B" "$tip" '2026-12-30T15:52:30Z' |
                jq -cs --slurpfile earlier "$FIXTURE_API/activity-first" '. + $earlier[0]' \
                    > "$D/activity" || return
            mv "$D/activity" "$FIXTURE_API/activity-first" || return
            fixture_run "$B" 81 8 1 completed || return
            fixture_run "$tip" 92 9 2 in_progress || return
            ;;
        *) fixture_run "$B" "$GITHUB_RUN_ID" "$GITHUB_RUN_NUMBER" 2 in_progress || return ;;
    esac
    fixture_run "$A" 72 7 1 completed || return
    case $CASE_NAME in
        queued_retry_of_failed_A) fixture_run "$A" 72 7 2 queued || return ;;
        queued_predecessor) fixture_run "$A" 72 7 1 queued || return ;;
        retained_ready_failed_writer|denied_retry_of_failed_writer|failed_retry_after_block)
            fixture_run "$A" 72 7 2 completed || return ;;
        partial_successor|first_covering_release) fixture_run "$A" 72 7 2 in_progress || return ;;
    esac
    printf '{}\n' > "$D/facts.json"
    fixture_fact "$A" zero not_admitted validation "$unreachable" || return
    fixture_fact "$B" zero not_admitted preflight || return
    case $CASE_NAME in
        queued_predecessor|missing_validation) ;;
        zero_authority_block|admitted_cancel_before_arm|retained_ready_failed_writer|\
        denied_retry_of_failed_writer|interrupted_readiness|recovered_A_blocked_B|\
        cancelled_blocked_B|contradictory_zero|failed_retry_after_block|conflicting_write_history)
            fixture_job 72 1 701 build success || return ;;
        *) fixture_job 72 1 701 build failure || return ;;
    esac
    fixture_job "$GITHUB_RUN_ID" 2 992 build success || return

    case $CASE_NAME in
        recovered_A_blocked_B|cancelled_blocked_B)
            fixture_fact "$A" complete completed verified '[]' v1.0.0 || return
            fixture_job 72 1 702 publication_ready success || return
            fixture_job 81 1 811 build success || return
            local conclusion=failure
            [[ $CASE_NAME != cancelled_blocked_B ]] || conclusion=cancelled
            fixture_job 81 1 812 publication_ready "$conclusion" || return
            fixture_fact "$B" zero blocked blocked_predecessor \
                '[{"attempt":1,"job_id":812,"steps":[],"basis":"unreachable"}]' || return
            fixture_fact "$tip" zero not_admitted preflight || return
            ;;
        zero_authority_block|admitted_cancel_before_arm|retained_ready_failed_writer|\
        denied_retry_of_failed_writer|conflicting_write_history)
            fixture_job 72 1 702 publication_ready success || return
            case $CASE_NAME in
                zero_authority_block)
                    fixture_job 72 1 703 release failure denied || return
                    fixture_fact "$A" zero blocked authority "$skipped" ;;
                admitted_cancel_before_arm)
                    fixture_job 72 1 703 release cancelled || return
                    fixture_fact "$A" zero failed_zero cancelled_before_send "$skipped" ;;
                retained_ready_failed_writer)
                    fixture_job 72 1 703 release cancelled || return
                    fixture_job 72 2 704 release failure denied || return
                    local proof
                    proof=$(jq -c '. + [.[0] | . + {attempt:2,job_id:704}]' <<< "$skipped") || return
                    fixture_fact "$A" zero failed_zero cancelled_before_send "$proof" ;;
                denied_retry_of_failed_writer)
                    fixture_job 72 1 703 release failure denied || return
                    fixture_job 72 2 704 release failure denied || return
                    local proof
                    proof=$(jq -c '. + [.[0] | . + {attempt:2,job_id:704}]' <<< "$skipped") || return
                    fixture_fact "$A" zero blocked stale "$proof" ;;
                conflicting_write_history)
                    fixture_job 72 1 703 release cancelled || return
                    jq '(.jobs[]|select(.name=="release")|.steps[]|select(.name=="registry-01")|
                           .conclusion)="success"' "$FIXTURE_API/jobs-72-1" > "$D/jobs" || return
                    mv "$D/jobs" "$FIXTURE_API/jobs-72-1" || return
                    fixture_fact "$A" zero failed_zero cancelled_before_send "$skipped" ;;
            esac ;;
        interrupted_readiness)
            fixture_job 72 1 702 publication_ready cancelled || return
            fixture_fact "$A" zero blocked cancelled_before_send "$unreachable" ;;
        partial_successor)
            fixture_job 81 1 811 build success || return
            fixture_job 81 1 812 publication_ready success || return
            fixture_fact "$B" partial unresolved possible_write || return
            fixture_fact "$tip" zero not_admitted preflight || return
            ;;
        first_covering_release)
            fixture_fact "$A" zero not_admitted validation "$unreachable" || return
            fixture_fact "$B" complete completed verified '[]' v1.1.0 || return
            fixture_fact "$tip" complete completed verified '[]' v1.1.1 || return
            fixture_git_final 81 || return
            fixture_clock 72 1 '2026-12-30T16:00:00Z' '2026-12-30T16:01:00Z' || return
            fixture_clock 72 2 '2026-12-30T17:00:00Z' '2026-12-30T17:01:00Z' ;;
        failed_retry_after_block)
            fixture_job 72 1 702 publication_ready failure || return
            fixture_job 72 2 704 build failure || return
            fixture_fact "$A" zero blocked blocked_predecessor \
                '[{"attempt":1,"job_id":702,"steps":[],"basis":"unreachable"},
                  {"attempt":2,"job_id":704,"steps":[],"basis":"unreachable"}]' ;;
        contradictory_zero) fixture_fact "$A" zero failed_zero cancelled_before_send "$skipped" ;;
        missing_fact) printf '{}\n' > "$D/facts.json" ;;
    esac || return
    local -a bounds=()
    if [[ -n ${PRIOR_SHA-} ]]; then bounds=("$PRIOR_SHA"); fi
    cli release-evidence collect "${bounds[@]}" > "$D/collect-log"
}

preview_classified_push() {
    local classification=$1
    jq -n --arg sha "$PRIOR_SHA" --argjson classification "$classification" \
        --slurpfile evidence "$D/evidence.json" '
        $evidence[0] | .event + {mode:"active",activation,tags,
            prior_release:{tag:"v1.0.0",$sha}} + ($classification|{predecessors,disposition})
    ' > "$request" || return
    PATH="${REAL_GIT%/*}:$PATH" protected_preview
}

fixture_activity() {
    jq -cn --argjson id "$1" --arg before "$2" --arg after "$3" --arg timestamp "$4" \
        --arg activity_type "${5:-push}" \
        '{$id,$before,$after,$timestamp,$activity_type,ref:"refs/heads/main"}'
}

fixture_run() {
    local sha=$1 id=$2 number=$3 attempts=$4 latest=$5 attempt status
    local -a jobs
    jq -cn --arg head_sha "$sha" --argjson id "$id" --argjson run_number "$number" \
        --argjson run_attempt "$attempts" --arg status "$latest" '
        {$head_sha,$id,$run_number,$run_attempt,$status,
         conclusion:(if $status=="completed" then "failure" else null end),
         path:".github/workflows/image-build.yaml",event:"push",head_branch:"main",
         repository:{id:895132679,full_name:"cwimmer/devcontainer"},
         head_repository:{id:895132679,full_name:"cwimmer/devcontainer"}}' \
        > "$FIXTURE_API/run-$id" || return
    jq -c '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$id" > "$FIXTURE_API/list-$sha" || return
    for ((attempt=1; attempt<=attempts; attempt++)); do
        status=$latest
        if (( attempt < attempts )); then status=completed; fi
        jq -c --argjson run_attempt "$attempt" --arg status "$status" \
            '. + {$run_attempt,$status,conclusion:(if $status=="completed" then "failure" else null end)}' \
            "$FIXTURE_API/run-$id" > "$FIXTURE_API/attempt-$id-$attempt" || return
        jobs=()
        if [[ $status != queued ]]; then
            jobs=("$(jq -cn --arg head_sha "$sha" --argjson run_id "$id" --argjson run_attempt "$attempt" \
                --argjson id "90071992547499$number$attempt" '
                {$id,$run_id,$run_attempt,$head_sha,name:"trusted (arm64, ubuntu-24.04-arm)",
                 status:"completed", conclusion:"success",
                 steps:[{name:"Set up job",number:1,status:"completed",conclusion:"success"}]}')") || return
        fi
        printf '%s\n' "${jobs[@]}" | jq -cs '{total_count:length,jobs:.}' \
            > "$FIXTURE_API/jobs-$id-$attempt" || return
    done
}

release_api_fixture() {
    local type=push earlier_before=$activation_before earlier_after=$activation_after
    printf '%s\n' '{"id":895132679,"full_name":"cwimmer/devcontainer"}' > "$FIXTURE_API/repository"
    [[ $CASE_NAME != forced ]] || type=force_push
    if [[ $CASE_NAME == gap ]]; then
        earlier_before=$boundary earlier_after=$activation_before
    fi
    fixture_activity 9007199254741003 "$before" "$after" '2026-12-30T15:52:29Z' "$type" |
        jq -cs '.' > "$FIXTURE_API/activity-first" || return
    fixture_activity 9007199254741002 "$earlier_before" "$earlier_after" '2026-12-30T15:52:28Z' |
        jq -cs '.' > "$FIXTURE_API/activity-second" || return
    fixture_run "$after" "$GITHUB_RUN_ID" "$GITHUB_RUN_NUMBER" 2 in_progress || return
    fixture_run "$activation_after" 72 7 1 completed || return
    case $CASE_NAME in
        later)
            fixture_activity 9007199254741004 "$after" "$tip" '2026-12-30T15:52:30Z' |
                jq -cs --slurpfile first "$FIXTURE_API/activity-first" '. + $first[0]' \
                    > "$FIXTURE_API/activity-extra" || return
            mv "$FIXTURE_API/activity-extra" "$FIXTURE_API/activity-first" || return
            fixture_run "$tip" 92 9 1 queued || return
            ;;
        earlier_queued_retry) fixture_run "$activation_after" 72 7 2 queued ;;
        missing_run|verified_boundary)
            printf '%s\n' '{"total_count":0,"workflow_runs":[]}' > "$FIXTURE_API/list-$activation_after" ;;
        duplicate_run)
            jq '.total_count=2 | .workflow_runs += [.workflow_runs[0] | .id=300]' \
                "$FIXTURE_API/list-$after" > "$FIXTURE_API/modified" || return
            mv "$FIXTURE_API/modified" "$FIXTURE_API/list-$after" ;;
        missing_timestamp)
            jq 'del(.[0].timestamp)' "$FIXTURE_API/activity-first" > "$FIXTURE_API/modified" || return
            mv "$FIXTURE_API/modified" "$FIXTURE_API/activity-first" ;;
        contradictory_timestamp)
            jq '.[0].timestamp="2026-12-30T15:53:29Z"' "$FIXTURE_API/activity-second" > "$FIXTURE_API/modified" || return
            mv "$FIXTURE_API/modified" "$FIXTURE_API/activity-second" ;;
        incomplete_jobs)
            jq '.total_count=2' "$FIXTURE_API/jobs-$GITHUB_RUN_ID-2" > "$FIXTURE_API/modified" || return
            mv "$FIXTURE_API/modified" "$FIXTURE_API/jobs-$GITHUB_RUN_ID-2" ;;
        active_job_in_completed_attempt|active_step_in_completed_job)
            local target="$FIXTURE_API/jobs-$GITHUB_RUN_ID-1" filter
            case $CASE_NAME in
                active_job_in_completed_attempt) filter='.jobs[0]' ;;
                active_step_in_completed_job) filter='.jobs[0].steps[0]' ;;
            esac
            jq "$filter += {status:\"in_progress\",conclusion:null}" "$target" \
                > "$FIXTURE_API/modified" || return
            mv "$FIXTURE_API/modified" "$target" ;;
        duplicate_job)
            jq '.jobs[0].id=9007199254749981' "$FIXTURE_API/jobs-$GITHUB_RUN_ID-2" \
                > "$FIXTURE_API/modified" || return
            mv "$FIXTURE_API/modified" "$FIXTURE_API/jobs-$GITHUB_RUN_ID-2" ;;
        two_pages)
            jq '.total_count=2 | .jobs[0]+={id:9007199254749990,name:"build"}' "$FIXTURE_API/jobs-$GITHUB_RUN_ID-2" \
                > "$FIXTURE_API/jobs-$GITHUB_RUN_ID-2-next" || return
            jq '.total_count=2' "$FIXTURE_API/jobs-$GITHUB_RUN_ID-2" > "$FIXTURE_API/modified" || return
            mv "$FIXTURE_API/modified" "$FIXTURE_API/jobs-$GITHUB_RUN_ID-2" ;;
        mismatched_attempt)
            jq '.run_attempt=2' "$FIXTURE_API/attempt-$GITHUB_RUN_ID-1" > "$FIXTURE_API/modified" || return
            mv "$FIXTURE_API/modified" "$FIXTURE_API/attempt-$GITHUB_RUN_ID-1" ;;
        foreign_run)
            jq '.workflow_runs[0].head_repository.full_name="other/repo"' "$FIXTURE_API/list-$after" \
                > "$FIXTURE_API/modified" || return
            mv "$FIXTURE_API/modified" "$FIXTURE_API/list-$after" ;;
    esac
}

cli() {
    local name=$1 command=$2
    shift 2
    printf '%q ' bash "$CI_SCRIPTS/$name.sh" "$command" "$D" "$@" >> "$CLI_LOG"
    printf '\n' >> "$CLI_LOG"
    tail -n 1 "$CLI_LOG" >&3
    bash "$CI_SCRIPTS/$name.sh" "$command" "$D" "$@"
}
