#!/usr/bin/env bash
# Sourced release libraries run inside subshells with their own scratch.
# shellcheck disable=SC2016,SC2031
set +x
set -euo pipefail
umask 077
export LC_ALL=C GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1

git_credential=${RELEASE_GIT_TOKEN-}
registry_write_token=${RELEASE_REGISTRY_WRITE_TOKEN-}
unset RELEASE_GIT_TOKEN RELEASE_REGISTRY_WRITE_TOKEN

trusted=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
operation=${1-}
run_id=${3-}

fail() {
    printf 'Release recovery: %s (run %s)\n' "$1" "${run_id:-unknown}" >&2
    exit 2
}

[[ ${GITHUB_ACTIONS-} != true ]] || fail 'use the trusted local checkout'
[[ $run_id =~ ^[1-9][0-9]*$ && -d ${2-} ]] || fail 'expected private scratch and original run ID'
case "$operation/$#" in
    inspect/3|prepare/6|resume/6|replay/7) ;;
    *) fail 'usage: inspect D RUN_ID | prepare D RUN_ID ARCHIVE ID PIN | resume D RUN_ID ARCHIVE ID APPROVED_SHA256 | replay D RUN_ID ARCHIVE ID APPROVED_SHA256 COMPLETION_SHA256' ;;
esac

private_path() {
    local path=$1
    [[ $path == /* && $path == "$(realpath -ms -- "$path")" &&
        $path == "$(realpath -m -- "$path")" ]]
}

owner_private() {
    private_path "$1" && [[ -O $1 && $(stat -c %a -- "$1") =~ ^[0-7]00$ ]]
}

outside_scratch() {
    [[ $1 != "$trusted" && $1 != "$trusted/"* &&
        $1 != "$destination" && $1 != "$destination/"* ]]
}

hash_file() {
    local hash
    hash=$(sha256sum < "$1") || return
    printf '%s\n' "${hash%% *}"
}

hash_tools() (
    cd "$trusted"
    sha256sum scripts/validate-commit-message.sh scripts/ci/*.{sh,jq} | sha256sum | cut -d ' ' -f1
)

destination=$(cd -- "$2" && pwd -P)
if [[ $destination == "$trusted" || $destination == "$trusted/"* || -L $2 ]] || ! owner_private "$destination"; then
    fail 'scratch must be owner-controlled and outside the trusted checkout'
fi
scratch=$(mktemp -d -- "$destination/.recovery.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
origin=$scratch/origin.json
work=$scratch/state
mkdir -- "$work" "$scratch/repo"

config=${RELEASE_RECOVERY_CONFIG-}
if [[ ! -f $config ]] || ! owner_private "$config" || ! outside_scratch "$config"; then
    fail 'set RELEASE_RECOVERY_CONFIG to a separate private owner configuration file'
fi
export RELEASE_ACTIVATION RELEASE_TAG_POLICY_SHA256
RELEASE_ACTIVATION=$(jq -ces 'select(length==1) | .[0] |
    select(.repository=="cwimmer/devcontainer") | .activation' "$config") || fail 'invalid owner configuration'
RELEASE_TAG_POLICY_SHA256=$(jq -er '.tag_policy_sha256 | select(test("^[a-f0-9]{64}\\z"))' "$config") ||
    fail 'missing reviewed tag policy in owner configuration'

revision=$(git -C "$trusted" rev-parse --verify HEAD) || fail 'cannot identify trusted checkout'
tools=$(hash_tools) || fail 'cannot identify reviewed tooling'

# Initialize only metadata and fetched objects. Do not check out the
# historical tree, even to read a dependency or prepare a Git ref.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
unset GIT_GRAFT_FILE GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_INDEX_FILE
unset GITHUB_OUTPUT GITHUB_STEP_SUMMARY GITHUB_ENV GITHUB_PATH
unset RELEASE_RETAINED_PROOF
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0
export GIT_ALLOW_PROTOCOL=${GIT_ALLOW_PROTOCOL-https}
mkdir -p -- "$scratch/repo/scripts/ci"
cp -- "$trusted/scripts/validate-commit-message.sh" "$scratch/repo/scripts/"
cp -- "$trusted"/scripts/ci/*.{sh,jq} "$scratch/repo/scripts/ci/"
cd "$scratch/repo"
git init -q --template=
git config core.hooksPath /dev/null
scripts=$PWD/scripts/ci
(
    # shellcheck source=scripts/ci/release-evidence.sh
    source "$scripts/release-evidence.sh"
    recovery_run "$work" "$run_id"
) > "$origin"
cp -- "$origin" "$work/"

export GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main GITHUB_REPOSITORY=cwimmer/devcontainer
export GITHUB_WORKFLOW_REF=cwimmer/devcontainer/.github/workflows/image-build.yaml@refs/heads/main
export GITHUB_RUN_ID=$run_id GITHUB_RUN_NUMBER GITHUB_RUN_ATTEMPT GITHUB_SHA GITHUB_EVENT_PATH=$scratch/event.json
read -r GITHUB_RUN_NUMBER GITHUB_RUN_ATTEMPT GITHUB_SHA < <(
    jq -er '.run | [.run_number,.run_attempt,.head_sha]|@tsv' "$origin"
)
jq -c '.event | .repository={full_name:.repository}' "$origin" > "$GITHUB_EVENT_PATH"
remote=https://github.com/cwimmer/devcontainer.git
git fetch --no-tags --no-recurse-submodules --refmap= "$remote" refs/heads/main 'refs/tags/*:refs/tags/*'
git update-ref --no-deref HEAD "$GITHUB_SHA"

inspect_release() {
    bash "$scripts/release-prepare.sh" recovery "$work"
    action=$(jq -er .action "$work/decision.json")
    case $action in
        resume)
            cp -- "$work/owner.json" "$work/recovery-owner.json"
            bash "$scripts/release-publish.sh" recovery_targets "$work" > "$work/readback.json" ;;
        prepare)
            jq -c '{observations:(.registry|to_entries|map({ordinal:(.key+1),
                ref:.value.ref,observed:.value.prior,desired:.value.desired})),
                remaining:([.registry[] |select(.prior!=.desired)|.ref]+["git"])}' \
                "$work/targets.json" > "$work/readback.json" ;;
    esac
    local owner=/dev/null
    if [[ $action == resume ]]; then owner=$work/owner.json; fi
    jq -cSn --slurpfile origin "$origin" --slurpfile decision "$work/decision.json" \
        --slurpfile identity "$work/identity.json" --slurpfile owner "$owner" \
        --slurpfile rights "$work/rights.json" --slurpfile readback "$work/readback.json" \
        --slurpfile evidence "$work/evidence.json" \
        --arg trusted_revision "$revision" --arg tools_sha256 "$tools" --arg policy_sha256 "$RELEASE_TAG_POLICY_SHA256" '
        $decision[0] + $readback[0] + ($origin[0]|{event,activity}) +
        {$trusted_revision,$tools_sha256,$policy_sha256,baseline:$identity[0].prior_release,
         main:$evidence[0].head,
         digests:$identity[0].digests,targets:$identity[0].targets,tag_oid:$identity[0].targets.git.desired,
         original_bundle:($owner[0]|if .==null then null else {id,digest,attempt} end),
         required_authority:($rights[0]+{packages_write:($readback[0].remaining!=["git"])}),
         reruns_used:($origin[0].run.run_attempt-1),
         rerun_deadline:(try ($origin[0].run.created_at|fromdateiso8601+30*86400|todateiso8601) catch null)}
    ' > "$scratch/review"
}

manifest() (
    cd "$1"
    local path size
    [[ -z $(find . -mindepth 1 -type d -empty -print -quit) ]] || fail 'unexpected empty archive directory'
    find . -mindepth 1 ! -type d ! -path ./manifest.json -print0 | sort -z > "$scratch/files"
    while IFS= read -r -d '' path; do
        path=${path#./}
        [[ $path =~ ^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*$ && -f $path && ! -L $path &&
            $(stat -c %h -- "$path") == 1 ]] || fail "unsafe archive path $path"
        size=$(stat -c %s -- "$path")
        jq -cn --arg path "$path" --arg sha256 "$(hash_file "$path")" --argjson size "$size" \
            '{$path,$sha256,$size}'
    done < "$scratch/files" > "$scratch/file-rows"
    jq -cnS --arg archive_id "$id" --argjson run_id "$run_id" --slurpfile files "$scratch/file-rows" \
        '{schema:1,$archive_id,$run_id,$files}'
)

prepare_archive() {
    local proof name digest
    inspect_release
    if [[ $action == prepare ]]; then
        bash "$scripts/release-prepare.sh" freeze_recovery "$work" "$id"
    else
        proof=$(jq -er .proof "$work/owner.json")
        cp -- "$proof/release.json" "$work/release.json"
    fi
    mkdir -- "$archive" 2>/dev/null || [[ -d $archive ]] || fail 'cannot create archive directory'
    owner_private "$archive" || fail 'archive directory must be private'
    mkdir -- "$archive/$id" || fail 'archive ID is already in use'
    local save=$archive/$id
    mkdir -- "$save/artifacts"
    cp -- "$origin" "$work"/{evidence,inventory,classification,facts,release}.json "$save/"
    jq -cS --slurpfile release "$work/release.json" '. + {summary:$release[0].summary}' \
        "$scratch/review" > "$save/review.json"
    jq -cS 'map_values(map(if type=="object" then del(.archive,.proof) else . end))' \
        "$work/selection.json" > "$save/selection.json"
    while IFS=$'\t' read -r name proof; do
        [[ $name =~ ^[a-z0-9-]+$ && $proof == "$work"/verified-artifacts.*/"$name" ]] ||
            fail 'invalid artifact proof path'
        mkdir -- "$save/artifacts/$name"
        cp -- "$proof"/{archive.zip,metadata.json,binding.json,job.json} "$save/artifacts/$name/"
    done < <(jq -r '.producers[],.bundles[],.resumes[],.outcomes[] | [.name,.proof] | @tsv' "$work/selection.json")
    manifest "$save" > "$save/manifest.json"
    digest=$(hash_file "$save/manifest.json")
    (set -C; printf '%s\n' "$digest" > "$pin") || fail 'cannot write PIN exclusively'
    printf '%s\n' "$digest"
}

verify_manifest() {
    local directory=$1
    owner_private "$archive" && owner_private "$directory" &&
        [[ -f $directory/manifest.json && ! -L $directory/manifest.json &&
            $(stat -c %h -- "$directory/manifest.json") == 1 ]] ||
        fail 'manifest and its archive must be private regular files and directories'
    [[ $(hash_file "$directory/manifest.json") == "$approved" ]] ||
        fail 'manifest does not match the separately approved digest'
    manifest "$directory" > "$scratch/manifest"
    cmp -s "$scratch/manifest" "$directory/manifest.json" ||
        fail 'archive files, ID or original run do not match the manifest'
}

retained_source() (
    local directory=$1 approved=$2 id archive
    if [[ ! $approved =~ ^[a-f0-9]{64}$ ]] || ! private_path "$directory" || ! outside_scratch "$directory"; then
        fail 'invalid independent archive reference'
    fi
    archive=$(dirname -- "$directory")
    id=${directory##*/}
    [[ $id =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$ ]] || fail 'invalid independent archive ID'
    verify_manifest "$directory"
    printf '%s\n' "$directory"
)

recovery_guard() (
    local context=$GITHUB_SHA context_run=$run_id
    # shellcheck source=scripts/ci/release-evidence.sh
    source "$scripts/release-evidence.sh"
    recovery_idle "$work" "$GITHUB_SHA" "$run_id"
    local approved_main
    approved_main=$(jq -er .main "$scratch_review")
    [[ $(advertise) == "$approved_main" ]] ||
        refuse 'main moved after the owner review; keep the pause'
    local dir
    dir=$(mktemp -d -- "$work/.tag-guard.XXXXXX")
    trap 'rm -rf -- "$dir"' EXIT
    if ! read_tags "$dir/tags" || ! jq -e --slurpfile current "$dir/tags" '.tags==$current[0]' \
        "$work/evidence.json" >/dev/null; then
        refuse 'Git refs changed after the owner review'
    fi
)

persist_pinned_record() (
    local source=$1 file=$2 digest
    digest=$(hash_file "$source") || return
    set -C
    cat "$source" > "$report/$file" &&
        cmp -s "$source" "$report/$file" &&
        printf '%s\n' "$digest" > "$pins/$file.sha256" &&
        cmp -s "$pins/$file.sha256" <(printf '%s\n' "$digest")
)

checkpoint() {
    local ordinal=$1 state=$2 file
    file=$(printf '%02d-%s.json' "$ordinal" "$state")
    jq -cnS --argjson run_id "$run_id" --arg archive_id "$id" --arg manifest_sha256 "$approved" \
        --arg state "$state" --arg observed_at "$(date -u +%FT%TZ)" \
        --argjson ordinal "$ordinal" --slurpfile progress "$progress" '
        {schema:1,$run_id,$archive_id,$manifest_sha256,$state,$ordinal,$observed_at,progress:$progress[0]}
    ' > "$scratch/checkpoint"
    persist_pinned_record "$scratch/checkpoint" "$file" ||
        fail 'cannot save checkpoint and separate digest'
}

recovery_before_send() {
    # All prior verified values and all later reviewed values must stay put.
    local n ref expected actual status=0
    while IFS=$'\t' read -r n ref expected; do
        actual=$(registry_digest "$ref") || fail "cannot recheck $ref"
        [[ $actual == "$expected" ]] || fail "destination changed after approval: $ref ($n)"
    done < <(jq -r '
        [.verified[] | {key:(.ordinal|tostring),value:.observed}] | from_entries
    ' "$progress" | jq -r --slurpfile readback "$scratch_review" '
        . as $verified | $readback[0].observations[] |
        [.ordinal,.ref,($verified[(.ordinal|tostring)] // .observed // "null")] | @tsv
    ')
    recovery_guard
    bash "$scripts/release-evidence.sh" authority "$work" || status=$?
    [[ $status == 0 || $status == 3 ]] || fail stale_tag_authority
    checkpoint "$1" attempted
}

recovery_readback() {
    checkpoint "$1" verified
}

check_checkpoint() {
    local file=$1 state=$2 ordinal=$3 ref=$4 desired=$5 pin=$pins/$1.sha256
    [[ -f $report/$file && -f $pin ]] && owner_private "$report/$file" && owner_private "$pin" &&
        [[ $(hash_file "$report/$file") == "$(<"$pin")" ]] ||
        fail "missing or changed owner-pinned checkpoint $file"
    jq -e --arg state "$state" --argjson ordinal "$ordinal" --arg ref "$ref" --arg desired "$desired" \
        --arg manifest "$approved" --arg id "$id" --arg run "$run_id" '
        .schema==1 and .state==$state and .ordinal==$ordinal and .archive_id==$id and
        (.run_id|tostring)==$run and .manifest_sha256==$manifest and
        (.progress.request|.ordinal==$ordinal and .ref==$ref and .desired==$desired and .sends==1)
    ' "$report/$file" >/dev/null || fail "invalid checkpoint identity $file"
    if [[ $state == verified ]]; then
        jq -e --argjson ordinal "$ordinal" --arg ref "$ref" --arg observed "$desired" '
            any(.progress.verified[]; .=={$ordinal,$ref,$observed})
        ' "$report/$file" >/dev/null || fail "missing verified readback in $file"
    fi
}

restart_review() {
    local save=$1 start status=0 mode=()
    owner_private "$report" && owner_private "$pins" && owner_private "$pins/manifest.sha256" &&
        [[ $(<"$pins/manifest.sha256") == "$approved" ]] || fail 'checkpoint approval is missing or changed'
    start=$(jq -er .discovery_start "$save/evidence.json")
    (
        # shellcheck source=scripts/ci/release-evidence.sh
        source "$scripts/release-evidence.sh"
        collect "$work" "$start" "$(jq -ce .event "$origin")"
    )
    jq -e --slurpfile saved "$save/evidence.json" 'del(.tags)==($saved[0]|del(.tags))' \
        "$work/evidence.json" >/dev/null || fail 'workflow evidence changed during interrupted recovery'
    bash "$scripts/release-evidence.sh" authority "$work" || status=$?
    [[ $status == 0 || $status == 3 ]] || fail 'tag authority changed during interrupted recovery'
    bash "$scripts/release-inventory.sh" scan "$work"
    if [[ $(jq -er .action "$save/review.json") == resume ]]; then mode=(evidence-only); fi
    bash "$scripts/release-artifacts.sh" select "$work" "${mode[@]}"
    jq -e --slurpfile saved "$save/selection.json" '
        map_values(map(if type=="object" then del(.archive,.proof) else . end))==$saved[0]
    ' "$work/selection.json" >/dev/null || fail 'artifact identities changed during interrupted recovery'
    jq -cn --slurpfile data "$save/release.json" '{id:null,digest:null,data:$data[0]}' > "$work/recovery-owner.json"
    jq -e --slurpfile saved "$save/inventory.json" --slurpfile release "$save/release.json" '
        $release[0] as $b | ($b.targets.registry|map(.ref)) as $refs |
        def outside: map(select(.ref as $ref | ($refs|index($ref))==null));
        def projection:
            .registry |= outside | .aliases |= outside | .migration |= outside |
            .unpaired -= [$b.version] | .git.tags |= map(select(.ref!=$b.targets.git.ref)) |
            del(.completed[$b.event.after],.completed_targets[$b.version]);
        projection==($saved[0]|projection)
    ' "$work/inventory.json" >/dev/null || fail 'unrelated Git or registry targets changed during interrupted recovery'
    bash "$scripts/release-publish.sh" recovery_targets "$work" restart > "$work/readback.json"
    validate_checkpoints "$save"
}

validate_checkpoints() {
    local save=$1 ordinal ref original desired actual attempted verified missing=false files=0 suffix
    pending_checkpoint=''
    while IFS=$'\t' read -r ordinal ref original desired actual; do
        attempted=$(printf '%02d-attempted.json' "$ordinal")
        verified=$(printf '%02d-verified.json' "$ordinal")
        if [[ -e $report/$attempted && $original != "$desired" && $missing == false ]]; then
            check_checkpoint "$attempted" attempted "$ordinal" "$ref" "$desired"
            files=$((files+1))
            [[ $actual == "$desired" ]] || fail "attempted destination is still uncertain: $ref; keep the pause"
            if [[ -e $report/$verified ]]; then
                check_checkpoint "$verified" verified "$ordinal" "$ref" "$desired"
                files=$((files+1))
            else
                pending_checkpoint=$ordinal
                missing=true
            fi
        else
            [[ $actual == "$original" ]] || fail "unexplained destination change: $ref; keep the pause"
            if [[ $original != "$desired" ]]; then missing=true; fi
        fi
    done < <(jq -r --slurpfile saved "$save/review.json" '
        . as $current | $saved[0] as $review |
        $review.observations[] as $target |
        [$target.ordinal,$target.ref,($target.observed // "null"),$target.desired,
            ($current.observations[$target.ordinal-1].observed // "null")] | @tsv
    ' "$work/readback.json"; jq -r --slurpfile saved "$save/review.json" '
        $saved[0].targets.git as $git | [15,$git.ref,"null",$git.desired,(.git // "null")]|@tsv
    ' "$work/readback.json")
    if [[ -e $report/completion.json && -e $report/15-verified.json && -z $pending_checkpoint ]]; then
        verify_completion_pin
        files=$((files+1))
    fi
    for suffix in "$report" "$pins"; do
        local count=$files
        if [[ $suffix == "$pins" ]]; then count=$((count+1)); fi
        [[ $(find "$suffix" -mindepth 1 -printf . | wc -c) == "$count" ]] ||
            fail 'unexpected or incomplete checkpoint records; keep the pause'
    done
    jq -c --slurpfile readback "$work/readback.json" 'del(.summary) + $readback[0]' \
        "$save/review.json" > "$scratch_review"
}

verify_completion_pin() {
    [[ -f $report/completion.json && -f $pins/completion.json.sha256 ]] &&
        owner_private "$report/completion.json" && owner_private "$pins/completion.json.sha256" &&
        [[ $(hash_file "$report/completion.json") == "$(<"$pins/completion.json.sha256")" ]] ||
        fail 'missing or changed completion pin'
}

render_completion() {
    jq -cnS --slurpfile attempted "$report/15-attempted.json" --slurpfile verified "$report/15-verified.json" \
        --slurpfile review "$1" --arg manifest_sha256 "$approved" '
        $review[0] as $r |
        {schema:1,$manifest_sha256,oid:$r.tag_oid,digests:$r.digests,
         original_context:{tag:$r.version,sha:$r.event.after,run_id:($r.run_id|tostring),
             start:($attempted[0].observed_at|fromdateiso8601-1|todateiso8601),
             end:($verified[0].observed_at|fromdateiso8601+1|todateiso8601)}} |
        select(.original_context.start<=.original_context.end)
    ' > "$scratch/completion"
    [[ -s $scratch/completion ]] || fail 'cannot bound tag creation time; keep the pause'
}

seal_completion() {
    render_completion "$scratch_review"
    if [[ -e $report/completion.json ]]; then
        verify_completion_pin
        cmp -s "$scratch/completion" "$report/completion.json" ||
            fail 'completion disagrees with the authenticated Git checkpoints'
        return
    fi
    persist_pinned_record "$scratch/completion" completion.json ||
        fail 'cannot retain completion proof; keep the pause'
}

settle_checkpoint() {
    local ordinal=$1 progress=$scratch/settled file
    file=$(printf '%02d-attempted.json' "$ordinal")
    jq -c '.progress | .verified += [.request | {ordinal,ref,observed:.desired}]' \
        "$report/$file" > "$progress"
    recovery_readback "$ordinal"
}

execute_recovery() (
    # shellcheck source=scripts/ci/release-publish.sh
    source "$scripts/release-publish.sh"
    local destination=$work scratch tmp progress bundle ordinal
    scratch=$(mktemp -d -- "$work/.write.XXXXXX")
    tmp=$scratch
    progress=$scratch/progress.json
    bundle=$work/recovery-owner.json
    verify_bundle "$bundle" >/dev/null || fail invalid_reviewed_bundle
    verify_graphs
    verify_migration_graphs
    jq -c '{initial:.observations,verified:[],observations:{},phase:"armed",reason:"cancelled_before_send",request:null}' \
        "$scratch_review" > "$progress"
    for ordinal in {1..14}; do write_verified_index "$ordinal"; done
    begin_mutation 15
    verify_prefix 14
    verify_graphs
    push_git "$git_credential"
)

checkpoint_paths() {
    local report_root=${RELEASE_RECOVERY_REPORT_DIR-}
    config_dir=$(dirname -- "$config")
    owner_private "$config_dir" && owner_private "$report_root" && outside_scratch "$report_root" &&
        [[ -d $report_root && $report_root != "$archive" && $report_root != "$archive/"* &&
            $archive != "$report_root/"* && $report_root != "$config_dir" ]] ||
        fail 'checkpoint reports require a separate private owner directory'
    report=$report_root/$run_id-$id
    pins=$config_dir/.recovery-pins-$run_id-$id
}

resume_archive() {
    local approved=$6 save=$archive/$id approval config_dir report pins scratch_review
    [[ $approved =~ ^[a-f0-9]{64}$ ]] || fail 'expected independently approved lowercase SHA-256 digest'
    verify_manifest "$save"
    export RELEASE_RETAINED_PROOF=$save
    jq -e --arg revision "$revision" --arg tools "$tools" '.trusted_revision==$revision and .tools_sha256==$tools' \
        "$save/review.json" >/dev/null || fail 'trusted tooling changed after review'
    jq -e --arg policy "$RELEASE_TAG_POLICY_SHA256" '.policy_sha256==$policy' "$save/review.json" >/dev/null ||
        fail 'reviewed tag policy configuration changed'
    [[ -n ${RELEASE_REGISTRY_READ_TOKEN-} && -n $git_credential &&
        $git_credential != "${GH_TOKEN-}" && $git_credential != "$RELEASE_REGISTRY_READ_TOKEN" ]] ||
        fail 'supply separate approved Git tag and registry read credentials'
    checkpoint_paths
    [[ ! -L $config_dir/.release-recovery.lock ]] || fail 'unsafe recovery lock'
    exec 9>>"$config_dir/.release-recovery.lock"
    flock -n 9 || fail 'another local recovery holds the owner lock'
    scratch_review=$scratch/review
    local restarting=false pending_checkpoint=''
    if [[ -e $report || -e $pins ]]; then
        restarting=true
        restart_review "$save"
    else
        inspect_release
        if ! cmp -s "$work/evidence.json" "$save/evidence.json" || ! cmp -s "$work/inventory.json" "$save/inventory.json" ||
            ! jq -e --slurpfile reviewed "$save/review.json" '.==($reviewed[0]|del(.summary))' "$scratch_review" >/dev/null; then
            fail 'remote preconditions changed after review'
        fi
        if [[ $action == resume ]]; then
            jq -e --slurpfile release "$save/release.json" '.data==$release[0]' \
                "$work/recovery-owner.json" >/dev/null || fail 'original release changed after review'
        else
            jq -e --slurpfile current "$work/identity.json" --arg id "$id" \
                '.identity==$current[0] and .archive_id==$id' "$save/release.json" >/dev/null ||
                fail 'first proposal differs from the verified original inputs'
            jq -cn --slurpfile data "$save/release.json" '{id:null,digest:null,data:$data[0]}' > "$work/recovery-owner.json"
        fi
    fi
    if jq -e 'any(.remaining[]; .!="git")' "$scratch_review" >/dev/null; then
        [[ -n $registry_write_token && $registry_write_token != "$git_credential" ]] ||
            fail 'missing separately approved package write credential'
    fi
    recovery_guard
    printf 'Review %s; outstanding: %s\nConfirm exact digest and pause main pushes/retries:\nresume %s %s %s; main pushes and retries paused\n' \
        "$save/review.json" "$(jq -c .remaining "$scratch_review")" "$run_id" "$id" "$approved" >&2
    IFS= read -r approval && [[ $approval == "resume $run_id $id $approved; main pushes and retries paused" ]] ||
        fail 'exact owner confirmation is required'
    if [[ $restarting == false ]]; then
        mkdir -- "$report" "$pins" || fail 'cannot create owner recovery checkpoints'
        if ! (set -C; printf '%s\n' "$approved" > "$pins/manifest.sha256"); then fail 'cannot retain approved digest'; fi
    fi
    if [[ -n $pending_checkpoint ]]; then settle_checkpoint "$pending_checkpoint"; fi
    if ! jq -e '.remaining==[]' "$scratch_review" >/dev/null; then execute_recovery; fi
    seal_completion
    printf 'Verified recovery of %s. Checkpoints: %s\n' "$(jq -er .version "$scratch_review")" "$report"
}

replay_archive() {
    local approved=$6 completion_sha=$7 save=$archive/$id config_dir report pins start ref oid
    [[ $approved =~ ^[a-f0-9]{64}$ && $completion_sha =~ ^[a-f0-9]{64}$ ]] ||
        fail 'expected independent manifest and completion SHA-256 digests'
    verify_manifest "$save"
    checkpoint_paths
    owner_private "$report" && owner_private "$pins" && owner_private "$pins/manifest.sha256" &&
        [[ $(<"$pins/manifest.sha256") == "$approved" ]] || fail 'checkpoint approval is missing or changed'
    verify_completion_pin
    [[ $(<"$pins/completion.json.sha256") == "$completion_sha" ]] ||
        fail 'completion does not match the independently pinned digest'
    read -r ref oid < <(jq -er '.targets.git | [.ref,.desired]|@tsv' "$save/release.json")
    check_checkpoint 15-attempted.json attempted 15 "$ref" "$oid"
    check_checkpoint 15-verified.json verified 15 "$ref" "$oid"
    render_completion "$save/review.json"
    [[ $(hash_file "$scratch/completion") == "$completion_sha" ]] ||
        fail 'completion disagrees with the authenticated Git checkpoints'

    # Recollect the same read-side evidence as the hosted reconciler.
    export RELEASE_RETAINED_PROOF=$save
    bash "$scripts/release-inventory.sh" scan "$work"
    start=$(bash "$scripts/release-inventory.sh" boundary "$work")
    (
        # shellcheck source=scripts/ci/release-evidence.sh
        source "$scripts/release-evidence.sh"
        collect "$work" "$start" "$(jq -ce .event "$origin")"
    )
    bash "$scripts/release-artifacts.sh" select "$work" evidence-only
    (
        # shellcheck source=scripts/ci/release-publish.sh
        source "$scripts/release-publish.sh"
        local destination=$save proof_dir=$scratch
        local scratch=$proof_dir/reconcile tmp=$proof_dir/reconcile
        mkdir -- "$scratch"
        jq -c '{data:.}' "$save/release.json" > "$scratch/bundle"
        verify_bundle "$scratch/bundle" >/dev/null || fail invalid_recovery_bundle
        jq -ce --slurpfile sealed "$proof_dir/completion" '
            . as $b | $sealed[0] as $c | $c.original_context as $context |
            select($context.tag==$b.version and $context.sha==$b.event.after and
                $context.run_id==($b.run_id|tostring) and
                $c.oid==$b.targets.git.desired and $c.digests==$b.identity.digests) |
            {original_context:$context,identity_sha256:$b.identity_sha256,
             tag:{tag:$b.version,ref:$b.targets.git.ref,oid:$c.oid,sha:$b.event.after,
                 before:$b.event.before,run:{id:$context.run_id,number:($b.run_number|tostring)},digests:$c.digests},
             activity:$b.activity}
        ' "$save/release.json" > "$scratch/local-completion" || fail invalid_recovery_completion
        destination=$work
        reconcile "$scratch/local-completion"
    )
    bash "$scripts/release-evidence.sh" classify "$work" > "$work/classification.json"
    bash "$scripts/release-prepare.sh" decide "$work"
    jq -ceSn --slurpfile decision "$work/decision.json" --slurpfile result "$work/result.json" \
        --slurpfile classification "$work/classification.json" --slurpfile release "$save/release.json" \
        --arg completion_sha256 "$completion_sha" --arg manifest_sha256 "$approved" '
        select($decision[0].action=="replay" and $decision[0].version==$release[0].version and
            $classification[0].predecessors==$release[0].predecessors) |
        {decision:$decision[0],result:$result[0],classification:$classification[0],
         $completion_sha256,$manifest_sha256}
    ' > "$scratch/replay" || fail 'historical replay disagrees with the approved release'
    mv -T -- "$scratch/replay" "$destination/recovery.json"
}

if [[ $operation =~ ^(inspect|prepare)$ ]] && jq -e '.retained!=null' "$config" >/dev/null; then
    retained_dir=$(jq -er '.retained.directory|strings' "$config")
    retained_digest=$(jq -er '.retained.sha256|strings' "$config")
    RELEASE_RETAINED_PROOF=$(retained_source "$retained_dir" "$retained_digest")
    export RELEASE_RETAINED_PROOF
fi

if [[ $operation == inspect ]]; then
    inspect_release
    mv -T -- "$scratch/review" "$destination/recovery.json"
else
    archive=$4 id=$5
    if [[ ! $id =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$ || $trusted == "$archive/"* || $destination == "$archive/"* ]] ||
        ! private_path "$archive" || ! outside_scratch "$archive"; then
        fail 'unsafe archive directory or ID'
    fi
    if [[ $operation == prepare ]]; then
        pin=$6
        private_path "$pin" && outside_scratch "$pin" && owner_private "$(dirname -- "$pin")" &&
            [[ $pin != "$archive" && $pin != "$archive/"* && ! -e $pin ]] ||
            fail 'PIN requires a new file in a separate private location'
        prepare_archive
    elif [[ $operation == resume ]]; then
        resume_archive "$@"
    else
        replay_archive "$@"
    fi
fi
