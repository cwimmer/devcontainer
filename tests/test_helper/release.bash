# The loaded history fixture populates shell variables used here.
# shellcheck disable=SC2154

release_tools() {
    local tool executable
    cd "$REPO_ROOT" || return
    for tool in git go svu; do
        executable=$(type -P "$tool") || return
        if [[ $executable == */shims/"$tool" ]]; then
            executable=$(asdf which "$tool") || return
        fi
        [[ $executable == /* && -x $executable ]] || return 1
        export "REAL_${tool^^}=$executable"
    done
    runner_server_go "$REAL_GO" build -o "$BATS_FILE_TMPDIR/release-zip" \
        "$REPO_ROOT/tests/test_helper/release-zip.go"
}

release_git_adapter() {
    cat > "$1/git" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
target=https://github.com/cwimmer/devcontainer.git
case "$1" in
    ls-remote)
        case "$#/$2" in
            4/--refs) [[ $3 == --tags || $4 == refs/heads/main ]] || exit 98 ;;
            3/--tags) ;;
            *) exit 98 ;;
        esac
        if [[ $3 == --tags ]]; then index=4; else index=3; fi
        ;;
    fetch)
        [[ ( $# == 6 || ( $# == 7 && $7 == 'refs/tags/*:refs/tags/*' ) ) &&
            $2 == --no-tags && $3 == --no-recurse-submodules &&
            $4 == --refmap= && $6 == refs/heads/main ]] || exit 98
        index=5
        ;;
    push)
        [[ $# == 3 && $3 =~ ^refs/tags/[a-zA-Z0-9._-]+$ ]] || exit 98
        index=2
        ;;
    -C)
        [[ ( $# == 4 && $2 == / && $3 == interpret-trailers && $4 == --parse ) ||
            ( $# == 5 && $2 == "$BATS_TEST_TMPDIR/repo" && $3 == rev-parse && $4 == --verify && $5 == HEAD ) ]] || exit 98
        exec "${0%/*}/real-git" "$@"
        ;;
    -c)
        case "$*" in
            '-c log.showSignature=false rev-parse --show-toplevel'|\
            '-c log.showSignature=false -c versionsort.suffix=- tag --sort=-version:refname')
                exec "${0%/*}/real-git" "$@" ;;
            '-c credential.helper= -c http.followRedirects=false push '*)
                [[ $# == 7 && $7 =~ ^[a-f0-9]{40}:refs/tags/v[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 98
                index=6 ;;
            *) exit 98 ;;
        esac
        ;;
    cat-file|rev-list|merge-base|rev-parse|for-each-ref|show-ref|tag|init|config|commit|checkout|\
    switch|add|status|reset|remote|update-ref|hash-object|mktag|merge|log|diff|diff-tree|worktree|ls-tree)
        exec "${0%/*}/real-git" "$@" ;;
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
if [[ $1 == -c && -n ${RECOVERY_CREDENTIAL_LOG-} ]]; then
    case $("$GIT_ASKPASS" "Password for 'https://x-access-token@github.com': ") in
        fixture-git-write) printf 'owner Git credential\n' >> "$RECOVERY_CREDENTIAL_LOG" ;;
        fixture-token) printf 'Actions credential\n' >> "$RECOVERY_CREDENTIAL_LOG" ;;
        *) exit 98 ;;
    esac
fi
if [[ $1 == -c && -n ${ORACLE-} ]]; then
    printf '%s\n' "$7" >> "$ORACLE/git-sends"
fi
if [[ $1 == -c && ${GIT_LOSE_REPLY-} == true ]]; then
    env GIT_ALLOW_PROTOCOL=file "$REAL_GIT" "${args[@]}"
    exit 1
fi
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
    unset RELEASE_TAG_POLICY_SHA256
    unset A B PRIOR_SHA
    new_history
    if [[ $CASE_NAME == prepare_* || $CASE_NAME == activate_major ||
        $CASE_NAME == inert_subject || $CASE_NAME == distinct_clocks ]]; then
        cp "$REPO_ROOT"/Dockerfile{,.OpenCode,.OpenCode2} .
        git add Dockerfile{,.OpenCode,.OpenCode2}
        git commit --amend -qm historical
        local new_boundary
        new_boundary=$(git rev-parse HEAD)
        sed -i "s/$boundary/$new_boundary/" scripts/ci/push-range.sh
        boundary=$new_boundary
        export GIT_COMMITTER_DATE=2026-12-30T14:00:00Z GIT_AUTHOR_DATE=2026-12-30T14:00:00Z
    fi
    export CI_SCRIPTS="$PWD/scripts/ci" D="$BATS_TEST_TMPDIR/evidence"
    export REMOTE="$BATS_TEST_TMPDIR/remote.git" FIXTURE_API="$BATS_TEST_TMPDIR/api"
    export GH_CONFIG_DIR="$HOME/gh" XDG_CONFIG_HOME="$HOME/.config"
    export GH_TOKEN=fixture-token GIT_TRANSPORT_LOG="$BATS_TEST_TMPDIR/git-transports"
    export CLI_LOG="$BATS_TEST_TMPDIR/cli" GH_LOG="$BATS_TEST_TMPDIR/gh"
    export API_CALLS="$GH_LOG"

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
    case $CASE_NAME in
        activate_major|inert_subject|distinct_clocks)
            push_batch major || return
            if [[ $CASE_NAME == inert_subject ]]; then
                sed -i 's/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=99.1.2/' Dockerfile.OpenCode
                git add Dockerfile.OpenCode || return
                # shellcheck disable=SC2016
                git commit --amend --allow-empty -qm 'feat: $(touch "$D/executed") ::error:: [click](https://example.invalid) <b> **bold**' \
                    -m 'Release-Bump: major' || return
                after=$(git rev-parse HEAD)
                change_request ".after=\"$after\""
            fi
            activation_before=$before activation_after=$after ;;
        prepare_tie) push_batch minor minor || return ;;
        prepare_merge_root)
            push_batch patch || return
            local root_tree
            printf 'Imported from a second history.\n' > imported.txt
            GIT_INDEX_FILE="$BATS_TEST_TMPDIR/root-index" git add -- imported.txt || return
            root_tree=$(GIT_INDEX_FILE="$BATS_TEST_TMPDIR/root-index" git write-tree) || return
            rm -- imported.txt || return
            imported_root=$(git commit-tree "$root_tree" \
                -m 'feat: start imported history' -m 'Release-Bump: minor') || return
            git merge -q --allow-unrelated-histories "$imported_root" \
                -m $'feat: merge imported history\n\nRelease-Bump: patch' || return
            after=$(git rev-parse HEAD) || return
            change_request ".after=\"$after\"" || return ;;
        prepare_invalid|prepare_bad_followup)
            push_batch minor missing || return
            local folded_after=$after
            if [[ $CASE_NAME == prepare_invalid ]]; then push_batch patch || return
            else push_batch missing || return; fi ;;
        *) if [[ -n ${PRIOR_SHA-} ]]; then push_batch patch || return
           else push_batch patch minor || return; fi ;;
    esac
    export GITHUB_EVENT_PATH="$BATS_TEST_TMPDIR/event" GITHUB_SHA="$after"
    export GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main GITHUB_REPOSITORY=cwimmer/devcontainer
    export GITHUB_WORKFLOW_REF=cwimmer/devcontainer/.github/workflows/image-build.yaml@refs/heads/main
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
        if [[ $tool == curl && -n ${ZIP_HELPER-} ]]; then
            ln -s "$HOME/bin/gh" "$HOME/bin/curl" || return
            continue
        fi
        ln -s "$REPO_ROOT/tests/test_helper/deny-external.sh" "$HOME/bin/$tool" || return
    done
    release_api_fixture || return
    case $CASE_NAME in
        activate_major|inert_subject|distinct_clocks|prepare_*)
            prepare_scenario
            return ;;
        minor_from_142|orphan_other_major|activation_after_legacy1|inventory_*)
            inventory_scenario
            return ;;
    esac
    if [[ -n ${ZIP_HELPER-} ]]; then
        artifact_scenario
        return
    fi
    case $CASE_NAME in
        recovered_A_blocked_B|cancelled_blocked_B|partial_successor|first_covering_release|\
        queued_retry_of_failed_A|zero_authority_block|admitted_cancel_before_arm|\
        queued_predecessor|interrupted_readiness|invalid_ancestor|contradictory_zero|missing_fact|\
        retained_ready_failed_writer|denied_retry_of_failed_writer|missing_validation|\
        failed_retry_after_block|conflicting_write_history)
            classification_fixture ;;
    esac
}

inventory_index() {
    jq -csS --arg edition "$1" --arg revision "$2" --arg run "$3" --arg number "$4" '
        (add | map(select(.image==$edition))) as $records |
        {schemaVersion:2,mediaType:"application/vnd.oci.image.index.v1+json",
         manifests:(($records | map(.manifest)) + [$records[].attestations[]]),
         annotations:{"org.opencontainers.image.revision":$revision,
                      "io.cwimmer.run-id":$run,"io.cwimmer.run-number":$number}}
    ' "$REG"/records-{amd64,arm64}.json
}

inventory_fixture_digest() {
    local sum
    sum=$(sha256sum < "$1") || return
    printf 'sha256:%s' "${sum%% *}"
}

inventory_fixture_tag() {
    local version=$1 target=$2 previous=$3 run=$4 number=$5 indexes=$6 edition digests oid
    digests='{}'
    for edition in base opencode1 opencode2; do
        digests=$(jq -c --arg edition "$edition" --arg digest "$(inventory_fixture_digest "$indexes/$edition")" \
            '.[$edition]=$digest' <<< "$digests") || return
    done
    {
        printf 'object %s\ntype commit\ntag %s\n' "$target" "$version"
        printf 'tagger Fixture <fixture@example.invalid> 1798645949 +0000\n\n'
        jq -cnS --arg before "$previous" --arg after "$target" --arg run_id "$run" --arg run_number "$number" \
            --argjson digests "$digests" '{$before,$after,$run_id,$run_number,$digests}'
        printf '\nFixture release for all editions.\n'
    } > "$D/tag-input" || return
    oid=$(git mktag < "$D/tag-input") || return
    if [[ $indexes == "$D/prepared" ]]; then
        cp "$D/tag-input" "$indexes/tag"
    else
        git update-ref "refs/tags/$version" "$oid" &&
            git push https://github.com/cwimmer/devcontainer.git "refs/tags/$version"
    fi
}

inventory_scenario() {
    local arch edition package name version alias prior digest old_oid bad_parent='' previous=''
    export INVENTORY_VERSION=v1.0.0 GITHUB_ACTOR=fixture
    local migration_revision=$activation_before migration_run=71 migration_number=6
    local tag_before=$activation_before
    local fixture="$D/previous" prep="$D/prepared"
    mkdir -p "$fixture" "$prep" || return
    # The common fixture denies curl. Enable only the fixed registry reads.
    ln -s "$REG/bin/oras" "$REG/bin/curl" || return
    export PATH="$REG/bin:$PATH"
    if [[ $CASE_NAME == inventory_wrong_ancestry ]]; then
        bad_parent=$(printf 'sha256:%064d' 0)
    fi
    for arch in amd64 arm64; do
        family_fixture "$arch" "$bad_parent" || return
        stage > "$D/stage-$arch" 2>&1 || { cat "$D/stage-$arch" >&2; return 1; }
        cp "$OUT/records-$arch.json" "$REG/" || return
    done
    case $CASE_NAME in
        minor_from_142|orphan_other_major|inventory_wrong_major_alias|inventory_wrong_minor_alias|\
        inventory_missing_minor_alias|inventory_missing_before|inventory_nonforward_before)
            migration_revision=$activation_after migration_run=72 migration_number=7
            INVENTORY_VERSION=v1.5.0 previous=v1.4.2 ;;
        prepare_*)
            migration_revision=$activation_after migration_run=72 migration_number=7
            INVENTORY_VERSION=v1.1.0 previous=v1.0.0 ;;
    esac
    for edition in base opencode1 opencode2; do
        inventory_index "$edition" "$migration_revision" "$migration_run" "$migration_number" > "$fixture/$edition" || return
        inventory_index "$edition" "$GITHUB_SHA" "$GITHUB_RUN_ID" "$GITHUB_RUN_NUMBER" > "$prep/$edition" || return
    done
    mkdir -p "$REG/repos/"{devcontainer,devcontainer-opencode1,devcontainer-opencode2} || return
    while read -r edition package name; do
        cp "$fixture/$edition" "$REG/repos/$package/$name" || return
        if [[ -n $previous && $name == latest ]]; then
            for version in "$previous" "${previous%.*}" "${previous%%.*}"; do
                cp "$fixture/$edition" "$REG/repos/$package/$version" || return
            done
        fi
    done <<'TAGS'
base devcontainer latest
opencode1 devcontainer opencode
opencode2 devcontainer opencode2
opencode1 devcontainer-opencode1 latest
opencode2 devcontainer-opencode2 latest
TAGS
    if [[ -n $previous ]]; then
        case $CASE_NAME in
            inventory_missing_before) tag_before=$(printf '%040d' 1) ;;
            inventory_nonforward_before) tag_before=$GITHUB_SHA ;;
        esac
        inventory_fixture_tag "$previous" "$migration_revision" "$tag_before" "$migration_run" "$migration_number" "$fixture" || return
        old_oid=$(git rev-parse "refs/tags/$previous") || return
        jq -cn --arg tag "$previous" --arg oid "$old_oid" --arg sha "$migration_revision" \
            '{prior_release:{$tag,$oid,$sha},migration:null}' > "$D/baseline.json" || return
    else
        jq -cn --arg revision "$migration_revision" --arg id "$migration_run" --arg number "$migration_number" \
            '{prior_release:null,migration:{$revision,run:{$id,$number}}}' > "$D/baseline.json" || return
    fi
    inventory_fixture_tag "$INVENTORY_VERSION" "$GITHUB_SHA" "$before" "$GITHUB_RUN_ID" "$GITHUB_RUN_NUMBER" "$prep" || return
    case $CASE_NAME in
        orphan_other_major) cp "$prep/opencode2" "$REG/repos/devcontainer-opencode2/v19.0.0" || return ;;
        inventory_full_page)
            for version in {001..100}; do touch "$REG/repos/devcontainer-opencode2/filler-$version" || return; done
            cp "$prep/opencode2" "$REG/repos/devcontainer-opencode2/v19.0.0" || return ;;
        inventory_missing_primary) rm "$REG/repos/devcontainer-opencode1/latest" || return ;;
        inventory_mixed_initial_run) cp "$prep/opencode1" "$REG/repos/devcontainer/opencode" || return ;;
        inventory_wrong_major_alias) cp "$prep/base" "$REG/repos/devcontainer/v1" || return ;;
        inventory_wrong_minor_alias) cp "$prep/base" "$REG/repos/devcontainer/v1.4" || return ;;
        inventory_missing_minor_alias) rm "$REG/repos/devcontainer/v1.4" || return ;;
        activation_after_legacy1)
            cp "$prep/opencode1" "$REG/repos/devcontainer-opencode1/v1.0.0" || return
            cp "$prep/opencode1" "$REG/repos/devcontainer/opencode" || return ;;
        inventory_denied) export DENY=ghcr.io/cwimmer/devcontainer:opencode ;;
        inventory_git_only|inventory_git_oid)
            inventory_fixture_tag v1.0.0 "$GITHUB_SHA" "$before" "$GITHUB_RUN_ID" "$GITHUB_RUN_NUMBER" "$fixture" || return
            if [[ $CASE_NAME == inventory_git_oid ]]; then
                git tag -fa v1.0.0 -m 'Different local annotation' || return
            fi ;;
        inventory_unlisted) export TAG_LIST_OMIT=opencode ;;
        inventory_malformed) edit_registry_index devcontainer/latest '.manifests[0].size=-1' || return ;;
    esac
    : > "$D/expected-rows"
    for alias in "$INVENTORY_VERSION" "${INVENTORY_VERSION%.*}" "${INVENTORY_VERSION%%.*}" latest legacy; do
        while read -r edition package name; do
            prior=null
            if [[ -f $REG/repos/$package/$name ]]; then
                prior=$(jq -cn --arg d "$(inventory_fixture_digest "$fixture/$edition")" '$d') || return
            fi
            digest=$(inventory_fixture_digest "$prep/$edition") || return
            jq -cn --arg edition "$edition" --arg ref "ghcr.io/cwimmer/$package:$name" \
                --argjson prior "$prior" --arg desired "$digest" '{$edition,$ref,$prior,$desired}' >> "$D/expected-rows" || return
        done < <(if [[ $alias == legacy ]]; then printf '%s\n' 'opencode1 devcontainer opencode' 'opencode2 devcontainer opencode2'
                 else printf '%s\n' "opencode1 devcontainer-opencode1 $alias" "opencode2 devcontainer-opencode2 $alias" "base devcontainer $alias"
                 fi)
    done
    jq -s '.' "$D/expected-rows" > "$D/expected-targets.json"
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
         created_at:"2026-12-30T16:00:00Z",path:".github/workflows/image-build.yaml",event:"push",head_branch:"main",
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
    if [[ $activation_after == "$after" ]]; then
        fixture_activity 9007199254741002 "$boundary" "$before" '2026-12-30T15:52:28Z' |
            jq -cs '.' > "$FIXTURE_API/activity-second" || return
    else
        fixture_activity 9007199254741002 "$earlier_before" "$earlier_after" '2026-12-30T15:52:28Z' |
            jq -cs '.' > "$FIXTURE_API/activity-second" || return
    fi
    fixture_run "$after" "$GITHUB_RUN_ID" "$GITHUB_RUN_NUMBER" 2 in_progress || return
    if [[ $activation_after != "$after" ]]; then
        fixture_run "$activation_after" 72 7 1 completed || return
    fi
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
    if [[ $name == recover-release ]]; then
        # This fixture models a local owner even when the test suite runs
        # in the source job on GitHub Actions.
        chmod 700 "$D" || return
        env -u GITHUB_ACTIONS bash "$CI_SCRIPTS/$name.sh" "$command" "$D" "$@"
    else
        bash "$CI_SCRIPTS/$name.sh" "$command" "$D" "$@"
    fi
}

artifact_setup() {
    # Only the compiled tool is shared. All output stays in the test case.
    ZIP_HELPER="$BATS_FILE_TMPDIR/release-zip"
}

artifact_edit() {
    local file=$1
    shift
    jq "$@" "$FIXTURE_API/$file" > "$D/modified" && mv "$D/modified" "$FIXTURE_API/$file"
}

artifact_job() {
    local kind=$1 run=$2 try=$3 id=$4 conclusion=$5 arch=${6-} runner=ubuntu-24.04
    local name=release receipt=${7:-skipped}
    if [[ $kind == native ]]; then
        [[ $arch == amd64 ]] || runner=ubuntu-24.04-arm
        name="trusted ($arch, $runner)"
    fi
    local path="jobs-$run-$try"
    # shellcheck disable=SC2016
    artifact_edit "$path" --arg kind "$kind" --arg name "$name" --arg conclusion "$conclusion" --argjson id "$id" \
        --argjson offset "$((try * 10))" --arg receipt "$receipt" '
        def step($n; $result): {name:.,number:($n+$offset),status:"completed",conclusion:$result};
        def proposal($k; $produce; $n):
            (if $k==$kind then "success" else "skipped" end) as $result |
            [($produce|step($n;$result)), (("Upload "+$k)|step($n+2;$result)), (("Bind "+$k)|step($n+5;$result))];
        .jobs[0] as $template |
        .jobs += [$template | . + {$id,$name,$conclusion,steps:(
            [("Set up job"|step(1;"success")), ("Checkout"|step(3;"success"))] +
            (if $kind=="native" then
                [("Build and stage native images"|step(6;$conclusion)),
                 ("Prepare native records"|step(8;$conclusion)),
                 ("Upload native"|step(10;$conclusion)), ("Bind native"|step(13;$conclusion))]
             else
                ["Admit publication"|step(6;"success")] +
                proposal("release";"Freeze release";8) + proposal("resume";"Prepare resume";14) +
                [("registry-01"|step(20;"failure")), ("Collect outcome"|step(23;$receipt)),
                 ("Upload outcome"|step(25;$receipt)), ("Bind outcome"|step(28;$receipt))]
             end) + [("Post Checkout"|step(30;"skipped")), ("Complete job"|step(31;"success"))])}] |
        .total_count=(.jobs|length)'
}

artifact_zip() {
    local kind=$1 try=$2 producer=$3 id=$4 arch=${5-} run=${6:-$GITHUB_RUN_ID}
    local number_text=${7:-$GITHUB_RUN_NUMBER} event_file=${8:-$D/push-event}
    local name="$kind-$run-$try${arch:+-$arch}" member="$kind.json"
    local -a extra=()
    jq -c --argjson run_id "$run" --argjson run_number "$number_text" \
        --argjson attempt "$try" --argjson job_id "$producer" --arg arch "$arch" \
        --arg kind "$kind" --arg digest "${RELEASE_FIXTURE_DIGEST-}" '
        . as $event | {$run_id,$run_number,$attempt,$job_id,event:$event} +
        if $kind=="native" then
            {$arch,records:[["base","opencode1","opencode2"][] |
                {image:.,$arch,sha:$event.after,run_id:($run_id|tostring),run_number:($run_number|tostring),
                 manifest:{platform:{os:"linux",architecture:$arch}},attestations:[{}],
                 config:{},diff_ids:[],layers:[],materials:[],root:"fixture"}]}
        else
            {schema:1,admission:{schema:1,readiness_job_id:800,readiness_attempt:1,$run_id,
                action:"prepare",identity_sha256:("b"*64),owner:null}} +
            if $kind=="release" then {identity:{}}
            elif $kind=="resume" then {proposal:{id:301,$digest}}
            else {$job_id,$run_id,$attempt,repository:$event.repository,
                workflow_path:".github/workflows/image-build.yaml",ref:$event.ref,before:$event.before,after:$event.after,
                readiness_job_id:800,readiness_attempt:1,admission_sha256:("a"*64),proposal:{id:301,$digest},
                phase:"registry-01",reason:"possible_write",request:null,verified:[]}
            end
        end | if $kind=="outcome" then del(.event,.run_number,.admission) else . end
        ' "$event_file" > "$FIXTURE_API/source-$id" || return
    if [[ $kind == native && -f $REG/records-$arch.json ]]; then
        # shellcheck disable=SC2016
        artifact_edit "source-$id" --slurpfile records "$REG/records-$arch.json" '.records=$records[0]' || return
    fi
    if [[ $id == 202 ]]; then
        case $CASE_NAME in
            duplicate_member) extra=(native.json "$FIXTURE_API/source-$id") ;;
            extra_member) extra=(other.json "$FIXTURE_API/source-$id") ;;
            traversal) member=../native.json ;;
            wrong_run) artifact_edit "source-$id" '.run_id=404' || return ;;
            swapped_attempt) artifact_edit "source-$id" '.attempt=1' || return ;;
        esac
    fi
    "$ZIP_HELPER" "$FIXTURE_API/zip-$id" "$member" "$FIXTURE_API/source-$id" "${extra[@]}" || return
    digest=$(sha256sum "$FIXTURE_API/zip-$id") || return
    digest="sha256:${digest%% *}"
    local zip_digest=$digest number expired=false
    if [[ $id == 202 ]]; then
        case $CASE_NAME in
        bad_digest) printf 'changed archive' >> "$FIXTURE_API/zip-$id" ;;
            expired_input|frozen_bundle) expired=true ;;
        esac
    fi
    case $kind in
        native) number=$((try * 10 + 13)) ;;
        release) number=$((try * 10 + 13)); RELEASE_FIXTURE_DIGEST=$digest ;;
        resume) number=$((try * 10 + 19)) ;;
        outcome) number=$((try * 10 + 28)) ;;
    esac
    # shellcheck disable=SC2016
    artifact_edit "artifacts-$run" --argjson id "$id" --arg name "$name" --arg digest "$zip_digest" \
        --argjson expired "$expired" --argjson run "$run" --slurpfile event "$event_file" '
        .artifacts += [{$id,$name,$digest,$expired,
            workflow_run:{id:$run,repository_id:895132679,head_repository_id:895132679,head_branch:"main",head_sha:$event[0].after}}] |
        .total_count=(.artifacts|length)' || return
    printf '2026-12-30T16:00:00.1234567Z An unrelated message\r\n2026-12-30T16:00:01.1234567Z RM024_ARTIFACT %s %s %s\r\n' \
        "$name" "$id" "$digest" > "$FIXTURE_API/log-$producer-$number" || return
    printf 'RM024_ARTIFACT %s 999 sha256:%064d\n' "$name" 0 > "$FIXTURE_API/log-$producer-$((try * 10 + 1))"
    # Read by the BATS tests after scenario setup.
    # shellcheck disable=SC2034
    artifact_id=$id binding_number=$number archive_name=$name
}

artifact_scenario() {
    local run=$GITHUB_RUN_ID kind='' fault=''
    local RELEASE_FIXTURE_DIGEST='' second_arm=815
    case $CASE_NAME in
        rerun_failed_arm64|paged_artifacts)
            export GITHUB_RUN_ATTEMPT=3
            fixture_run "$GITHUB_SHA" "$run" "$GITHUB_RUN_NUMBER" 3 in_progress || return
            # Only publication was rerun after the second attempt's
            # successful build; no replacement native or aggregate job.
            artifact_edit "jobs-$run-3" '.jobs[0]+={name:"release",status:"in_progress",conclusion:null}' ||
                return ;;
    esac
    jq '{event:"push",repository:.repository.full_name,ref,before,after,created,deleted,forced}' \
        "$GITHUB_EVENT_PATH" > "$D/push-event" || return
    printf '%s\n' '{"total_count":0,"artifacts":[]}' > "$FIXTURE_API/artifacts-72"
    cp "$FIXTURE_API/artifacts-72" "$FIXTURE_API/artifacts-$run" || return
    artifact_edit "jobs-$run-1" '.jobs[0].name="source"' || return
    artifact_edit "jobs-$run-2" '.jobs[0].name="source"' || return
    case $CASE_NAME in
        binding_*) kind=${CASE_NAME#binding_} ;;
        forged_elsewhere_*) kind=${CASE_NAME#forged_elsewhere_}; fault=elsewhere ;;
        fault_*_*) kind=${CASE_NAME#fault_}; fault=${kind#*_}; kind=${kind%%_*} ;;
    esac
    if [[ -z $kind || $kind == native ]]; then
        artifact_job native "$run" 1 811 success amd64 || return
        artifact_job native "$run" 1 163384218481 failure arm64 || return
        fixture_job "$run" 1 814 build failure || return
        if [[ $CASE_NAME != missing_arm64 ]]; then
            artifact_job native "$run" 2 "$second_arm" success arm64 || return
        fi
        fixture_job "$run" 2 816 build success || return
        artifact_zip native 1 811 201 amd64 || return
        if [[ $CASE_NAME != missing_arm64 ]]; then
            artifact_zip native 2 "$second_arm" 202 arm64 || return
        fi
        attempt=2 job_id=$second_arm
        case $CASE_NAME in
            failed_replacement)
                artifact_job native "$run" 2 817 failure amd64 || return ;;
            composite_only)
                artifact_edit "jobs-$run-2" '(.jobs[]|select(.id==815)|.steps) |= map(select(.number<=26 or .number>=50))' ||
                    return ;;
            duplicate_id)
                artifact_edit "artifacts-$run" '.artifacts[1].id=.artifacts[0].id' || return ;;
            paged_artifacts)
                cp "$FIXTURE_API/artifacts-$run" "$FIXTURE_API/artifacts-$run-next" || return
                artifact_edit "artifacts-$run" 'del(.artifacts[1])' || return
                artifact_edit "artifacts-$run-next" 'del(.artifacts[0])' || return ;;
        esac
    fi
    if [[ $kind == release || $kind == resume || $kind == outcome ||
          $CASE_NAME == frozen_bundle || $CASE_NAME == writer_chain || $CASE_NAME == forged_receipt ||
          $CASE_NAME == duplicate_receipt || $CASE_NAME == swapped_proposal || $CASE_NAME == both_proposals ]]; then
        attempt=1 job_id=831
        [[ $CASE_NAME != frozen_bundle ]] || attempt=2
        artifact_job release "$run" "$attempt" "$job_id" failure || return
        artifact_zip release "$attempt" "$job_id" 301 || return
        if [[ $kind != release && $CASE_NAME != frozen_bundle ]]; then
            local receipt=skipped
            if [[ $kind == outcome || -z $kind ]]; then receipt=success; fi
            artifact_job resume "$run" 2 832 failure '' "$receipt" || return
            artifact_zip resume 2 832 302 || return
            attempt=2 job_id=832
            if [[ $kind == outcome || -z $kind ]]; then
                artifact_zip outcome 2 832 303 || return
            fi
        fi
    fi
    if [[ $CASE_NAME == predecessor_writer ]]; then
        fixture_run "$activation_after" 72 7 2 completed || return
        jq -c --arg before "$activation_before" --arg after "$activation_after" \
            '. + {$before,$after}' "$D/push-event" > "$D/earlier-event" || return
        artifact_job release 72 1 841 failure || return
        artifact_job release 72 2 842 failure || return
        artifact_zip release 1 841 401 '' 72 7 "$D/earlier-event" || return
        artifact_zip release 2 842 402 '' 72 7 "$D/earlier-event" || return
    fi
    local log="$FIXTURE_API/log-$job_id-$binding_number" job_list="jobs-$run-$attempt"
    case ${fault:-$CASE_NAME} in
        elsewhere)
            cp "$log" "$FIXTURE_API/log-$job_id-$((attempt * 10 + 1))" || return
            : > "$log" ;;
        duplicate_line) cat "$log" >> "$D/duplicate"; cat "$D/duplicate" >> "$log" ;;
        stale_log|digest_mismatch) sed -i -E "s/sha256:[a-f0-9]{64}/sha256:$(printf '%064d' 0)/" "$log" ;;
        id_mismatch) sed -i "s/ $artifact_id / 999 /" "$log" ;;
        absent_log) rm "$log" ;;
        expired_redirect) rm "$FIXTURE_API/zip-$artifact_id" ;;
        wrong_attempt) attempt=$((3-attempt)) ;;
        forged_receipt)
            artifact_edit "source-303" '.job_id=831' || return
            artifact_reseal outcome 303 832 48 || return ;;
        duplicate_receipt)
            artifact_edit "artifacts-$run" '.artifacts += [.artifacts[-1] | .id=304] | .total_count+=1' || return ;;
        swapped_proposal)
            artifact_edit "source-302" '.proposal.id=302' || return
            artifact_reseal resume 302 832 39 || return ;;
        both_proposals)
            artifact_edit "$job_list" '(.jobs[]|select(.id==832)|.steps[]|select(.name|IN("Freeze release","Upload release","Bind release"))|.conclusion)="success"' ||
                return ;;
        duplicate_name|duplicate_number|failed_producer|failed_upload|skipped_binding)
            local producer upload="Upload $kind" bind="Bind $kind"
            case $kind in
                native) producer="Prepare native records" ;;
                release) producer="Freeze release" ;;
                resume) producer="Prepare resume" ;;
                outcome) producer="Collect outcome" ;;
            esac
            # shellcheck disable=SC2016
            artifact_edit "$job_list" --argjson job_id "$job_id" --arg producer "$producer" \
                --arg upload "$upload" --arg bind "$bind" --arg fault "$fault" '
                (.jobs[]|select(.id==$job_id)|.steps) |=
                    if $fault=="duplicate_name" then . + [(.[]|select(.name==$bind)|.number+=100)]
                    elif $fault=="duplicate_number" then .[-1].number=.[0].number
                    elif $fault=="failed_producer" then (.[]|select(.name==$producer)|.conclusion)="failure"
                    elif $fault=="failed_upload" then (.[]|select(.name==$upload)|.conclusion)="failure"
                    else (.[]|select(.name==$bind)|.conclusion)="skipped" end' || return ;;
    esac
    # Preparation adds the publisher jobs and scans the registry before
    # collecting evidence. The hosted activation path needs that inventory.
    if [[ ${1-} == defer-collection ]]; then return 0; fi
    if [[ $fault == duplicate_number ]]; then
        if cli release-evidence collect > "$D/collect-log" 2>&1; then return 1; fi
        grep -F 'invalid or missing jobs for attempt' "$D/collect-log"
    else
        cli release-evidence collect > "$D/collect-log"
    fi
}

artifact_reseal() {
    local kind=$1 id=$2 producer=$3 number=$4 digest
    "$ZIP_HELPER" "$FIXTURE_API/zip-$id" "$kind.json" "$FIXTURE_API/source-$id" || return
    digest=$(sha256sum "$FIXTURE_API/zip-$id") || return
    digest="sha256:${digest%% *}"
    # shellcheck disable=SC2016
    artifact_edit "artifacts-$GITHUB_RUN_ID" --argjson id "$id" --arg digest "$digest" \
        '(.artifacts[]|select(.id==$id)|.digest)=$digest' || return
    sed -i -E "s/sha256:[a-f0-9]{64}/$digest/" "$FIXTURE_API/log-$producer-$number"
}

fixture_resume_admission() {
    local mode=$1
    case $mode in
        retained) ;;
        retained_wrong_hash)
            artifact_edit source-302 '.admission.identity_sha256=("c"*64)' || return ;;
        retained_wrong_readiness)
            artifact_edit source-302 '.admission.readiness_job_id=801' || return ;;
        fresh|fresh_wrong_hash)
            # A fresh approval can identify a different readiness job and
            # attempt, but must retain the original publication identity.
            # shellcheck disable=SC2016
            artifact_edit source-302 --arg mode "$mode" '
                . as $resume | .admission |= (. + {action:"resume",owner:$resume.proposal,
                    readiness_job_id:801,readiness_attempt:2} |
                    if $mode=="fresh_wrong_hash" then .identity_sha256=("c"*64) else . end)
            ' || return ;;
        *) return 1 ;;
    esac
    artifact_reseal resume 302 832 39
}

prepare_scenario() {
    local arch
    inventory_scenario || return
    # Both protocols stay inside the fixture: each adapter validates its
    # own request shape and never delegates to a real HTTP client.
    mkdir "$REG/bin/registry" || return
    mv "$REG/bin/curl" "$REG/bin/registry/curl" || return
    ln -s ../oras "$REG/bin/registry/oras" || return
    cat > "$REG/bin/curl" <<'SH'
#!/usr/bin/env bash
case ${2-} in
    --config) exec "${0%/*}/registry/curl" "$@" ;;
    --fail) exec "$HOME/bin/curl" "$@" ;;
    *) exit 98 ;;
esac
SH
    chmod +x "$REG/bin/curl" || return
    if [[ $CASE_NAME == prepare_wrong_parent ]]; then
        for arch in amd64 arm64; do
            mv "$REG/$arch" "$REG/previous-$arch" || return
            family_fixture "$arch" "sha256:$(printf '%064d' 0)" || return
            stage > "$D/stage-$arch" 2>&1 || { cat "$D/stage-$arch" >&2; return 1; }
            cp "$OUT/records-$arch.json" "$REG/" || return
        done
    fi
    if [[ -n ${folded_after-} ]]; then
        fixture_activity 9007199254741005 "$activation_after" "$folded_after" '2026-12-30T15:52:28.5Z' |
            jq -cs --slurpfile first "$FIXTURE_API/activity-first" '$first[0]+.' > "$D/activity" || return
        mv "$D/activity" "$FIXTURE_API/activity-first" || return
        fixture_run "$folded_after" 73 7 1 completed || return
        fixture_job 73 1 730 build failure || return
        printf '%s\n' '{"total_count":0,"artifacts":[]}' > "$FIXTURE_API/artifacts-73"
    fi
    artifact_scenario defer-collection || return
    fixture_job "$GITHUB_RUN_ID" 1 801 publication_ready success || return
    fixture_job "$GITHUB_RUN_ID" 2 832 release in_progress || return
    prepare_writer_clock 2 '2026-12-30T16:00:00Z' || return
    jq -cn --arg sha "$GITHUB_SHA" --arg prior "$activation_after" --arg folded "${folded_after-}" '
        {($sha):{writes:"zero",publication:"not_admitted",reason:"preflight",proof:[]}} +
        (if $prior!=$sha then {($prior):{writes:"complete",publication:"completed",reason:"verified",
            proof:[],covering_release:{sha:$prior,tag:"v1.0.0"}}} else {} end) +
        (if $folded!="" then {($folded):{writes:"zero",publication:"not_admitted",reason:"validation",
            proof:[{attempt:1,job_id:730,steps:[],basis:"unreachable"}]}} else {} end)
    ' > "$D/facts.json" || return
    if [[ $CASE_NAME == prepare_replay ]]; then
        prepare_replay_fixture || return
    fi
    cli release-inventory scan && cli release-evidence collect &&
        cli release-evidence classify > "$D/classification.json"
}

prepare_replay_fixture() {
    local original=$GITHUB_SHA old_before=$before newer edition package
    local current="$D/complete-current" next="$D/complete-next"
    mkdir "$current" "$next" || return
    cp "$D/prepared/"{base,opencode1,opencode2} "$current/" || return
    inventory_fixture_tag v1.1.0 "$original" "$old_before" "$GITHUB_RUN_ID" "$GITHUB_RUN_NUMBER" "$current" || return
    push_batch patch || return
    newer=$after
    for edition in base opencode1 opencode2; do
        package=devcontainer
        if [[ $edition != base ]]; then package+="-$edition"; fi
        inventory_index "$edition" "$newer" 92 9 > "$next/$edition" || return
        cp "$current/$edition" "$REG/repos/$package/v1.1.0" || return
        cp "$next/$edition" "$REG/repos/$package/v1.1.1" || return
        cp "$next/$edition" "$REG/repos/$package/v1.1" || return
        cp "$next/$edition" "$REG/repos/$package/v1" || return
        cp "$next/$edition" "$REG/repos/$package/latest" || return
        if [[ $edition != base ]]; then cp "$next/$edition" "$REG/repos/devcontainer/$edition" || return; fi
    done
    inventory_fixture_tag v1.1.1 "$newer" "$original" 92 9 "$next" || return
    GIT_ALLOW_PROTOCOL='file' "$REAL_GIT" push -q "$REMOTE" "$newer:refs/heads/main" || return
    git checkout -q --detach "$original" || return
    fixture_activity 9007199254741006 "$original" "$newer" '2026-12-30T15:52:30Z' |
        jq -cs --slurpfile first "$FIXTURE_API/activity-first" '.+$first[0]' > "$D/activity" || return
    mv "$D/activity" "$FIXTURE_API/activity-first" || return
    fixture_run "$newer" 92 9 1 completed || return
    fixture_git_final 92 || return
    fixture_git_final "$GITHUB_RUN_ID" || return
    jq --arg original "$original" --arg newer "$newer" '
        def complete($version; $sha):
            {writes:"complete",publication:"completed",reason:"verified",proof:[],
             covering_release:{tag:$version,sha:$sha}};
        .[$original]=complete("v1.1.0";$original) | .[$newer]=complete("v1.1.1";$newer)
    ' "$D/facts.json" > "$D/completed-facts" && mv "$D/completed-facts" "$D/facts.json"
}

verify_prepared_upload() {
    local id=901 name="release-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
    local RELEASE_FIXTURE_DIGEST=''
    artifact_zip release "$GITHUB_RUN_ATTEMPT" 832 "$id" || return
    cp "$D/release.json" "$FIXTURE_API/source-$id" || return
    artifact_reseal release "$id" 832 "$((GITHUB_RUN_ATTEMPT * 10 + 13))" || return
    local digest
    digest=$(inventory_fixture_digest "$FIXTURE_API/zip-$id") || return
    cli release-artifacts verify "$name" "$id" "$digest"
}

prepare_writer_clock() {
    local try=$1 start=$2 run=$GITHUB_RUN_ID path
    # shellcheck disable=SC2016
    artifact_edit "jobs-$run-$try" --arg start "$start" '
        (.jobs[] | select(.name=="release")) |=
            (. + {status:"in_progress",conclusion:null,started_at:$start})' || return
    fixture_clock "$run" "$try" "$start" "$start" || return
    for path in "run-$run" "attempt-$run-$try"; do
        # shellcheck disable=SC2016
        artifact_edit "$path" --arg start "$start" '.created_at=$start' || return
    done
}

prepare_selection() {
    cli release-prepare decide && cli release-artifacts select
}

fixture_prepare_admission() {
    local identity admission
    cli release-prepare render || return
    identity=$(sha256sum < "$D/identity.json") || return
    jq -cnS --argjson run_id "$GITHUB_RUN_ID" --argjson readiness_job_id "${1:-801}" --arg identity_sha256 "${identity%% *}" '
      {schema:1,$readiness_job_id,readiness_attempt:1,$run_id,action:"prepare",$identity_sha256,owner:null}
    ' > "$D/admission.json" || return
    admission=$(sha256sum < "$D/admission.json") || return
    jq -c --arg admission_sha256 "${admission%% *}" '
      {operation:"prepare",identity_sha256,owner, $admission_sha256}
    ' "$D/admission.json" > "$D/admitted.json"
}

retry_freeze_with_new_clock() {
    local previous=$D retry="$BATS_TEST_TMPDIR/retry" run=$GITHUB_RUN_ID
    mkdir "$retry" || return
    cp "$previous"/{facts,admission,admitted,baseline}.json "$retry/" || return
    export D=$retry GITHUB_RUN_ATTEMPT=3 TZ=Pacific/Auckland
    git config user.name 'Different runner' && git config user.email different@example.invalid || return
    cp "$FIXTURE_API/jobs-$run-2" "$FIXTURE_API/jobs-$run-3" || return
    artifact_edit "jobs-$run-2" '
      (.jobs[] | select(.name=="release")) += {status:"completed",conclusion:"failure"}' || return
    artifact_edit "jobs-$run-3" '
      .jobs |= map(select(.name=="release") | . + {run_attempt:3,id:833}) | .total_count=(.jobs|length)' || return
    artifact_edit "attempt-$run-2" '.status="completed" | .conclusion="failure"' || return
    artifact_edit "run-$run" '.run_attempt=3' || return
    cp "$FIXTURE_API/run-$run" "$FIXTURE_API/attempt-$run-3" || return
    jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$run" > "$FIXTURE_API/list-$GITHUB_SHA" || return
    prepare_writer_clock 3 '2026-12-31T16:00:00Z' || return
    cli release-inventory scan && cli release-evidence collect &&
        cli release-evidence classify > "$D/classification.json" &&
        prepare_selection && cli release-prepare freeze
}

fixture_running_readiness() {
    export GITHUB_OUTPUT="$D/readiness-outputs"
    fixture_authority || return
    fixture_job "$GITHUB_RUN_ID" 2 834 publication_ready success || return
    artifact_edit "jobs-$GITHUB_RUN_ID-2" '
        .jobs |= map(select(.name!="release") |
            if .name=="publication_ready" then . + {status:"in_progress",conclusion:null} else . end) |
        .total_count=(.jobs|length)'
}

fixture_authority() {
    printf '[]\n' > "$FIXTURE_API/rulesets" || return
    local sum
    sum=$(sha256sum < "$FIXTURE_API/rulesets") || return
    export RELEASE_TAG_POLICY_SHA256="${sum%% *}"
}

recovery_source() {
    local run=$1 attempt=${2:-1}
    artifact_edit "jobs-$run-$attempt" '
        (.jobs[]|select(.name|IN("source","check")))|= . + {name:"source",status:"completed",conclusion:"success",
        steps:[{name:"Validate pushed commit messages",number:7,status:"completed",conclusion:"success"}]}' || return
    export RELEASE_RECOVERY_CONFIG="$BATS_TEST_TMPDIR/recovery-config.json"
    mkdir -m 700 -- "$BATS_TEST_TMPDIR/recovery-reports" || return
    (umask 077; jq -cn --argjson activation "$RELEASE_ACTIVATION" --arg tag_policy_sha256 "$RELEASE_TAG_POLICY_SHA256" '
        {repository:"cwimmer/devcontainer",$activation,$tag_policy_sha256}' > "$RELEASE_RECOVERY_CONFIG") || return
    export RELEASE_RECOVERY_REPORT_DIR="$BATS_TEST_TMPDIR/recovery-reports"
}

recovery_history_A() {
    history_seed_142 || return
    history_push 100 minor || return
    A=$after
    history_start 100 02 first && history_writer && history_upload
}

recovery_blocked_B() {
    export ORACLE="$BATS_TEST_TMPDIR/oracle"
    mkdir -p "$ORACLE" || return
    RECOVERY_HISTORICAL=true history_push 101 patch || return
    B=$after
    history_begin 101 03 first && history_end blocked || return
    fixture_job 101 1 10112 release skipped || return
    artifact_edit jobs-101-1 '(.jobs[] | select(.name=="release")) |=
        (.steps=[] | .started_at=null | .completed_at=null)'
}

recovery_deny_git() {
    local ordinal
    cli release-publish arm || return
    for ordinal in {1..14}; do cli release-publish write "$ordinal" || return; done
    mkdir -p -- "$REMOTE/hooks" || return
    cat > "$REMOTE/hooks/pre-receive" <<'HOOK'
#!/usr/bin/env bash
read -r _ _ ref
[[ $ref != refs/tags/v1.5.0 ]]
HOOK
    chmod +x "$REMOTE/hooks/pre-receive" || return
    if cli release-publish git; then return 1; fi
    rm -- "$REMOTE/hooks/pre-receive" || return
    history_end git_denied
}

recovery_test_write_failure() {
    local bin="$ORACLE/failed-write-bin"
    export REAL_RECOVERY_CAT
    REAL_RECOVERY_CAT=$(type -P cat) || return
    mkdir -p "$bin" || return
    cat > "$bin/cat" <<'SH'
#!/usr/bin/env bash
case "${RECOVERY_FAILED_RECORD-}/${1-}" in
    attempted/*/.write.*/checkpoint|completion/*/.recovery.*/completion)
        printf 'fixture: report write failed\n' >&2
        exit 1 ;;
esac
exec "$REAL_RECOVERY_CAT" "$@"
SH
    chmod +x "$bin/cat" || return
    export PATH="$bin:$PATH"
}

exhaust_recovery_reruns() {
    local run=$1 attempt minute
    for attempt in {2..51}; do
        printf -v minute '2026-12-31T16:%02d' "$((attempt-2))"
        jq -c --argjson attempt "$attempt" --arg start "$minute:00Z" --arg end "$minute:10Z" \
            '. + {run_attempt:$attempt,run_started_at:$start,updated_at:$end}' \
            "$FIXTURE_API/attempt-$run-1" > "$FIXTURE_API/attempt-$run-$attempt" || return
        jq -c --argjson attempt "$attempt" --argjson job "$((110000+2*attempt))" \
            --arg start "$minute:00Z" --arg end "$minute:10Z" '
            .jobs |= map(select(.name|IN("publication_ready","release")) | .run_attempt=$attempt |
                if .name=="publication_ready" then
                    . + {id:$job,started_at:$start,completed_at:$end,
                        steps:[{name:"Resolve release readiness",number:1,status:"completed",
                            conclusion:"failure",started_at:$start,completed_at:$end}]}
                else .id=$job+1 end) | .total_count=(.jobs|length)
        ' "$FIXTURE_API/jobs-$run-1" > "$FIXTURE_API/jobs-$run-$attempt" || return
    done
    cp "$FIXTURE_API/attempt-$run-51" "$FIXTURE_API/run-$run" &&
        jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$run" > "$FIXTURE_API/list-$GITHUB_SHA"
}

recovery_fixture_clock() {
    export RECOVERY_FIXTURE_NOW=$1 REAL_RECOVERY_DATE
    REAL_RECOVERY_DATE=$(type -P date) || return
    mkdir -p "$ORACLE/bin" || return
    cat > "$ORACLE/bin/date" <<'SH'
#!/usr/bin/env bash
if [[ $# == 2 && $1 == -u && $2 == +%FT%TZ ]]; then
    printf '%s\n' "$RECOVERY_FIXTURE_NOW"
else
    exec "$REAL_RECOVERY_DATE" "$@"
fi
SH
    cat > "$ORACLE/bin/docker" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "${0##*/}" >> "$ORACLE/build-attempts"
exit 98
SH
    chmod +x "$ORACLE/bin/"{date,docker} || return
    local tool
    for tool in podman buildctl buildx buildah; do
        ln -s docker "$ORACLE/bin/$tool" || return
    done
    export PATH="$ORACLE/bin:$PATH" RELEASE_TEST_PATH="$ORACLE/bin:$RELEASE_TEST_PATH"
}

recovery_reviewed_identity() {
    local bundle=$1 arch id digest
    jq -e --arg sha "$B" '
        .event.after==$sha and .version=="v1.5.1" and .run_id==101 and
        .attempt==null and .job_id==null and .admission==null
    ' "$bundle" >/dev/null || return
    for arch in amd64 arm64; do
        id=10101
        if [[ $arch == arm64 ]]; then id=10102; fi
        digest=$(inventory_fixture_digest "$FIXTURE_API/zip-$id") || return
        jq -e --arg arch "$arch" --argjson id "$id" --arg digest "$digest" '
            .producers[$arch] | .attempt==1 and .job_id==$id and .id==$id and .digest==$digest
        ' "$bundle" >/dev/null || return
        jq -e --arg arch "$arch" --slurpfile original "$FIXTURE_API/source-$id" '
            .records[$arch]==$original[0].records
        ' "$bundle" >/dev/null || return
    done
    jq -ceS '{version,event,run_id,run_number,oid:.tag.oid,digests:.identity.digests}' \
        "$bundle" > "$ORACLE/reviewed-identity"
}

recovery_published_identity() {
    local version oid edition package file digest
    read -r version oid < <(jq -r '[.version,.oid]|@tsv' "$ORACLE/reviewed-identity")
    [[ $("$REAL_GIT" --git-dir="$REMOTE" rev-parse "refs/tags/$version") == "$oid" &&
        $("$REAL_GIT" --git-dir="$REMOTE" rev-parse "refs/tags/$version^{}") == "$B" ]] || return 1
    for edition in base opencode1 opencode2; do
        package=devcontainer
        if [[ $edition != base ]]; then package+=-$edition; fi
        file="$REG/repos/$package/$version"
        digest=$(inventory_fixture_digest "$file") || return
        jq -e --arg edition "$edition" --arg digest "$digest" '.digests[$edition]==$digest' \
            "$ORACLE/reviewed-identity" >/dev/null || return
    done
    "$REAL_GIT" --git-dir="$REMOTE" cat-file tag "$oid" | sed -n '6p' |
        jq -e --slurpfile reviewed "$ORACLE/reviewed-identity" '
            .==($reviewed[0] | {before:.event.before,after:.event.after,
                run_id:(.run_id|tostring),run_number:(.run_number|tostring),digests})
        ' >/dev/null || return
    test ! -e "$ORACLE/historical-code-executed" && test ! -s "$ORACLE/build-attempts"
}

authorize_fixture() {
    local pin=$1 id=$2 file="$ARCHIVE/$2/manifest.json" path sha sum
    approved_sha=$(<"$pin")
    sum=$(sha256sum < "$file") || return
    [[ $approved_sha == "${sum%% *}" ]] || return 1
    while IFS=$'\t' read -r path sha; do
        sum=$(sha256sum < "$ARCHIVE/$id/$path") || return
        [[ $sha == "${sum%% *}" ]] || return 1
    done < <(jq -r '.files[] | [.path,.sha256] | @tsv' "$file")
    export APPROVAL="$BATS_TEST_TMPDIR/owner-approval"
    export RELEASE_GIT_TOKEN=fixture-git-write RELEASE_REGISTRY_READ_TOKEN=fixture-token
    printf 'resume %s %s %s; main pushes and retries paused\n' \
        "$(jq -er .run_id "$file")" "$id" "$approved_sha" > "$APPROVAL"
}

fixture_cancel_frozen_writer() {
    local run=$GITHUB_RUN_ID attempt=$GITHUB_RUN_ATTEMPT
    local suffix=$((attempt * 10))
    # The archive was uploaded and bound before the runner was cancelled.
    # Preserve the actual artifact and binding created by verify_prepared_upload.
    # shellcheck disable=SC2016
    artifact_edit "jobs-$run-$attempt" --argjson base "$suffix" '
        (.jobs[]|select(.name=="release")) |=
        (. + {status:"completed",conclusion:"cancelled",steps:
            (["Admit publication","Freeze release","Upload release","Bind release",
              "armed"] + [range(1;15)|"registry-\(if .<10 then "0" else "" end)\(.)"] + ["git-final"] |
             to_entries | map({name:.value,number:($base+10+.key),status:"completed",
                conclusion:(if .key<4 then "success" else "skipped" end)}))})' || return
    local path
    for path in "run-$run" "attempt-$run-$attempt"; do
        artifact_edit "$path" '.status="completed" | .conclusion="cancelled"' || return
    done
    jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$run" > "$FIXTURE_API/list-$GITHUB_SHA"
}

publication_activation() {
    fixture_run "$activation_before" 71 6 1 completed || return
    fixture_job 71 1 710 release success || return
    artifact_edit "run-71" '.conclusion="success"' || return
    artifact_edit "attempt-71-1" '.conclusion="success"' || return
    jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-71" > "$FIXTURE_API/list-$activation_before" || return
    fixture_running_readiness || return
    cli release-prepare ready || return
    export READY_ACTION ADMISSION_B64 ADMISSION_SHA256
    READY_ACTION=$(sed -n 's/^action=//p' "$GITHUB_OUTPUT")
    ADMISSION_B64=$(sed -n 's/^admission_b64=//p' "$GITHUB_OUTPUT")
    ADMISSION_SHA256=$(sed -n 's/^admission_sha256=//p' "$GITHUB_OUTPUT")
    cp -- "$GITHUB_OUTPUT" "$FIXTURE_API/ready-outputs-$GITHUB_RUN_ID-2" || return
    fixture_job "$GITHUB_RUN_ID" 2 832 release success || return
    artifact_edit "jobs-$GITHUB_RUN_ID-2" '
        (.jobs[]|select(.name=="publication_ready")) |= . + {status:"completed",conclusion:"success"} |
        (.jobs[]|select(.name=="release")) |= . + {status:"in_progress",conclusion:null,steps:[]}' || return
    prepare_writer_clock 2 '2026-12-30T16:00:00Z' || return
    cli release-prepare ready && cli release-prepare admit && cli release-prepare freeze || return
    verify_prepared_upload || return
    export ARTIFACT_ID=901 ARTIFACT_DIGEST
    ARTIFACT_DIGEST=$(inventory_fixture_digest "$FIXTURE_API/zip-901") || return
    fixture_live_binding release 832 13 || return
    : > "$REG/manifest.writes"
}

fixture_end_publication() {
    local n=$1 fault=$2 run=$GITHUB_RUN_ID attempt=$GITHUB_RUN_ATTEMPT writer=832
    local path receipt=skipped id=902 suffix=$((attempt * 10))
    if [[ $fault != delay ]]; then
        cli release-publish outcome || return
        artifact_zip outcome "$attempt" "$writer" "$id" || return
        cp "$D/outcome.json" "$FIXTURE_API/source-$id" || return
        artifact_reseal outcome "$id" "$writer" "$((suffix+28))" || return
        mv "$FIXTURE_API/log-$writer-$((suffix+28))" "$FIXTURE_API/log-$writer-$((suffix+65))" || return
        receipt=success
    fi
    # Install exactly the Actions observables; the next runner never sees
    # the previous workspace, progress, or transport trace.
    # shellcheck disable=SC2016
    artifact_edit "jobs-$run-$attempt" --argjson n "$n" --arg receipt "$receipt" --argjson base "$suffix" '
        def step($number;$conclusion): {name:.,number:($base+$number),status:"completed",$conclusion};
        (.jobs[]|select(.name=="release")) |=
        (. + {status:"completed",conclusion:"failure",steps:(
            [("Admit publication"|step(10;"success")),("Freeze release"|step(11;"success")),
             ("Upload release"|step(12;"success")),("Bind release"|step(13;"success")),("armed"|step(20;"success"))] +
            [range(1;16) as $i | (if $i==15 then "git-final" else "registry-\(if $i<10 then "0" else "" end)\($i)" end) |
                step($i+30; if $i<$n then "success" elif $i==$n then "failure" else "skipped" end)] +
            [("Collect outcome"|step(60;$receipt)),("Upload outcome"|step(62;$receipt)),("Bind outcome"|step(65;$receipt))]
        )})' || return
    fixture_clock "$run" "$attempt" '2026-12-30T16:00:00Z' '2026-12-30T16:01:00Z' || return
    for path in "run-$run" "attempt-$run-$attempt"; do
        artifact_edit "$path" '.status="completed" | .conclusion="failure"' || return
    done
    jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$run" > "$FIXTURE_API/list-$GITHUB_SHA"
}

publish_until() {
    local target=$1 fault=$2 n ref code=0
    cli release-publish arm || return
    if [[ $target == git ]]; then
        target=15
        export GIT_LOSE_REPLY=true
    else
        ref=$(jq -er --argjson n "$target" '.targets.registry[$n-1].ref' "$D/release.json") || return
        case $fault in
            reject) export REJECT_PUT=$ref ;;
            delay) export DELAY_PUT=$ref ;;
            lost) export LOSE_REPLY=$ref ;;
            denied_read) export DENY=$ref ;;
        esac
    fi
    for ((n=1;n<=target;n++)); do
        if [[ $n == 15 ]]; then cli release-publish git || code=$?
        else cli release-publish write "$n" || code=$?; fi
        if ((code!=0)); then break; fi
    done
    [[ $code != 0 && $n == "$target" ]] || return 1
    fixture_end_publication "$n" "$fault" || return
    return "$code"
}

fresh_runner() {
    local old=$BATS_TEST_TMPDIR run=${1:-$GITHUB_RUN_ID}
    cp "$GITHUB_EVENT_PATH" "$FIXTURE_API/event-$GITHUB_RUN_ID" || return
    printf '%s\n' "$RELEASE_ACTIVATION" > "$FIXTURE_API/activation"
    cd "$REPO_ROOT" || return
    export PATH="$RELEASE_TEST_PATH"
    unset HOME XDG_CONFIG_HOME GH_CONFIG_DIR GITHUB_EVENT_PATH GITHUB_STEP_SUMMARY GITHUB_OUTPUT
    unset READY_ACTION ADMISSION_B64 ADMISSION_SHA256 ARTIFACT_ID ARTIFACT_DIGEST BIND_OUTCOME BINDING GH_TOKEN
    unset DELAY_PUT REJECT_PUT LOSE_REPLY GIT_LOSE_REPLY DENY D CI_SCRIPTS OUT layout
    # Remove the runner; GitHub API and bare Git, and registry data are
    # emulated services at separate paths. Regenerate the local adapters.
    [[ $old == "$RELEASE_TEST_ROOT"/case.* ]] || return 1
    rm -rf -- "${old:?}/repo" "${old:?}/home" "${old:?}/evidence" "${old:?}/workflow"
    rm -f -- "$old/event" "$old/request" "$old/cli" "$old/gh" "$old/git-transports"
    export HOME="$old/home" D="$old/evidence" CI_SCRIPTS="$old/repo/scripts/ci"
    export XDG_CONFIG_HOME="$HOME/.config" GH_CONFIG_DIR="$HOME/gh" GIT_CONFIG_NOSYSTEM=1
    export GH_TOKEN=fixture-token GITHUB_ACTOR=fixture
    export GITHUB_EVENT_PATH="$old/event"
    cp "$FIXTURE_API/event-$run" "$GITHUB_EVENT_PATH" || return
    GITHUB_RUN_ID=$run
    GITHUB_RUN_NUMBER=$(jq -er .run_number "$FIXTURE_API/run-$run") || return
    RELEASE_ACTIVATION=$(<"$FIXTURE_API/activation")
    GITHUB_SHA=$(jq -r .after "$GITHUB_EVENT_PATH") || return
    GITHUB_RUN_ATTEMPT=$(jq -r .run_attempt "$FIXTURE_API/run-$run") || return
    mkdir -p "$HOME/bin" "$D" || return
    jq '{event:"push",repository:.repository.full_name,ref,before,after,created,deleted,forced}' \
        "$GITHUB_EVENT_PATH" > "$D/push-event" || return
    env GIT_ALLOW_PROTOCOL=file "$REAL_GIT" clone -q --no-local "$REMOTE" "$old/repo" || return
    cd "$old/repo" || return
    "$REAL_GIT" checkout -q --detach "$GITHUB_SHA" || return
    "$REAL_GIT" remote set-url origin https://github.com/cwimmer/devcontainer.git || return
    mkdir -p "$CI_SCRIPTS" || return
    cp "$REPO_ROOT/scripts/validate-commit-message.sh" scripts/ || return
    cp "$REPO_ROOT"/scripts/ci/*.{sh,jq} "$CI_SCRIPTS" || return
    local root
    root=$("$REAL_GIT" rev-list --max-parents=0 HEAD) || return
    sed -i "s/8decb626a8cf06bd7b9b1b84159ac0bc262ae687/$root/" "$CI_SCRIPTS/push-range.sh"
    fixture_authority || return
    cp "$REPO_ROOT/tests/test_helper/release-gh.bash" "$HOME/bin/gh" || return
    chmod +x "$HOME/bin/gh" || return
    release_git_adapter "$HOME/bin" || return
    ln -s "$HOME/bin/gh" "$HOME/bin/curl" || return
    ln -s "$REAL_SVU" "$HOME/bin/svu" || return
    ln -s "$REAL_GO" "$HOME/bin/go" || return
    export PATH="$REG/bin:$HOME/bin:$PATH"
}

retry_run() {
    local run=$GITHUB_RUN_ID attempt=3 job=852 action artifact=903
    export GITHUB_RUN_ATTEMPT=$attempt GITHUB_OUTPUT="$D/retry-ready-outputs"
    artifact_edit "run-$run" '.run_attempt=3 | .status="in_progress" | .conclusion=null' || return
    cp "$FIXTURE_API/run-$run" "$FIXTURE_API/attempt-$run-3" || return
    jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$run" > "$FIXTURE_API/list-$GITHUB_SHA" || return
    jq '.jobs |= map(select(.name=="source") | . + {run_attempt:3,id:848,started_at:null,completed_at:null}) |
        .total_count=(.jobs|length)' "$FIXTURE_API/jobs-$run-2" > "$FIXTURE_API/jobs-$run-3" || return
    fixture_job "$run" "$attempt" 851 publication_ready success || return
    artifact_edit "jobs-$run-3" '
        (.jobs[]|select(.name=="publication_ready")) |= . + {status:"in_progress",conclusion:null}' || return
    cli release-prepare ready || return
    action=$(jq -r .action "$D/decision.json") || return
    if [[ $action == replay ]]; then
        cli release-publish report
        return
    fi
    [[ $action == resume ]] || return 1
    export READY_ACTION ADMISSION_B64 ADMISSION_SHA256
    READY_ACTION=$(sed -n 's/^action=//p' "$GITHUB_OUTPUT")
    ADMISSION_B64=$(sed -n 's/^admission_b64=//p' "$GITHUB_OUTPUT")
    ADMISSION_SHA256=$(sed -n 's/^admission_sha256=//p' "$GITHUB_OUTPUT")
    fixture_job "$run" "$attempt" "$job" release success || return
    artifact_edit "jobs-$run-3" '
        (.jobs[]|select(.name=="publication_ready")) |= . + {status:"completed",conclusion:"success"} |
        (.jobs[]|select(.name=="release")) |= . + {status:"in_progress",conclusion:null,steps:[]}' || return
    cli release-prepare ready && cli release-prepare admit && cli release-prepare resume || return
    artifact_zip resume "$attempt" "$job" "$artifact" || return
    cp "$D/resume.json" "$FIXTURE_API/source-$artifact" || return
    artifact_reseal resume "$artifact" "$job" "$((attempt*10+19))" || return
    export ARTIFACT_ID=$artifact ARTIFACT_DIGEST
    ARTIFACT_DIGEST=$(inventory_fixture_digest "$FIXTURE_API/zip-$artifact") || return
    fixture_live_binding resume "$job" 19 || return
    cli release-publish arm || return
    local n
    for n in {1..14}; do cli release-publish write "$n" || return; done
    cli release-publish git
}

retry_completed_publisher() {
    local run=$GITHUB_RUN_ID
    export GITHUB_RUN_ATTEMPT=3 GITHUB_OUTPUT="$D/retry-admit-outputs"
    export READY_ACTION ADMISSION_B64 ADMISSION_SHA256
    local retained="$FIXTURE_API/ready-outputs-$run-2"
    READY_ACTION=$(sed -n 's/^action=//p' "$retained")
    ADMISSION_B64=$(sed -n 's/^admission_b64=//p' "$retained")
    ADMISSION_SHA256=$(sed -n 's/^admission_sha256=//p' "$retained")
    artifact_edit "run-$run" '.run_attempt=3 | .status="in_progress" | .conclusion=null' || return
    cp "$FIXTURE_API/run-$run" "$FIXTURE_API/attempt-$run-3" || return
    jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$run" > "$FIXTURE_API/list-$GITHUB_SHA" || return
    jq '.jobs |= map(select(.name=="release") | . + {run_attempt:3,id:852,started_at:null,completed_at:null,
               status:"in_progress",conclusion:null,steps:[]}) | .total_count=(.jobs|length)' \
        "$FIXTURE_API/jobs-$run-2" > "$FIXTURE_API/jobs-$run-3" || return
    cli release-prepare ready && cli release-prepare admit
}

# Historical pushes use 91 (seed), 92 (minor A), 93 (patch B). IDs for
# jobs and archives are unique across runs, including publisher-only retries.
history_push() {
    local run=$1 bump=$2 arch number=$(($1-82)) timestamp
    git config user.name Fixture && git config user.email fixture@example.invalid || return
    push_batch "$bump" || return
    if [[ ${RECOVERY_HISTORICAL-} == true ]]; then
        mkdir -p scripts/ci .github/workflows || return
        # shellcheck disable=SC2016
        printf '%s\n' 'touch "$ORACLE/historical-code-executed"; exit 93' > scripts/ci/version-preview.sh
        printf '%s\n' 'name: Historical workflow' > .github/workflows/image-build.yaml
        "$REAL_GIT" add scripts/ci/version-preview.sh .github/workflows/image-build.yaml || return
        "$REAL_GIT" commit --amend --no-edit -q || return
        after=$("$REAL_GIT" rev-parse HEAD) || return
    fi
    GIT_ALLOW_PROTOCOL='file' "$REAL_GIT" push -q "$REMOTE" "$after:refs/heads/main" || return
    printf -v timestamp '2026-12-30T15:%02d:%02dZ' "$((53 + (run>=100)))" "$((run%10))"
    fixture_activity "$((1000+run))" "$before" "$after" "$timestamp" |
        jq -cs --slurpfile old "$FIXTURE_API/activity-first" '.+$old[0]' > "$D/activity" || return
    mv "$D/activity" "$FIXTURE_API/activity-first" || return
    fixture_run "$after" "$run" "$number" 1 in_progress || return
    jq --arg before "$before" --arg after "$after" '.+{$before,$after}' \
        "$GITHUB_EVENT_PATH" > "$FIXTURE_API/event-$run" || return
    printf '%s\n' '{"total_count":0,"artifacts":[]}' > "$FIXTURE_API/artifacts-$run"
    artifact_edit "jobs-$run-1" '.jobs[0].name="source"' || return
    (
        export GITHUB_RUN_ID=$run GITHUB_RUN_NUMBER=$number
        jq '{event:"push",repository:.repository.full_name,ref,before,after,created,deleted,forced}' \
            "$FIXTURE_API/event-$run" > "$D/push-event" || exit
        local id=$((run*100))
        for arch in amd64 arm64; do
            id=$((id+1))
            artifact_job native "$run" 1 "$id" success "$arch" || exit
            artifact_zip native 1 "$id" "$id" "$arch" || exit
            # shellcheck disable=SC2016
            artifact_edit "source-$id" '. as $p | .records |= map(. + {sha:$p.event.after,
                run_id:($p.run_id|tostring),run_number:($p.run_number|tostring)})' || exit
            artifact_reseal native "$id" "$id" 23 || exit
        done
        fixture_job "$run" 1 "${run}03" build success
    )
}

history_begin() {
    local run=$1 minute=$2 mode=${3:-gate} try
    if [[ $mode != first ]]; then
        artifact_edit "run-$run" '.run_attempt+=1 | .status="in_progress" | .conclusion=null' || return
        try=$(jq -er .run_attempt "$FIXTURE_API/run-$run") || return
        cp "$FIXTURE_API/run-$run" "$FIXTURE_API/attempt-$run-$try" || return
        jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$run" > "$FIXTURE_API/list-$(jq -r .head_sha "$FIXTURE_API/run-$run")" || return
        jq --argjson try "$try" '.jobs=[.jobs[0] | .run_attempt=$try] | .total_count=1' \
            "$FIXTURE_API/jobs-$run-1" > "$FIXTURE_API/jobs-$run-$try" || return
    fi
    fresh_runner "$run" || return
    try=$GITHUB_RUN_ATTEMPT
    history_job=$((run%1000000*100+try*10))
    history_time="2026-12-30T16:$minute"
    export GITHUB_OUTPUT="$D/outputs"
    if [[ $mode == retained ]]; then return 0; fi
    fixture_job "$run" "$try" "$((history_job+1))" publication_ready success || return
    artifact_edit "jobs-$run-$try" '.jobs |= map(select(.run_attempt==1 or .name!="source")) |
        .total_count=(.jobs|length) | .jobs[-1]+={status:"in_progress",conclusion:null}' || return
    fixture_clock "$run" "$try" "$history_time:00Z" "$history_time:10Z"
}

history_start() {
    history_begin "$@" || return
    if [[ ${3-} == retained ]]; then
        history_writer "$4"
        return
    fi
    cli release-prepare ready || return
    cp "$GITHUB_OUTPUT" "$FIXTURE_API/ready-outputs-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
}

history_begin_writer() {
    local run=$GITHUB_RUN_ID try=$GITHUB_RUN_ATTEMPT
    local outputs="$FIXTURE_API/ready-outputs-$run-${1:-$try}"
    fresh_runner || return
    export GITHUB_OUTPUT="$D/writer-outputs"
    export READY_ACTION ADMISSION_B64 ADMISSION_SHA256
    READY_ACTION=$(sed -n 's/^action=//p' "$outputs")
    ADMISSION_B64=$(sed -n 's/^admission_b64=//p' "$outputs")
    ADMISSION_SHA256=$(sed -n 's/^admission_sha256=//p' "$outputs")
    fixture_job "$run" "$try" "$history_job" release success || return
    artifact_edit "jobs-$run-$try" '.jobs |= map(select(.run_attempt==1 or .name!="source")) |
        .total_count=(.jobs|length) |
        (.jobs[]|select(.name=="publication_ready")) += {status:"completed",conclusion:"success"} |
        .jobs[-1]+={status:"in_progress",conclusion:null,steps:[]}' || return
    fixture_clock "$run" "$try" "$history_time:00Z" "$history_time:15Z"
}

history_writer() {
    history_begin_writer "$@" || return
    cli release-prepare ready && cli release-prepare admit
}

history_upload() {
    local kind=release try=$GITHUB_RUN_ATTEMPT bind=13
    if [[ $(jq -r .operation "$D/admitted.json") == resume ]]; then
        kind=resume bind=19
        cli release-prepare resume || return
    else
        cli release-prepare freeze || return
    fi
    export ARTIFACT_ID=$history_job ARTIFACT_DIGEST
    artifact_zip "$kind" "$try" "$history_job" "$ARTIFACT_ID" || return
    cp "$D/$kind.json" "$FIXTURE_API/source-$ARTIFACT_ID" || return
    artifact_reseal "$kind" "$ARTIFACT_ID" "$history_job" "$((try*10+bind))" || return
    ARTIFACT_DIGEST=$(inventory_fixture_digest "$FIXTURE_API/zip-$ARTIFACT_ID") || return
    cli release-artifacts verify "$kind-$GITHUB_RUN_ID-$try" "$ARTIFACT_ID" "$ARTIFACT_DIGEST" || return
    fixture_live_binding "$kind" "$history_job" "$bind"
}

fixture_live_binding() {
    local kind=$1 job=$2 bind=$3 try=$GITHUB_RUN_ATTEMPT outputs="$D/fixture-bind-outputs"
    : > "$outputs"
    GITHUB_OUTPUT="$outputs" bash "$CI_SCRIPTS/release-artifacts.sh" bind "$kind" \
        > "$FIXTURE_API/log-$job-$((try*10+bind))" || return
    export BIND_OUTCOME=success BINDING
    BINDING=$(sed -n 's/^binding=//p' "$outputs")
    [[ -n $BINDING ]] || return 1
    # shellcheck disable=SC2016
    artifact_edit "jobs-$GITHUB_RUN_ID-$try" --arg kind "$kind" --argjson n "$((try*10+bind))" '
        (.jobs[]|select(.name=="release")).steps = (
            ["Admit publication",(if $kind=="release" then "Freeze release" else "Prepare resume" end),
             "Upload "+$kind,"Bind "+$kind] | to_entries |
            map({name:.value,number:($n-([(if $kind=="release" then 7 else 13 end),5,3,0][.key])),
                status:"completed",conclusion:"success"}))'
}

history_end() {
    local stage=$1 run=$GITHUB_RUN_ID try=$GITHUB_RUN_ATTEMPT path conclusion=failure
    case $stage in
        complete*|included) conclusion=success ;;
        cancel*) conclusion=cancelled ;;
    esac
    # shellcheck disable=SC2016
    artifact_edit "jobs-$run-$try" --arg stage "$stage" --arg conclusion "$conclusion" \
        --argjson base "$((try*10))" '
        def step($n;$result): {name:.,number:($base+$n),status:"completed",conclusion:$result};
        def chain($kind;$producer;$n):
            (if $stage=="denied" or $kind!=(if $stage|endswith("_resume") then "resume" else "release" end)
             then "skipped" else "success" end) as $result |
            [($producer|step($n;$result)),("Upload "+$kind|step($n+2;$result)),("Bind "+$kind|step($n+5;$result))];
        (.jobs[]|select(.name=="publication_ready")) += {status:"completed",
            conclusion:(if $stage=="blocked" then "failure" else "success" end)} |
        (.jobs[]|select(.name=="release")) += {status:"completed",$conclusion,steps:(
            [("Admit publication"|step(6;if $stage=="denied" then "failure" else "success" end))] +
            chain("release";"Freeze release";8) + chain("resume";"Prepare resume";14) +
            [("armed"|step(20;if $stage|IN("cancel","cancel_resume","denied") then "skipped" else "success" end))] +
            [range(1;16) as $i | (if $i==15 then "git-final" else "registry-\(if $i<10 then "0" else "" end)\($i)" end) |
                step(30+$i;if ($stage|startswith("complete")) or ($stage=="git_denied" and $i<15) then "success"
                    elif $stage=="git_denied" and $i==15 then "failure"
                    elif $stage=="partial" and $i==1 then "success"
                    elif $stage=="started" and $i==1 then "failure" else "skipped" end)] +
            [("Collect outcome"|step(60;"skipped")),("Upload outcome"|step(62;"skipped")),("Bind outcome"|step(65;"skipped"))]
        )}' || return
    fixture_clock "$run" "$try" "$history_time:00Z" "$history_time:50Z" || return
    for path in "run-$run" "attempt-$run-$try"; do
        # shellcheck disable=SC2016
        artifact_edit "$path" --arg conclusion "$conclusion" '.status="completed" | .conclusion=$conclusion' || return
    done
    jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$run" > "$FIXTURE_API/list-$GITHUB_SHA"
}

history_seed_tags() {
    local edition ref path
    while read -r edition ref; do
        path=${ref##*/}
        cp "$D/prepared/$edition" "$REG/repos/${path/:/\/}" || return
    done < <(jq -r '.targets.registry[]|[.edition,.ref]|@tsv' "$D/release.json")
    ref=$(jq -er .targets.git.ref "$D/release.json") || return
    git update-ref "$ref" "$(git mktag < "$D/prepared/tag")" &&
        git push https://github.com/cwimmer/devcontainer.git "$ref" && history_end complete
}

history_seed_142() {
    artifact_setup
    scenario activate_major || return
    publication_activation || return
    history_time=2026-12-30T16:00
    history_seed_tags || return
    history_push 91 minor || return
    history_start 91 01 first || return
    history_writer || return
    # Compact the intervening historical versions into one seeded baseline.
    sed -i 's/v1\.1\.0/v1.4.2/g' "$D"/{decision,result}.json || return
    fixture_prepare_admission 9111 || return
    history_upload && history_seed_tags
}

history_142() {
    history_seed_142 || return
    history_push 92 minor || return
    A=$after
    history_start 92 02 first || return
    history_writer && history_upload
}

successor_ready() {
    history_push 93 patch || return
    B=$after
    history_start 93 03 first
}

history_finish() {
    local n
    cli release-publish arm || return
    for n in {1..14}; do cli release-publish write "$n" || return; done
    cli release-publish git || return
    if [[ -f $D/resume.json ]]; then history_end complete_resume; else history_end complete; fi
}

# Branch the same authenticated service history at A. Every observation is
# made by a newly cloned B runner; no decisions or progress survive.
history_fault() {
    local fault=$1 job=jobs-92-1 path GITHUB_RUN_ID=92
    case $fault in
        missing_first|truncated_tail)
            local step=registry-01
            if [[ $fault == truncated_tail ]]; then step=git-final; fi
            # shellcheck disable=SC2016
            artifact_edit "$job" --arg name "$step" '(.jobs[].steps)|=map(select(.name!=$name))' ;;
        started_first)
            artifact_edit "$job" '(.jobs[].steps[]|select(.name=="armed")).conclusion="success" |
                (.jobs[].steps[]|select(.name=="registry-01")).conclusion="cancelled"' ;;
        missing_release_binding) rm "$FIXTURE_API/log-9210-23" ;;
        unexplained_alias) cp "$REG/repos/devcontainer/v1.0.0" "$REG/repos/devcontainer/latest" ;;
        active_writer)
            artifact_edit "$job" '(.jobs[]|select(.name=="release"))+={status:"in_progress",conclusion:null,completed_at:null}' || return
            for path in run-92 attempt-92-1; do
                artifact_edit "$path" '.status="in_progress"|.conclusion=null' || return
            done
            jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-92" > "$FIXTURE_API/list-$A" ;;
        denied|blocked_predecessor)
            artifact_edit artifacts-92 '.artifacts|=map(select(.id!=9210))|.total_count=2' || return
            if [[ $fault == denied ]]; then
                artifact_edit "$job" '(.jobs[]|select(.name=="release")|.steps) |= map(
                    .conclusion=(if .name=="Admit publication" then "failure" else "skipped" end))'
            else
                artifact_edit "$job" '(.jobs[]|select(.name=="publication_ready")).conclusion="failure" |
                    (.jobs[]|select(.name=="release"))+={conclusion:"skipped",steps:[]}'
            fi ;;
        missing_upload) rm "$FIXTURE_API/zip-9212" ;;
        forged_receipt)
            artifact_edit source-9212 '.request.response_sha256=("0"*64)' &&
                artifact_reseal outcome 9212 9210 75 ;;
        contradictory_receipt)
            artifact_edit "$job" '(.jobs[].steps[]|select(.name=="armed" or .name=="registry-01")).conclusion="skipped"' ;;
        authority|collision|stale|cancelled_before_send|blocked_predecessor_receipt)
            # shellcheck disable=SC2016
            artifact_edit source-9212 --arg reason "${fault%_receipt}" '.request=null | .reason=$reason' &&
                artifact_reseal outcome 9212 9210 75 ;;
        armed_*)
            # shellcheck disable=SC2016
            artifact_edit source-9212 --arg reason "${fault#armed_}" '.request=null | .reason=$reason | .phase="preflight"' &&
                artifact_reseal outcome 9212 9210 75 &&
                artifact_edit "$job" '(.jobs[].steps[]|select(.name=="registry-01" or .name=="armed")).conclusion="skipped"' ;;
        *) return 1 ;;
    esac
}

history_rejection() {
    local ref
    cli release-publish arm || return
    ref=$(jq -er '.targets.registry[0].ref' "$D/release.json") || return
    if REJECT_PUT=$ref cli release-publish write 1; then return 1; fi
    cli release-publish outcome || return
    jq -e '.reason=="definitive_rejection"' "$D/outcome.json" || return
    artifact_zip outcome 1 9210 9212 || return
    cp "$D/outcome.json" "$FIXTURE_API/source-9212" || return
    artifact_reseal outcome 9212 9210 38 || return
    mv "$FIXTURE_API/log-9210-38" "$FIXTURE_API/log-9210-75" || return
    history_end started || return
    artifact_edit jobs-92-1 '(.jobs[].steps[]|select(.name|endswith(" outcome"))).conclusion="success"'
}

# Execute only shell steps from the independently allowlisted workflow.
# GitHub supplies jobs, isolated runners, inputs, outputs, ZIPs, and logs;
# the fixture projects those observables onto the existing offline services.
workflow_fixture() {
    export ORACLE="$FIXTURE_API/workflow-oracle" WORKFLOW_JSON="$FIXTURE_API/workflow.json" GATES
    GATES=$WORKFLOW_JSON
    mkdir "$ORACLE" || return
    "$RELEASE_WORKFLOW_PARSER" . "$REPO_ROOT/.github/workflows/image-build.yaml" > "$WORKFLOW_JSON" &&
        workflow_check "$WORKFLOW_JSON" >/dev/null
}

workflow_guard() {
    local condition=$1 steps=$2 state=$3
    if [[ -z $condition ]]; then [[ $state == success ]]; return; fi
    condition=${condition:4:${#condition}-7}
    if [[ $condition != *'()'* && $state != success ]]; then return 1; fi
    # shellcheck disable=SC2016 # jq expands its own state.
    condition=${condition//'success()'/'($state=="success")'}
    condition=${condition//'always()'/true}
    condition=${condition//steps./.steps.}
    condition=${condition//\'/\"}
    condition=${condition//'&&'/and}
    condition=${condition//"||"/or}
    condition=$(sed -E 's/\.steps\.(registry-[0-9]+)/.steps["\1"]/g' <<< "$condition") || return
    jq -en --argjson steps "$steps" --arg state "$state" '{ $steps } | '"$condition" >/dev/null
}

workflow_value() {
    local value=${1:4:${#1}-7} steps=$2 alternatives
    case $value in
        github.token) printf 'fixture-token\n' ;;
        matrix.arch) printf '%s\n' "$NATIVE_ARCH" ;;
        needs.publication_ready.outputs.*)
            sed -n "s/^${value##*.}=//p" "$ready_outputs" ;;
        steps.*)
            alternatives=${value#*" && "}
            if [[ $alternatives != "$value" ]]; then
                if [[ $(jq -r '.admit.outputs.operation' <<< "$steps") == prepare ]]; then
                    value=${alternatives%%" || "*}
                    if [[ $(jq -r 'getpath($path|split(".")) // ""' --arg path "$value" <<< "{\"steps\":$steps}") == '' ]]; then
                        value=${alternatives##*" || "}
                    fi
                else
                    value=${alternatives##*" || "}
                fi
            fi
            jq -r 'getpath($path|split(".")) // ""' --arg path "$value" <<< "{\"steps\":$steps}" ;;
        *) return 2 ;;
    esac
}

# The upload action receives resolved Actions expressions.
# shellcheck disable=SC2016
workflow_upload() {
    local step=$1 id=$2 name path digest
    name=$(jq -er .with.name <<< "$step") || return
    path=$(jq -er .with.path <<< "$step") || return
    name=${name//'${{github.run_id}}'/$GITHUB_RUN_ID}
    name=${name//'${{github.run_attempt}}'/$GITHUB_RUN_ATTEMPT}
    name=${name//'${{matrix.arch}}'/${NATIVE_ARCH-}}
    name=${name//'${{ github.run_id }}'/$GITHUB_RUN_ID}
    name=${name//'${{ github.run_attempt }}'/$GITHUB_RUN_ATTEMPT}
    name=${name//'${{ matrix.arch }}'/${NATIVE_ARCH-}}
    path=${path//'${{ runner.temp }}'/$RUNNER_TEMP}
    [[ -f $path && ! -e $FIXTURE_API/zip-$id ]] || return 1
    cp "$path" "$FIXTURE_API/source-$id" || return
    "$ZIP_HELPER" "$FIXTURE_API/zip-$id" "${path##*/}" "$FIXTURE_API/source-$id" || return
    digest=$(inventory_fixture_digest "$FIXTURE_API/zip-$id") || return
    artifact_edit "artifacts-$GITHUB_RUN_ID" --argjson id "$id" --arg name "$name" --arg digest "$digest" \
        --argjson run "$GITHUB_RUN_ID" --arg sha "$GITHUB_SHA" '
        if any(.artifacts[]; .name==$name) then error("replaceable upload") else
            .artifacts += [{$id,$name,$digest,expired:false,
                workflow_run:{id:$run,repository_id:895132679,head_repository_id:895132679,
                    head_branch:"main",head_sha:$sha}}] | .total_count=(.artifacts|length)
        end' || return
    printf '%s\n' "$name $id $digest" >> "$ORACLE/uploads" || return
    printf 'artifact-id=%s\nartifact-digest=%s\n' "$id" "${digest#sha256:}" > "$GITHUB_OUTPUT"
}

workflow_steps() {
    local lane=$1 job_id=$2 start=$3 fault=${4-} step id name number code index condition value key
    local state=success outcome outputs='{}' observed='[]' response="$RUNNER_TEMP/step-outputs"
    local log ref
    local -a declared steps
    mapfile -t steps < <(jq -c --arg lane "$lane" '.jobs[$lane].steps[]' "$WORKFLOW_JSON")
    for index in "${!steps[@]}"; do
        step=${steps[index]}
        id=$(jq -r '.id // ""' <<< "$step") || return
        name=$(jq -r '.name // .uses // .run' <<< "$step") || return
        condition=$(jq -r '.if // ""' <<< "$step") || return
        number=$((index+2))
        log="$RUNNER_TEMP/step-log"
        if [[ $name == armed && $fault == cancel ]]; then state=cancelled; fi
        outcome=skipped
        : > "$response"
        if ((index < start)); then
            outcome=success
        elif [[ $state != cancelled ]] && workflow_guard "$condition" "$outputs" "$state"; then
            outcome=success code=0
            local -a step_env=(-u GH_TOKEN -u ARTIFACT_ID -u ARTIFACT_DIGEST -u BIND_OUTCOME -u BINDING)
            mapfile -t declared < <(jq -r '(.env // {}) | keys[]' <<< "$step")
            for key in "${declared[@]}"; do
                value=$(jq -er --arg key "$key" '.env[$key]' <<< "$step") || return
                value=$(workflow_value "$value" "$outputs") || return
                step_env+=("$key=$value")
            done
            local -a fault_env=()
            if [[ $name == registry-* && $fault == *:"${name#registry-}" ]]; then
                ref=$(jq -er --argjson n "$((10#${name#registry-}))" '.data.targets.registry[$n-1].ref' "$D/armed.json") || return
                fault_env+=("LOSE_REPLY=$ref")
            elif [[ $name == git-final && $fault == git ]]; then
                fault_env+=(GIT_LOSE_REPLY=true)
            fi
            if [[ $name == 'Upload '* ]]; then
                GITHUB_OUTPUT=$response workflow_upload "$step" "$((job_id*100+number))" || code=$?
            else
                jq -er .run <<< "$step" > "$RUNNER_TEMP/command" || return
                printf '%s\t%s\t%s\n' "$lane" "$job_id" "$name" >> "$ORACLE/commands"
                env "${step_env[@]}" "${fault_env[@]}" GITHUB_OUTPUT="$response" \
                    bash -e "$RUNNER_TEMP/command" > "$log" 2>&1 || code=$?
                cat "$log"
                if [[ $name == 'Bind '* ]]; then
                    cp "$log" "$FIXTURE_API/log-$job_id-$number" || return
                fi
            fi
            if ((code!=0)); then
                outcome=failure state=failure
                if [[ $name == registry-* && $fault == hard:* ]]; then state=cancelled; fi
            fi
            if [[ $name == 'Admit publication' && $outcome == success ]]; then
                jq -er .operation "$D/admitted.json" >> "$ORACLE/operations" || return
                if [[ -f $D/owner.json ]]; then
                    jq -c '{id,digest}' "$D/owner.json" > "$ORACLE/resume-owner" || return
                    jq -cS '.data.migration' "$D/owner.json" > "$ORACLE/resumed-snapshot" || return
                fi
            fi
            if [[ $name == armed && $outcome == success && ! -f $ORACLE/original-owner ]]; then
                jq -c '{id,digest}' "$D/armed.json" > "$ORACLE/original-owner" || return
                jq -cS '.data.migration' "$D/armed.json" > "$ORACLE/original-snapshot" || return
                jq -er '.data.targets.git.desired' "$D/armed.json" > "$ORACLE/planned-oid" || return
            fi
        fi
        outputs=$(jq -c --arg id "$id" --arg outcome "$outcome" --rawfile response "$response" '
            if $id=="" then . else .[$id]={$outcome,outputs:($response|split("\n") |
                map(select(length>0)|capture("^(?<key>[^=]+)=(?<value>.*)$"))|from_entries)} end
        ' <<< "$outputs") || return
        observed=$(jq -c --arg name "$name" --argjson number "$number" --arg conclusion "$outcome" \
            '. + [{$name,$number,status:"completed",$conclusion}]' <<< "$observed") || return
    done
    # shellcheck disable=SC2016
    artifact_edit "jobs-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT" --argjson job "$job_id" \
        --arg conclusion "$state" --argjson steps "$observed" '
        (.jobs[]|select(.id==$job)) += {status:"completed",$conclusion,$steps}' || return
    workflow_result=$state
    workflow_outputs=$outputs
}

workflow_runner() {
    export RUNNER_TEMP="$BATS_TEST_TMPDIR/workflow"
    mkdir -p "$RUNNER_TEMP"
}

workflow_terminal() {
    local state=$1 run=$GITHUB_RUN_ID try=$GITHUB_RUN_ATTEMPT
    fixture_clock "$run" "$try" "$history_time:15Z" "$history_time:50Z" || return
    local file
    for file in "run-$run" "attempt-$run-$try"; do
        # shellcheck disable=SC2016
        artifact_edit "$file" --arg conclusion "$state" '. + {status:"completed",$conclusion}' || return
    done
    jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$run" > "$FIXTURE_API/list-$GITHUB_SHA"
}

workflow_publisher() {
    local prerequisite=$1 fault=${2-} ready_outputs="$FIXTURE_API/ready-outputs-$GITHUB_RUN_ID-$1"
    history_begin_writer "$prerequisite" || return
    workflow_runner || return
    local action
    action=$(sed -n 's/^action=//p' "$ready_outputs") || return
    [[ $(gate release push refs/heads/main success success success false cwimmer/devcontainer success "$action") == true ]] || return 1
    cp "$ready_outputs" "$ORACLE/publisher-inputs-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT" || return
    export D="$RUNNER_TEMP/release"
    workflow_steps release "$history_job" 4 "$fault" || return
    workflow_terminal "$workflow_result" || return
    [[ $workflow_result == success ]]
}

run_push() {
    local label=$1 minute=$2 fault=${3-} run try mode=first gate_outputs
    run=$(<"$ORACLE/run-$label")
    if [[ $(jq -er .status "$FIXTURE_API/run-$run") == completed ]]; then mode=gate; fi
    if [[ -f $ORACLE/queued-$run ]]; then
        mv "$ORACLE/queued-$run" "$FIXTURE_API/jobs-$run-1" || return
        artifact_edit "run-$run" '.status="in_progress"' || return
        cp "$FIXTURE_API/run-$run" "$FIXTURE_API/attempt-$run-1" || return
        jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-$run" \
            > "$FIXTURE_API/list-$(jq -r .head_sha "$FIXTURE_API/run-$run")" || return
    fi
    history_begin "$run" "$minute" "$mode" || return
    try=$GITHUB_RUN_ATTEMPT
    workflow_runner || return
    export D="$RUNNER_TEMP/release"
    [[ $(gate publication_ready push refs/heads/main success success success false) == true ]] || return 1
    printf '%s\n' "$((history_job+1))" >> "$ORACLE/readiness-jobs"
    workflow_steps publication_ready "$((history_job+1))" 4 || return
    if [[ $workflow_result != success ]]; then
        workflow_terminal "$workflow_result" || return
        return 1
    fi
    gate_outputs="$FIXTURE_API/ready-outputs-$run-$try"
    jq -r '.ready.outputs | to_entries[] | "\(.key)=\(.value)"' <<< "$workflow_outputs" > "$gate_outputs" || return
    local action
    action=$(sed -n 's/^action=//p' "$gate_outputs")
    printf '%s\n' "$action" >> "$ORACLE/readiness-actions"
    cp "$D/facts.json" "$ORACLE/fresh-gate-facts.json" || return
    printf '%s\n' "$try" > "$ORACLE/readiness-attempt-$label"
    if [[ $action == replay || $action == included ]]; then
        workflow_terminal success
        return
    fi
    workflow_publisher "$try" "$fault"
}

retry_publisher() {
    local label=$1 minute=$2 run prerequisite
    run=$(<"$ORACLE/run-$label")
    prerequisite=$(<"$ORACLE/readiness-attempt-$label")
    history_begin "$run" "$minute" retained || return
    workflow_publisher "$prerequisite" "${3-}"
}

snapshot_mutations() {
    mutation_snapshot > "$ORACLE/mutations"
}

mutation_snapshot() {
    local path
    for path in "$ORACLE/git-sends" "$ORACLE/uploads" "$ORACLE/builds" "$REG/manifest.writes"; do
        if [[ -e $path ]]; then sha256sum "$path"; else printf 'absent %s\n' "$path"; fi
    done
}

assert_mutations_unchanged() {
    mutation_snapshot > "$ORACLE/observed-mutations" &&
        cmp "$ORACLE/mutations" "$ORACLE/observed-mutations"
}

workflow_activation() {
    artifact_setup
    scenario activate_major || return
    workflow_fixture || return
    fixture_run "$activation_before" 71 6 1 completed || return
    fixture_job 71 1 710 release success || return
    artifact_edit run-71 '.conclusion="success"' || return
    artifact_edit attempt-71-1 '.conclusion="success"' || return
    jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-71" > "$FIXTURE_API/list-$activation_before" || return
    artifact_edit "jobs-$GITHUB_RUN_ID-2" '.jobs |= map(select(.name|IN("publication_ready","release")|not)) |
        .total_count=(.jobs|length)' || return
    printf '%s\n' "$GITHUB_RUN_ID" > "$ORACLE/run-A"
    : > "$REG/manifest.writes"
}

workflow_native_arm() {
    local job=815 composite
    composite=$("$RELEASE_WORKFLOW_PARSER" . "$REPO_ROOT/.github/actions/native-image/action.yml") || return
    composite_check <(printf '%s\n' "$composite") >/dev/null || return
    workflow_runner || return
    export NATIVE_ARCH=arm64
    # OCI build results were staged by the seed; run the checked-in staging
    # step again on that real graph, then exercise all visible producer steps.
    cp -a "$REG/arm64" "$RUNNER_TEMP/native" || return
    jq -er '.jobs.trusted.steps[1].run' "$WORKFLOW_JSON" > "$RUNNER_TEMP/staging-check" || return
    bash -e "$RUNNER_TEMP/staging-check" || return
    jq -er '.runs.steps[]|select(.name=="Stage verified content without release tags")|.run' \
        <<< "$composite" > "$RUNNER_TEMP/staging" || return
    ARCH=$NATIVE_ARCH bash -e "$RUNNER_TEMP/staging" || return
    printf '%s\n' "$NATIVE_ARCH" >> "$ORACLE/builds"
    # shellcheck disable=SC2016
    artifact_edit "jobs-$GITHUB_RUN_ID-2" --argjson job "$job" '
        (.jobs[]|select(.id==$job)) += {status:"in_progress",conclusion:null}' || return
    artifact_edit "artifacts-$GITHUB_RUN_ID" '.artifacts|=map(select(.id!=202)) |
        .total_count=(.artifacts|length)' || return
    local D="$RUNNER_TEMP/native-artifact"
    export D
    workflow_steps trusted "$job" 3 || return
    [[ $workflow_result == success ]]
}

workflow_abc() {
    history_seed_142 || return
    workflow_fixture || return
    : > "$REG/manifest.writes"
    history_push 92 minor || return
    A=$after
    history_push 93 patch || return
    B=$after
    history_push 94 patch || return
    export C=$after
    printf '92\n' > "$ORACLE/run-A"
    printf '93\n' > "$ORACLE/run-B"
    printf '94\n' > "$ORACLE/run-C"
    local run
    for run in 92 93 94; do
        mv "$FIXTURE_API/jobs-$run-1" "$ORACLE/queued-$run" || return
        fixture_run "$(jq -er .head_sha "$FIXTURE_API/run-$run")" "$run" "$((run-82))" 1 queued || return
    done
    # BATS runs each push in a subshell that removes the previous checkout.
    # Keep the caller in a directory that survives those replacements.
    cd "$BATS_TEST_TMPDIR" || return
}
