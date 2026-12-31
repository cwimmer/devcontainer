#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077
unset UNZIP UNZIPOPT ZIPINFO ZIPINFOOPT
# shellcheck source=scripts/ci/release-evidence.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/release-evidence.sh"

readonly evidence_component='Release artifacts'
readonly workflow_path=".github/workflows/$workflow"
readonly positive='^[1-9][0-9]*$'
readonly job_amd64='trusted (amd64, ubuntu-24.04)' job_arm64='trusted (arm64, ubuntu-24.04-arm)'
readonly -a curl_read=(-q --fail --silent --proto '=https' --max-time 60)
context=unknown context_run=unknown
record_selection_failure=false

# jq variables are intentionally not expanded by Bash.
# shellcheck disable=SC2016
readonly artifact_defs="$json_defs"'
    def hex: type=="string" and test("^[0-9a-f]{64}\\z");
    def digest: type=="string" and test("^sha256:[0-9a-f]{64}\\z");
    def link: type=="object" and keys==["digest","id"] and (.id|posint) and (.digest|digest);
    def success: .status=="completed" and .conclusion=="success";
    def integer: type=="number" and (tostring|test("^-?(0|[1-9][0-9]*)\\z"));
    def nonnegative: integer and .>=0;
    def text: type=="string" and length>0 and (test("[[:cntrl:]]")|not);
    def admission:
        keys==["action","identity_sha256","owner","readiness_attempt","readiness_job_id","run_id","schema"] and
        .schema==1 and (.identity_sha256|hex) and
        (.readiness_attempt|posint) and (.readiness_job_id|posint) and (.run_id|posint) and
        (if .action=="prepare" then .owner==null elif .action=="resume" then (.owner|link) else false end);
    def records($event; $arch; $id; $number):
        type=="array" and (map(.image)|sort)==["base","opencode1","opencode2"] and
        all(.[]; keys==["arch","attestations","config","diff_ids","image","layers",
                       "manifest","materials","root","run_id","run_number","sha"] and
            .arch==$arch and .sha==$event.after and .run_id==$id and .run_number==$number and
            .manifest.platform.os=="linux" and .manifest.platform.architecture==$arch and
            (.attestations|type=="array" and length>0));
    def ordinal: posint and .<=15;
    def request:
        .==null or (keys==["desired","http_status","ordinal","redirects","ref","registry_code",
                         "rejection_body_base64","response_sha256","retries","sends","transport_exit"] and
            (.ordinal|ordinal) and (.ref|text) and (.desired|text) and
            (.sends|nonnegative) and (.redirects|nonnegative) and (.retries|nonnegative) and
            (.transport_exit|nonnegative) and (.http_status==null or (.http_status|integer and .>=100 and .<=599)) and
            (.registry_code==null or (.registry_code|text)) and (.response_sha256==null or (.response_sha256|hex)) and
            (.rejection_body_base64==null or (.rejection_body_base64|type=="string" and
                test("^([A-Za-z0-9+/]{4})*([A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?\\z"))));
'

# Run this against authenticated envelopes, not artifact-list metadata.
# shellcheck disable=SC2016
readonly proposal_defs='
    def owns($linked; $kind):
        .id==$linked.data.proposal.id and .digest==$linked.data.proposal.digest and
        .data.run_id==$linked.data.run_id and
        (if $kind=="resume" then
            .attempt<$linked.attempt and
            (if $linked.data.admission.action=="prepare" then
                .data.admission==$linked.data.admission
             else
                .data.admission.identity_sha256==$linked.data.admission.identity_sha256
             end)
         else .attempt<=$linked.attempt end);
'

valid_kind() {
    [[ $1 == native || $1 == release || $1 == resume || $1 == outcome ]]
}

native_job_name() {
    case $1 in
        amd64) printf '%s\n' "$job_amd64" ;;
        arm64) printf '%s\n' "$job_arm64" ;;
        *) refuse 'expected native architecture amd64 or arm64' ;;
    esac
}

artifact_name() {
    printf '%s-%s-%s%s\n' "$1" "$context_run" "$2" "${3:+-$3}"
}

normalize_digest() {
    local value=$1
    [[ $value =~ ^(sha256:)?[0-9A-Fa-f]{64}$ ]] || return 1
    printf 'sha256:%s\n' "${value##*:}" | tr 'A-F' 'a-f'
}

live_context() {
    [[ ${GITHUB_WORKFLOW_REF-} == "$repo/$workflow_path@$main_ref" &&
        ${GITHUB_RUN_ID-} =~ $positive && ${GITHUB_RUN_NUMBER-} =~ $positive &&
        ${GITHUB_RUN_ATTEMPT-} =~ $positive ]] || refuse 'wrong workflow or Actions run context'
    context_run=$GITHUB_RUN_ID
    live_event=$(read_original_event) || refuse 'invalid original push payload'
    context=$GITHUB_SHA
}

start_scratch() {
    [[ -d $destination ]] || refuse 'expected private destination directory'
    destination=$(cd -- "$destination" && pwd -P)
    dir=$(mktemp -d -- "$destination/.artifacts.XXXXXX") || refuse 'cannot create scratch directory'
    trap 'finish_artifact_read "$?"' EXIT
    jq -en '(9007199254740993|tostring)=="9007199254740993"' >/dev/null ||
        refuse 'jq must preserve decimal API IDs'
}

finish_artifact_read() {
    local status=$1 prior=/dev/null
    if ((status!=0)) && [[ $record_selection_failure == true &&
        $context =~ ^[0-9a-f]{40}$ && $context_run =~ $positive ]]; then
        if [[ -s $destination/facts.json ]]; then prior=$destination/facts.json; fi
        jq -n --slurpfile prior "$prior" --arg sha "$context" --arg run_id "$context_run" '
            ($prior[0] // {}) | .[$sha]={
                writes:"unknown",publication:"blocked",reason:"invalid_artifact_evidence",proof:[],$run_id}
        ' > "$dir/facts" && mv -T -- "$dir/facts" "$destination/facts.json" || :
    fi
    rm -rf -- "$dir" || :
    if [[ -n ${retained-} ]]; then rm -rf -- "$retained" || :; fi
    exit "$status"
}

read_live_job() {
    local name=$1
    repo_id=$(read_repository_id) || refuse 'invalid API repository identity'
    api_read "$api/actions/runs/$context_run/attempts/$GITHUB_RUN_ATTEMPT" ||
        refuse 'cannot read producing attempt'
    jq -ec --arg sha "$context" --arg id "$context_run" --arg number "$GITHUB_RUN_NUMBER" \
        --arg attempt "$GITHUB_RUN_ATTEMPT" "$json_defs"'
        select(identity($sha) and (.id|tostring)==$id and (.run_number|tostring)==$number and
            (.run_attempt|tostring)==$attempt and .status=="in_progress")
    ' "$dir/page" > "$dir/attempt" 2>/dev/null || refuse 'invalid running workflow attempt'
    read_attempt_jobs "$context_run" "$GITHUB_RUN_ATTEMPT" "$context" false > "$dir/live-jobs" ||
        refuse 'invalid running attempt jobs'
    job=$(jq -ec --arg name "$name" '
        map(select(.name==$name)) | select(length==1 and .[0].status=="in_progress") | .[0]
    ' "$dir/live-jobs") || refuse 'expected one matching running producer job'
}

stage_native() {
    local arch=$1 records=$2 live_event job name
    live_context
    name=$(native_job_name "$arch") || exit 2
    read_live_job "$name"
    jq -ces --argjson event "$live_event" --arg arch "$arch" --argjson job "$job" \
        --arg number "$GITHUB_RUN_NUMBER" --arg id "$context_run" "$artifact_defs"'
        select(length==1 and (.[0]|records($event;$arch;$id;$number))) |
        {$event,run_id:$job.run_id,run_number:($number|tonumber),attempt:$job.run_attempt,job_id:$job.id,
            $arch,records:.[0]}
    ' "$records" > "$dir/native.json" 2>/dev/null || refuse 'invalid native records'
    mv -T -- "$dir/native.json" "$destination/native.json"
}

emit_binding() {
    local kind=$1 arch='' live_event digest marker
    valid_kind "$kind" || refuse 'unknown binding kind'
    live_context
    if [[ $kind == native ]]; then
        native_job_name "${NATIVE_ARCH-}" >/dev/null || exit 2
        arch=$NATIVE_ARCH
    fi
    [[ ${ARTIFACT_ID-} =~ $positive ]] || refuse 'invalid binding artifact ID'
    digest=$(normalize_digest "${ARTIFACT_DIGEST-}") || refuse 'invalid binding archive digest'
    printf -v marker 'RM024_ARTIFACT %s %s %s' \
        "$(artifact_name "$kind" "$GITHUB_RUN_ATTEMPT" "$arch")" "$ARTIFACT_ID" "$digest"
    if [[ -n ${GITHUB_OUTPUT-} ]]; then printf 'binding=%s\n' "$marker" >> "$GITHUB_OUTPUT"; fi
    printf '%s\n' "$marker"
}

# Read the redirect ourselves. Neither the credential nor the signed URL is
# passed as an argument, emitted, or persisted. Only the first request has
# an Authorization header; neither request follows any further redirect.
download() {
    local endpoint=$1 output=$2 token headers location code
    local https='^https://[a-zA-Z0-9.-]+/[a-zA-Z0-9%._~!$&()*+,;=:@/?-]+$'
    token=$(GH_DEBUG='' GH_PROMPT_DISABLED=1 gh auth token --hostname github.com 2>/dev/null) || return 1
    [[ $token =~ ^[a-zA-Z0-9_.-]+$ ]] || return 1
    headers=$(
        printf 'url = "https://api.github.com/%s"\nheader = "Authorization: Bearer %s"\n' "$endpoint" "$token" |
            curl "${curl_read[@]}" --output "$output" --dump-header - --config - 2>/dev/null
    ) || return 1
    location=$(awk '
        { sub(/\r$/, "") }
        /^HTTP\/[0-9.]+ / { status=$2; count=0; location="" }
        tolower($0) ~ /^location:/ { sub(/^[^:]+:[ \t]*/, ""); location=$0; count++ }
        END { if (status!=302 || count!=1) exit 1; print location }
    ' <<< "$headers") || return 1
    [[ $location =~ $https ]] || return 1
    code=$(printf 'url = "%s"\n' "$location" |
        curl "${curl_read[@]}" --output "$output" --write-out '%{http_code}' --config - 2>/dev/null) || return 1
    [[ $code == 200 ]]
}

list_artifacts() {
    read_pages "actions/runs/$context_run/artifacts" per_page=100 artifacts "$dir/artifact-rows"
    jq -esc "$artifact_defs"'
        select(all(.[]; (.id|posint) and (.name|text)) and
            (unique_by(.id|tostring)|length)==length and (unique_by(.name)|length)==length)
    ' "$dir/artifact-rows" > "$dir/artifacts" 2>/dev/null || refuse 'invalid or duplicate run artifact metadata'
}

validate_envelope() {
    local member=$1 kind=$2 arch=$3 binding=$4 event=$5 run_number=$6
    jq -ces --arg kind "$kind" --arg arch "$arch" --arg workflow "$workflow_path" \
        --arg run "$context_run" --arg number "$run_number" --argjson binding "$binding" \
        --argjson event "$event" "$artifact_defs"'
        select(length==1) | .[0] |
        select((.run_id|posint and tostring==$run) and .job_id==$binding.job_id and .attempt==$binding.attempt) |
        select(if $kind=="outcome" then
            keys==["admission_sha256","after","attempt","before","job_id","phase","proposal",
                   "readiness_attempt","readiness_job_id","reason","ref","repository","request",
                   "run_id","schema","verified","workflow_path"] and
            {repository,ref,before,after}==($event|{repository,ref,before,after}) and .workflow_path==$workflow and
            .schema==1 and (.readiness_job_id|posint) and (.readiness_attempt|posint and .<=$binding.attempt) and
            (.admission_sha256|hex) and
            (if .proposal==null then .phase=="preflight" else (.proposal|link) end) and
            (.phase|type=="string" and test("^(preflight|armed|registry-(0[1-9]|1[0-4])|git-final)\\z")) and
            (.reason|IN("blocked_predecessor","authority","stale","collision","invalid_evidence",
                        "cancelled_before_send","failed_before_send","definitive_rejection","possible_write","verified")) and
            (.request|request) and (.verified|type=="array" and all(.[]; keys==["observed","ordinal","ref"] and
                (.ordinal|ordinal) and (.ref|text) and (.observed|text)))
        else
            (.run_number|posint and tostring==$number) and .event==$event and
            (if $kind=="native" then
                keys==["arch","attempt","event","job_id","records","run_id","run_number"] and
                .arch==$arch and (.records|records($event;$arch;$run;$number))
             else
                . as $bundle | .schema==1 and
                (.admission|admission and (.run_id|tostring)==$run and .readiness_attempt<=$binding.attempt) and
                (if $kind=="resume" then (.proposal|link) and
                    ($bundle.admission.action=="prepare" or $bundle.admission.owner==$bundle.proposal)
                 else .admission.action=="prepare" and (.identity|type=="object") end)
             end)
        end)
    ' "$member" 2>/dev/null
}

verify_download() {
    local kind=$1 arch=$2 binding=$3 event=$4 number=$5 output=$6 retained_proof=${7-}
    local name id digest actual member="$kind.json"
    read -r name id digest < <(jq -r '[.name,(.id|tostring),.digest] | @tsv' <<< "$binding")
    mkdir -- "$output"
    local metadata=$dir/artifacts
    if [[ -n $retained_proof ]]; then
        jq -ce '[.]' "$retained_proof/metadata.json" > "$dir/retained-metadata"
        metadata=$dir/retained-metadata
    fi
    jq -ec --argjson binding "$binding" --arg id "$context_run" --arg repo_id "$repo_id" --arg sha "$context" "$artifact_defs"'
        map(select(.name==$binding.name or .id==$binding.id)) |
        select(length==1) | .[0] |
        select(.name==$binding.name and .id==$binding.id and .digest==$binding.digest and .expired==false and
            (.workflow_run | (.id|posint and tostring==$id) and (.repository_id|posint and tostring==$repo_id) and
             (.head_repository_id|posint and tostring==$repo_id) and .head_branch=="main" and .head_sha==$sha))
    ' "$metadata" > "$output/metadata.json" 2>/dev/null || refuse "invalid, expired or missing metadata for $name binding"
    if [[ -n $retained_proof ]]; then
        cp -- "$retained_proof/archive.zip" "$output/archive.zip"
    else
        download "$api/actions/artifacts/$id/zip" "$output/archive.zip" || refuse "cannot download $name binding archive"
    fi
    actual=$(sha256sum < "$output/archive.zip") || refuse "cannot hash $name archive"
    [[ "sha256:${actual%% *}" == "$digest" ]] || refuse "archive digest mismatch for $name"
    # The listing must be exactly the expected filename and LF. Check the
    # raw filename length too: Info-ZIP's display can truncate a NUL.
    if ! unzip -Z1 "$output/archive.zip" > "$dir/members" 2>/dev/null ||
        ! cmp -s "$dir/members" <(printf '%s\n' "$member") ||
        ! unzip -Z -v "$output/archive.zip" 2>/dev/null |
            awk -v size="${#member}" '/^  length of filename:/ { count++; length_ok=($(NF-1)==size) }
                 END { exit !(count==1 && length_ok) }'; then
        refuse "unexpected ZIP members for $name"
    fi
    unzip -p "$output/archive.zip" "$member" > "$output/$member" 2>"$dir/unzip-errors" &&
        [[ ! -s $dir/unzip-errors ]] || refuse "cannot stream $name envelope"
    validate_envelope "$output/$member" "$kind" "$arch" "$binding" "$event" "$number" > "$output/data.json" ||
        refuse "invalid envelope identity or schema for $name"
}

step_contract() {
    case $1 in
        native) printf '%s\n' '["Build and stage native images","Prepare native records","Upload native","Bind native"]' ;;
        release) printf '%s\n' '["Admit publication","Freeze release","Upload release","Bind release"]' ;;
        resume) printf '%s\n' '["Admit publication","Prepare resume","Upload resume","Bind resume"]' ;;
        outcome) printf '%s\n' '["Collect outcome","Upload outcome","Bind outcome"]' ;;
    esac
}

binding_step() {
    local kind=$1 job=$2
    jq -er --argjson expected "$(step_contract "$kind")" --arg kind "$kind" "$artifact_defs"'
        select(if $kind=="native" then success else true end) |
        .steps as $steps |
        select(($steps|unique_by(.number)|length)==($steps|length) and
            all($steps[]; (.number|posint))) |
        [$expected[] as $name | [$steps[]|select(.name==$name)] |
            select(length==1 and (.[0]|success)) | .[0].number] |
        select(length==($expected|length) and .==(unique|sort)) | last
    ' <<< "$job" 2>/dev/null
}

parse_binding() {
    local log=$1 name=$2 job_id=$3 attempt=$4 number=$5
    jq -Rces --arg name "$name" --argjson job_id "$job_id" --argjson attempt "$attempt" \
        --argjson step_number "$number" '
        split("\n") | map(sub("\r\\z";"") |
            sub("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?Z "; "")) |
        map(select(startswith("RM024_ARTIFACT"))) |
        select(length==1) | .[0] |
        capture("^RM024_ARTIFACT (?<name>[a-z0-9-]+) (?<id>[1-9][0-9]*) (?<digest>sha256:[a-f0-9]{64})\\z") |
        select(.name==$name) | .id|=tonumber | . + {$job_id,$attempt,$step_number}
    ' "$log" 2>/dev/null
}

read_binding() {
    local kind=$1 arch=$2 job=$3 attempt=$4 name step id
    name=$(artifact_name "$kind" "$attempt" "$arch")
    step=$(binding_step "$kind" "$job") || refuse "invalid producer or binding steps for $name"
    id=$(jq -er '.id | tostring' <<< "$job")
    download "$api/actions/jobs/$id/steps/$step/logs" "$dir/binding-log" || refuse "cannot download binding step for $name"
    parse_binding "$dir/binding-log" "$name" "$id" "$attempt" "$step" ||
        refuse "invalid or missing binding for $name"
}

authenticate_binding() {
    local kind=$1 arch=$2 job=$3 attempt=$4 event=$5 run_number=$6 binding output
    local path='' name step job_id live_binding
    name=$(artifact_name "$kind" "$attempt" "$arch")
    if [[ ${GITHUB_ACTIONS-} != true && -n ${RELEASE_RETAINED_PROOF-} &&
        -d $RELEASE_RETAINED_PROOF/artifacts/$name ]]; then
        path=$RELEASE_RETAINED_PROOF/artifacts/$name
        step=$(binding_step "$kind" "$job") || refuse "invalid retained producer steps for $name"
        job_id=$(jq -er .id <<< "$job")
        binding=$(jq -ces --arg job "$job_id" --arg name "$name" --arg attempt "$attempt" --arg step "$step" \
            "$artifact_defs"'
            select(length==1) | .[0] | select(keys==["attempt","digest","id","job_id","name","step_number"] and
                .name==$name and (.digest|digest) and (.id|posint) and
                (.job_id|tostring)==$job and (.attempt|tostring)==$attempt and (.step_number|tostring)==$step)
        ' "$path/binding.json") || refuse "invalid retained binding for $name"
        jq -e --argjson binding "$binding" --arg run "$context_run" --arg repo "$repo_id" --arg sha "$context" \
            "$artifact_defs"'
            all(.[] | select(.name==$binding.name or .id==$binding.id);
                .name==$binding.name and .id==$binding.id and .digest==$binding.digest and
                (.expired|type=="boolean") and (.workflow_run |
                    (.id|posint and tostring==$run) and (.repository_id|posint and tostring==$repo) and
                    (.head_repository_id|posint and tostring==$repo) and .head_branch=="main" and .head_sha==$sha))
        ' "$dir/artifacts" >/dev/null || refuse "live metadata conflicts with retained $name"
        # Missing logs do not invalidate the already authenticated binding.
        # If live bytes are readable, a malformed or disagreeing log does.
        if download "$api/actions/jobs/$job_id/steps/$step/logs" "$dir/retained-live-log"; then
            if ! live_binding=$(parse_binding "$dir/retained-live-log" "$name" "$job_id" "$attempt" "$step") ||
                ! jq -en --argjson live "$live_binding" --argjson retained "$binding" '$live==$retained' >/dev/null; then
                refuse "live binding conflicts with retained $name"
            fi
        fi
    else
        binding=$(read_binding "$kind" "$arch" "$job" "$attempt") || return
    fi
    output="$verified/$(jq -er .name <<< "$binding")"
    verify_download "$kind" "$arch" "$binding" "$event" "$run_number" "$output" "$path"
    if [[ -z $path ]]; then mv -T -- "$dir/binding-log" "$output/binding.log"; fi
    printf '%s\n' "$job" > "$output/job.json"
    printf '%s\n' "$binding" > "$output/binding.json"
    jq -c --arg archive "$output/archive.zip" --arg proof "$output" --argjson binding "$binding" \
        '$binding + {$archive,$proof,data:.}' "$output/data.json"
}

verify_live_upload() {
    local name=$1 id=$2 digest kind arch='' job_name=release job live_event binding expected
    live_context
    [[ $id =~ $positive ]] || refuse 'invalid upload artifact ID'
    digest=$(normalize_digest "$3") || refuse 'invalid upload archive digest'
    kind=${name%%-*}
    valid_kind "$kind" || refuse 'invalid uploaded artifact name'
    if [[ $kind == native ]]; then
        arch=${name##*-}
        job_name=$(native_job_name "$arch") || exit 2
    fi
    expected=$(artifact_name "$kind" "$GITHUB_RUN_ATTEMPT" "$arch")
    [[ $name == "$expected" ]] || refuse 'uploaded artifact is not for this run and attempt'
    read_live_job "$job_name"
    list_artifacts
    binding=$(jq -cn --argjson id "$id" --arg digest "$digest" --arg name "$expected" --argjson job "$job" \
        '{$id,$digest,$name,job_id:$job.id,attempt:$job.run_attempt}')
    verify_download "$kind" "$arch" "$binding" "$live_event" "$GITHUB_RUN_NUMBER" "$dir/upload"
    cmp -s "$dir/upload/$kind.json" "$destination/$kind.json" || refuse "uploaded $kind differs from original file"
    printf '%s\n' "$binding"
}

read_collected() {
    local live_event
    jq -ces "$artifact_defs"'
        select(length==1) | .[0] |
        select((.event|.repository=="cwimmer/devcontainer" and .ref=="refs/heads/main" and .event=="push" and
                (.before|sha) and (.after|sha) and .created==false and .deleted==false and .forced==false) and
            (.pushes|type=="array" and length>0) and
            ([.pushes[].run.id|tostring]|(unique|length)==length) and
            ([.pushes[].run.attempts[].jobs[].id|tostring]|(unique|length)==length) and
            (.event as $event | [.pushes[]|select(.before==$event.before and .after==$event.after)]|length==1) and
            all(.pushes[]; (.before|sha) and (.after|sha) and .after==.run.head_sha and
                (.run.id|posint) and (.run.run_number|posint) and (.run.run_attempt|posint) and
                (.run | [.attempts[].run_attempt]==[range(1;.run_attempt+1)])))
    ' "$destination/evidence.json" > "$dir/collected" 2>/dev/null || refuse 'invalid or missing collected producer evidence'
    if [[ -n ${GITHUB_RUN_ID-} ]]; then
        live_context
        jq -e --argjson event "$live_event" --arg id "$context_run" --arg number "$GITHUB_RUN_NUMBER" \
            --arg attempt "$GITHUB_RUN_ATTEMPT" '
            .event==$event and any(.pushes[]; .after==$event.after and
                (.run | (.id|tostring)==$id and (.run_number|tostring)==$number and (.run_attempt|tostring)==$attempt))
        ' "$dir/collected" >/dev/null || refuse 'stale original run in collected producer evidence'
    fi
    repo_id=$(read_repository_id) || refuse 'invalid API repository identity'
}

use_push() {
    local push=$1
    context=$(jq -r '.after' <<< "$push")
    context_run=$(jq -r '.run.id | tostring' <<< "$push")
    run_number=$(jq -r '.run.run_number | tostring' <<< "$push")
    event=$(jq -c --argjson push "$push" '.event + ($push|{before,after})' "$dir/collected")
    list_artifacts
}

native_candidates() {
    local push=$1
    jq -ec --arg amd64 "$job_amd64" --arg arm64 "$job_arm64" "$artifact_defs"'
        def runs($name):
            [.run.attempts[] | .run_attempt as $attempt |
                [.jobs[]|select(.name==$name)] |
                if length>1 then error("ambiguous producer job")
                else .[] | {$attempt,job:.} end];
        (runs("build")|last|select(.job|success)|.attempt) as $validated |
        [$amd64,$arm64][] as $name |
        (runs($name)|last // error("missing producer")) |
        if .attempt<=$validated and (.job|success)
        then . + {arch:(if $name==$amd64 then "amd64" else "arm64" end),kind:"native"}
        else error("producer failed or is newer than validation") end
    ' <<< "$push" 2>/dev/null
}

writer_candidates() {
    local push=$1
    jq -c --slurpfile artifacts "$dir/artifacts" --arg run "$context_run" \
        --argjson arming "${arming:-null}" "$artifact_defs"'
        def name($kind; $attempt): "\($kind)-\($run)-\($attempt)";
        def listed($kind; $attempt): name($kind;$attempt) as $name | any($artifacts[0][]; .name==$name);
        def reported($kind):
            any(.steps[]; (.name==("Upload "+$kind) or .name==("Bind "+$kind)) and success);
        .run.attempts as $attempts | ["release","resume","outcome"] as $kinds |
        [$attempts[].run_attempt as $attempt | $kinds[] | name(.;$attempt)] as $expected |
        if any($artifacts[0][]; .name as $name |
            ($name|test("^(release|resume|outcome)-")) and ($expected|index($name))==null)
        then error("unexpected writer artifact") else . end |
        $attempts[] | .run_attempt as $attempt | [.jobs[]|select(.name=="release")] |
        if length>1 then error("ambiguous release job") else . end |
        .[0] as $job |
        [$kinds[] as $kind | select(listed($kind;$attempt) or ($job!=null and ($job|reported($kind)))) | $kind] |
        if index("release")!=null and index("resume")!=null
        then error("both proposal branches produced evidence") else . end |
        .[] as $kind |
        select(($arming!=null and $arming.job_id==$job.id and $arming.name==name($kind;$attempt))|not) |
        if $job==null then error("unbound writer artifact") else {$kind,$attempt,$job,arch:""} end
    ' <<< "$push" 2>/dev/null
}

verify_candidate() {
    local candidate=$1 kind arch job attempt
    kind=$(jq -r .kind <<< "$candidate")
    arch=$(jq -r .arch <<< "$candidate")
    job=$(jq -c .job <<< "$candidate")
    attempt=$(jq -r .attempt <<< "$candidate")
    authenticate_binding "$kind" "$arch" "$job" "$attempt" "$event" "$run_number"
}

completed_without_archives() {
    local push=$1
    [[ -s $destination/inventory.json ]] || return 1
    # A local restart must reauthenticate its approved original bundle even
    # after the Git send completed and the live ZIPs expired.
    if [[ ${GITHUB_ACTIONS-} != true && -n ${RELEASE_RETAINED_PROOF-} && $context == "$original" ]]; then
        return 1
    fi
    jq -e --arg sha "$context" --arg run "$context_run" --arg original "$original" \
        --argjson push "$push" --slurpfile artifacts "$dir/artifacts" --slurpfile candidates "$dir/candidates" '
        .completed[$sha] as $tags |
        ($tags|length)==1 and $tags[0].before==$push.before and
        $tags[0].run==($push.run|{id:(.id|tostring),number:(.run_number|tostring)}) and
        ($sha!=$original or all($push.run.attempts[-1].jobs[];
            .name!="release" or .status!="in_progress")) and
        any($candidates[] | select(.kind!="outcome");
            "\(.kind)-\($run)-\(.attempt)" as $name |
            [$artifacts[0][]|select(.name==$name)] |
            length==0 or (length==1 and .[0].expired==true))
    ' "$destination/inventory.json" >/dev/null
}

select_artifacts() {
    local mode=$1 verified event run_number push original original_run candidate kind arch
    local arming=null verify_native=false
    rm -f -- "$destination/selection.json" "$destination/records-amd64.json" "$destination/records-arm64.json"
    read_collected
    if [[ $mode == arming ]]; then
        local name id digest marker
        IFS=$'\t' read -r name id digest < <(jq -er '[.name,(.id|tostring),.digest]|@tsv' "$destination/arming.json")
        arming=$(verify_live_upload "$name" "$id" "$digest") || refuse 'invalid current upload during arming'
        marker=$(jq -er '"RM024_ARTIFACT \(.name) \(.id) \(.digest)"' <<< "$arming")
        [[ ${BIND_OUTCOME-} == success && ${BINDING-} == "$marker" ]] ||
            refuse 'current upload requires a successful matching workflow binding'
        if [[ $name == release-* ]]; then verify_native=true; fi
    elif [[ $mode == all ]]; then
        verify_native=true
    fi
    read -r original original_run < <(jq -r '
        .event.after as $after | .pushes[] | select(.after==$after) | [$after,(.run.id|tostring)] | @tsv
    ' "$dir/collected")
    retained=$(mktemp -d -- "$destination/verified-artifacts.XXXXXX") || refuse 'cannot retain verified ZIPs'
    verified=$retained
    cp -- "$dir/collected" "$verified/evidence.json"
    jq -c '.pushes[]' "$dir/collected" > "$dir/pushes"
    : > "$dir/release"; : > "$dir/resume"; : > "$dir/outcome"; : > "$dir/native"; : > "$dir/historical"
    while IFS= read -r push; do
        use_push "$push"
        writer_candidates "$push" > "$dir/candidates" || refuse 'ambiguous writer binding candidates'
        if completed_without_archives "$push"; then
            jq -c .after <<< "$push" >> "$dir/historical"
            continue
        fi
        if [[ $verify_native == true && $context == "$original" ]]; then
            native_candidates "$push" >> "$dir/candidates" || refuse 'no successful aggregate and matching native producers'
        fi
        while IFS= read -r candidate; do
            kind=$(jq -r .kind <<< "$candidate")
            verify_candidate "$candidate" >> "$dir/$kind"
        done < "$dir/candidates"
    done < "$dir/pushes"

    context=$original context_run=$original_run
    jq -cen --slurpfile releases "$dir/release" --slurpfile resumes "$dir/resume" \
        --slurpfile outcomes "$dir/outcome" --slurpfile native "$dir/native" \
        --slurpfile historical "$dir/historical" "$proposal_defs"'
        def one_owner($linked; $kind):
            [$releases[] | select(owns($linked;$kind))] | length==1;
        select(([$releases[], $resumes[], $outcomes[], $native[]]|map(.id|tostring)|(unique|length)==length) and
            all($resumes[]; one_owner(.;"resume")) and
            all($outcomes[]; .data.proposal==null or one_owner(.;"outcome"))) |
        {producers:($native | map({key:.data.arch,value:.}) | from_entries),bundles:$releases,$resumes,$outcomes} +
        (if $historical==[] then {} else {$historical} end)
    ' > "$dir/selection.json" 2>/dev/null || refuse 'artifact ID reuse or proposal binding mismatch'
    if [[ $mode == all ]]; then
        for arch in amd64 arm64; do
            jq -e --arg arch "$arch" '.producers[$arch].data.records' "$dir/selection.json" > "$dir/records-$arch.json" ||
                refuse "missing verified $arch records"
        done
        mv -t "$destination" -- "$dir"/records-{amd64,arm64}.json
    fi
    mv -T -- "$dir/selection.json" "$destination/selection.json"
    retained=''
}

verify_retained_binding() {
    local kind=$1 id=$2 attempt=$3 event run_number push job candidate arch='' verified="$dir"
    valid_kind "$kind" || refuse 'unknown binding kind'
    [[ $id =~ $positive && $attempt =~ $positive ]] || refuse 'invalid binding job ID or attempt'
    read_collected
    push=$(jq -ec --arg id "$id" --arg attempt "$attempt" '
        [.pushes[] | select(any(.run.attempts[] | select((.run_attempt|tostring)==$attempt) | .jobs[]; (.id|tostring)==$id))] |
        select(length==1) | .[0]
    ' "$dir/collected") || refuse 'binding job does not belong to the specified attempt'
    use_push "$push"
    job=$(jq -ec --arg id "$id" --arg attempt "$attempt" '
        .run.attempts[] | select((.run_attempt|tostring)==$attempt) | .jobs |
        (map(select((.id|tostring)==$id)) | .[0].name) as $name |
        map(select(.name==$name)) | select(length==1) | .[0]
    ' <<< "$push") || refuse 'ambiguous binding job'
    case $kind in
        native)
            case $(jq -r .name <<< "$job") in
                "$job_amd64") arch=amd64 ;;
                "$job_arm64") arch=arm64 ;;
                *) refuse 'invalid native binding job name' ;;
            esac
            ;;
        *)
            writer_candidates "$push" > "$dir/candidates" || refuse 'ambiguous writer binding candidates'
            jq -es --arg id "$id" --arg attempt "$attempt" --arg kind "$kind" '
                any(.[]; .kind==$kind and (.job.id|tostring)==$id and (.attempt|tostring)==$attempt)
            ' "$dir/candidates" >/dev/null || refuse 'missing writer binding candidate'
            ;;
    esac
    authenticate_binding "$kind" "$arch" "$job" "$attempt" "$event" "$run_number" > "$dir/matched"
    # Also authenticate the original proposal when this command is used
    # independently of select (which already verifies all the candidates).
    if jq -e '(.data.proposal!=null) and (.name|test("^(resume|outcome)-"))' "$dir/matched" >/dev/null; then
        candidate=$(jq -ecs --slurpfile matched "$dir/matched" --slurpfile artifacts "$dir/artifacts" '
            $matched[0] as $link |
            [$artifacts[0][]|select(.id==$link.data.proposal.id)] as $matching |
            select(($matching|length)==1) |
            map(select(.kind=="release" and ("release-\($link.data.run_id)-\(.attempt)")==$matching[0].name)) |
            select(length==1) | .[0]
        ' "$dir/candidates") || refuse 'invalid original proposal binding'
        verify_candidate "$candidate" > "$dir/original"
        jq -e --arg kind "$kind" --slurpfile linked "$dir/matched" "$proposal_defs"'
            owns($linked[0];$kind)
        ' "$dir/original" >/dev/null || refuse 'original proposal binding mismatch'
    fi
    jq -c '{id,digest,name,job_id,attempt,step_number}' "$dir/matched"
}

if [[ ${1-} == bind && $# == 2 ]]; then
    emit_binding "$2"
    exit
fi

case ${1-}:$# in
    native:4|select:2|select:3|select-arming:2|verify:5|binding:5) ;;
    *) refuse 'usage: release-artifacts.sh native D ARCH RECORDS | select D [evidence-only] | verify D NAME ID DIGEST | bind KIND | binding D KIND JOB_ID ATTEMPT' ;;
esac
destination=$2
start_scratch
case $1 in
    native) stage_native "$3" "$4" ;;
    select)
        [[ $# == 2 || $3 == evidence-only ]] || refuse 'expected evidence-only selection mode'
        record_selection_failure=true
        select_artifacts "${3-all}" ;;
    select-arming)
        record_selection_failure=true
        select_artifacts arming ;;
    verify) verify_live_upload "$3" "$4" "$5" ;;
    binding) verify_retained_binding "$3" "$4" "$5" ;;
esac
