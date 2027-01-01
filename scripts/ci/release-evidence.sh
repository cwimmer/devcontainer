#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1

readonly repo=cwimmer/devcontainer main_ref=refs/heads/main
readonly remote="https://github.com/$repo.git" api="repos/$repo"
readonly workflow=image-build.yaml
scripts=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=scripts/ci/release-history.sh
source "$scripts/release-history.sh"
# shellcheck source=scripts/ci/push-range.sh
source "$scripts/push-range.sh"

# jq variables are intentionally not expanded by Bash.
# shellcheck disable=SC2016
readonly json_defs='
    def sha: type=="string" and test("^[0-9a-f]{40}\\z") and .!="0"*40;
    def posint: type=="number" and (tostring|test("^[1-9][0-9]*\\z"));
    def state:
        (.status|IN("completed","in_progress","queued","requested","pending","waiting")) and
        has("conclusion") and
        (if .status=="completed" then
            (.conclusion|type=="string" and test("^[a-z_]+\\z"))
         else .conclusion==null end);
    def identity($tip):
        (.id|posint) and (.run_number|posint) and (.run_attempt|posint) and
        .path==".github/workflows/image-build.yaml" and .event=="push" and
        .repository.full_name=="cwimmer/devcontainer" and
        .head_repository.full_name=="cwimmer/devcontainer" and
        .head_branch=="main" and .head_sha==$tip and state;
'

refuse() {
    printf '%s: %s (push %s, run %s)\n' "${evidence_component:-Release evidence}" "$1" "$context" "$context_run" >&2
    exit 2
}

commit() {
    [[ $(git cat-file -t "$1" 2>/dev/null) == commit ]] || refuse "missing commit $1"
}

advertise() {
    local sha
    sha=$(git ls-remote --refs "$remote" "$main_ref" 2>/dev/null) || return 1
    [[ $sha =~ ^([0-9a-f]{40})$'\t'"$main_ref"$ ]] || return 1
    printf '%s\n' "${BASH_REMATCH[1]}"
}

read_tags() {
    git ls-remote --refs --tags "$remote" > "$dir/tag-refs" 2>/dev/null &&
        jq -Rnc "$json_defs"'
            [inputs | split("\t") |
                if length==2 and (.[0]|sha) and (.[1]|test("^refs/tags/[^\u0000-\u0020\u007f]+\\z"))
                then {oid:.[0],ref:.[1]} else error("invalid tag row") end] |
            if (unique_by(.ref)|length)==length then sort_by(.ref) else error("duplicate tag ref") end
        ' < "$dir/tag-refs" > "$1" 2>/dev/null
}

# gh emits a single final status line, headers, a blank line and the body.
# Keep raw responses in private scratch; diagnostics never echo server text.
api_read() {
    local endpoint=$1
    GH_DEBUG='' GH_PROMPT_DISABLED=1 gh api --hostname github.com --include --method GET "$endpoint" \
        > "$dir/http" 2>/dev/null || return 1
    : > "$dir/link"
    awk -v link="$dir/link" '
        NR==1 { if ($0 !~ /^HTTP\/[0-9.]+ 200([[:space:]]|$)/) exit 1; next }
        body { print; next }
        { sub(/\r$/, "") }
        $0=="" { body=1; next }
        tolower($0) ~ /^link:/ { sub(/^[^:]+:[ \t]*/, ""); print >> link }
        END { if (!body) exit 1 }
    ' "$dir/http" > "$dir/body" &&
        jq -ces 'if length==1 then .[0] else error("invalid response") end' \
            "$dir/body" > "$dir/page" 2>/dev/null
}

# Only follow links whose fixed endpoint and original filters still agree.
# GitHub canonicalizes the repository slug to its numeric ID in Link URLs.
next_token() {
    local url=$1 path=$2 query=$3 key=$4 token='' pair
    local -a actual expected
    [[ $url =~ ^https://api\.github\.com/(repos/cwimmer/devcontainer|repositories/"$repo_id")/"$path"\?([^#]+)$ ]] ||
        return 1
    IFS='&' read -r -a actual <<< "${BASH_REMATCH[2]}"
    IFS='&' read -r -a expected <<< "$query"
    local -A params=()
    for pair in "${expected[@]}"; do params["$pair"]=1; done
    for pair in "${actual[@]}"; do
        if [[ $pair == "$key="* && -z $token ]]; then
            token=${pair#*=}
            [[ $token =~ ^([a-zA-Z0-9_.~=-]|%[0-9A-Fa-f]{2})+$ ]] || return 1
        elif [[ -n $pair && ${params[$pair]-} == 1 ]]; then
            unset 'params[$pair]'
        else
            return 1
        fi
    done
    [[ -n $token && ${#params[@]} == 0 ]] || return 1
    printf '%s\n' "$token"
}

read_pages() {
    local path=$1 query=$2 member=$3 output=$4
    local endpoint="$api/$path?$query" links next last token key=page page=1 size seen=0 count total=''
    local current_token=1 last_token='' advertised_last
    local -A cursors=()
    if [[ $member == activity ]]; then key=after current_token=''; fi
    : > "$output"
    while :; do
        api_read "$endpoint" || refuse "cannot read $member page $page"
        jq -ec --arg member "$member" '
            (if $member|IN("activity","rulesets") then . else .[$member] end) |
            if type=="array" and length<=100 then . else error("invalid page") end
        ' "$dir/page" > "$dir/items" 2>/dev/null || refuse "invalid $member page $page"
        size=$(jq -r length "$dir/items")
        if (( page > 1 && size == 0 )); then refuse "missing pagination page $page for $member"; fi
        jq -c '.[]' "$dir/items" >> "$output"
        seen=$((seen + size))
        if [[ $member != activity && $member != rulesets ]]; then
            count=$(jq -er "$json_defs"'.total_count | select(.==0 or posint)' "$dir/page" 2>/dev/null) ||
                refuse "invalid $member total_count"
            [[ -z $total || $count == "$total" ]] || refuse "$member total_count changed"
            total=$count
        fi

        # Each Link field has a trailing newline from awk. Preserve empty
        # field values so an explicit blank Link cannot look like no header.
        links=$(jq -Rcs --argjson page "$page" '
            [split("\n")[:-1][] |
                if .=="" then error("blank Link") else split(",")[] end] as $fields |
            [$fields[] |
                capture("^[ \t]*<(?<url>[^<>[:space:]]+)>; rel=\"(?<rel>next|prev|first|last)\"[ \t]*$")] as $links |
            if ($links|length)!=($fields|length) or
               ($links|unique_by(.rel)|length)!=($links|length) or
               ($page==1 and any($links[]; .rel=="prev"))
            then error("invalid Link") else $links|map({key:.rel,value:.url})|from_entries end
        ' "$dir/link" 2>/dev/null) || refuse "invalid $member pagination Link"
        next=$(jq -r '.next // empty' <<< "$links")
        last=$(jq -r '.last // empty' <<< "$links")
        if [[ -n $last ]]; then
            advertised_last=$(next_token "$last" "$path" "$query" "$key") ||
                refuse "invalid $member pagination Link for last page"
            [[ -z $last_token || $last_token == "$advertised_last" ]] ||
                refuse "contradictory $member pagination Link for last page"
            last_token=$advertised_last
        fi
        if [[ -z $next ]]; then
            [[ -z $last_token || $current_token == "$last_token" ]] ||
                refuse "contradictory $member pagination Link: last page not reached"
            break
        fi
        [[ $current_token != "$last_token" || -z $last_token ]] ||
            refuse "contradictory $member pagination Link: continuation after last page"
        (( size > 0 )) || refuse "missing pagination page $page for $member"
        token=$(next_token "$next" "$path" "$query" "$key") || refuse "invalid $member pagination cursor"
        [[ ! -v 'cursors[$token]' ]] || refuse "repeated $member pagination cursor"
        cursors["$token"]=1
        page=$((page+1))
        [[ $key != page || $token == "$page" ]] || refuse "nonconsecutive $member pagination page"
        current_token=$token
        endpoint=${next#https://api.github.com/}
    done
    [[ -z $total || $total == "$seen" ]] || refuse "incomplete $member pagination"
}

read_repository_id() {
    api_read "$api" && jq -er --arg repo "$repo" "$json_defs"'
        select(.full_name==$repo and (.id|posint)) | .id | tostring
    ' "$dir/page" 2>/dev/null
}

read_original_event() {
    [[ ${GITHUB_EVENT_NAME-} == push && ${GITHUB_REF-} == "$main_ref" &&
        ${GITHUB_REPOSITORY-} == "$repo" && -n ${GITHUB_EVENT_PATH-} ]] &&
        jq -ces --arg repo "$repo" --arg ref "$main_ref" --arg sha "${GITHUB_SHA-}" "$json_defs"'
            select(length==1) | .[0] |
            select(.repository.full_name==$repo and .ref==$ref and .after==$sha and
                (.before|sha) and (.after|sha) and .before!=.after and
                .created==false and .deleted==false and .forced==false) |
            {event:"push",repository:$repo,ref,before,after,created,deleted,forced}
        ' "$GITHUB_EVENT_PATH" 2>/dev/null
}

read_attempt_jobs() {
    local id=$1 attempt=$2 sha=$3 queued=$4
    read_pages "actions/runs/$id/attempts/$attempt/jobs" 'per_page=100' jobs "$dir/jobs"
    jq -esc --arg id "$id" --arg sha "$sha" --argjson attempt "$attempt" --argjson queued "$queued" \
        --slurpfile meta "$dir/attempt" "$json_defs"'
        def utc:
            .==null or (type=="string" and
                (. as $raw | try (fromdateiso8601|todateiso8601==$raw) catch false));
        def compatible_with($parent):
            state and ($parent.status!="completed" or .status=="completed") and
            (.started_at|utc) and (.completed_at|utc) and
            (.started_at==null or .completed_at==null or .started_at<=.completed_at) and
            (.started_at==null or $parent.started_at==null or .started_at>=$parent.started_at) and
            (.completed_at==null or $parent.completed_at==null or .completed_at<=$parent.completed_at);
        # Live publication authenticates Bind through the workflow. Missing
        # step detail is tolerated only for its still-running job.
        map(if .name=="release" and .status=="in_progress" and .steps==null then .steps=[]
            else . end) |
        select((length>0 or $queued) and (unique_by(.id|tostring)|length)==length and
            all(.[]; . as $job | (.id|posint) and (.run_id|posint and tostring==$id) and
                .head_sha==$sha and .run_attempt==$attempt and compatible_with($meta[0]) and
                (.name|type=="string" and length>0) and
                (.steps|type=="array" and (unique_by(.number)|length)==length and
                    all(.[]; (.number|posint) and (.name|type=="string" and length>0) and
                        compatible_with($job)))))
    ' "$dir/jobs" 2>/dev/null
}

read_activity() {
    local start=$1 cursor=$head oldest=$head sha parent timestamp instant previous='' row
    read_pages activity 'direction=desc&per_page=100&ref=refs%2Fheads%2Fmain' activity "$dir/activity"
    jq -esc --arg ref "$main_ref" --arg before "$before" --arg after "$after" "$json_defs"'
        if all(.[]; (.id|posint) and .ref==$ref) and
           (unique_by(.id|tostring)|length)==length and
           ([.[]|select(.before==$before and .after==$after)]|length)==1
        then .[] else error("ambiguous Activity") end
    ' "$dir/activity" > "$dir/activity-rows" 2>/dev/null || refuse 'missing or ambiguous original Activity'

    : > "$dir/push-rows"
    while IFS= read -r row; do
        [[ $cursor != "$start" ]] || break
        read -r sha parent < <(jq -er "$json_defs"'
            select((.after|sha) and (.before|sha) and .before!=.after and
                (.activity_type|IN("push","pr_merge","merge_queue_merge"))) |
                [.after,.before] | @tsv' <<< "$row") || refuse "invalid Activity chain at $cursor"
        [[ $sha == "$cursor" ]] || refuse "gap in Activity chain at $cursor"
        timestamp=$(jq -er '.timestamp | strings | select(test(
            "^[0-9]{4}-(0[1-9]|1[0-2])-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\\.[0-9]+)?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])\\z"))' \
            <<< "$row" 2>/dev/null) || refuse "invalid Activity timestamp at $sha"
        instant=$(date -ud "$timestamp" +'%Y-%m-%dT%H:%M:%S.%N' 2>/dev/null) ||
            refuse "invalid Activity timestamp at $sha"
        [[ -z $previous || ! $instant > "$previous" ]] || refuse "contradictory Activity timestamp at $sha"
        previous=$instant
        commit "$parent"
        git merge-base --is-ancestor "$parent" "$sha" || refuse "non-forward Activity chain at $sha"
        printf '%s\n' "$row" >> "$dir/push-rows"
        oldest=$sha
        cursor=$parent
    done < "$dir/activity-rows"
    [[ $cursor == "$start" ]] || refuse "incomplete Activity chain at $cursor"
    [[ $start != "$activation_before" || $oldest == "$activation_after" ]] || refuse 'Activity disagrees with activation pair'
    jq -esc --arg before "$before" --arg after "$after" '
        reverse | select(any(.[]; .before==$before and .after==$after)) |
        .[] | {activity_id:.id,before,after,timestamp}
    ' "$dir/push-rows" > "$dir/pushes" || refuse 'original push is outside the discovered Activity chain'
}

collect_run() {
    local sha=$1 id number max attempt queued
    read_pages "actions/workflows/$workflow/runs" "event=push&branch=main&head_sha=$sha&per_page=100" \
        workflow_runs "$dir/runs"
    jq -esc --arg sha "$sha" "$json_defs"'
        select(length==1 and (.[0]|identity($sha))) |
        .[0] | {id,run_number,head_sha,run_attempt,status,conclusion}
    ' "$dir/runs" > "$dir/run" 2>/dev/null || refuse 'expected one matching workflow run'
    read -r id number max < <(jq -r '[.id,.run_number,.run_attempt] | map(tostring) | @tsv' "$dir/run")
    context_run=$id
    # GitHub's attempt counter is a positive int32; use the original decimal
    # strings for all IDs and never pass a run ID/number through arithmetic.
    [[ $max =~ ^[1-9][0-9]{0,9}$ && $max -le 2147483647 ]] || refuse 'invalid run attempt count'
    if [[ $sha == "$after" ]]; then
        [[ $id == "${GITHUB_RUN_ID-}" && $number == "${GITHUB_RUN_NUMBER-}" &&
            $max == "${GITHUB_RUN_ATTEMPT-}" ]] || refuse 'original run disagrees with Actions context'
    fi

    : > "$dir/attempts"
    for ((attempt=1; attempt<=max; attempt++)); do
        api_read "$api/actions/runs/$id/attempts/$attempt" || refuse "cannot read attempt $attempt"
        jq -ec --slurpfile run "$dir/run" --argjson attempt "$attempt" "$json_defs"'
            $run[0] as $run |
            select(identity($run.head_sha) and .run_attempt==$attempt and
                (.id|tostring)==($run.id|tostring) and (.run_number|tostring)==($run.run_number|tostring) and
                (if $attempt==$run.run_attempt then .status==$run.status and .conclusion==$run.conclusion
                 else .status=="completed" end)) |
            {run_attempt,status,conclusion}
        ' "$dir/page" > "$dir/attempt" 2>/dev/null || refuse "invalid attempt $attempt"
        queued=false
        # A queued retry can sit behind this collector even when its push is
        # earlier. Keep the prior attempts and the affirmative empty job list.
        if [[ $sha != "$after" ]] && jq -e '.status|IN("queued","requested","pending","waiting")' \
            "$dir/attempt" >/dev/null; then queued=true; fi
        read_attempt_jobs "$id" "$attempt" "$sha" "$queued" > "$dir/verified-jobs" ||
            refuse "invalid or missing jobs for attempt $attempt"
        jq -ec --slurpfile meta "$dir/attempt" '
            $meta[0] + {jobs:map({id,name,status,conclusion,started_at,completed_at,
                steps:(.steps|map({name,number,status,conclusion,started_at,completed_at}))})}
        ' "$dir/verified-jobs" >> "$dir/attempts"
    done
    jq -es '[.[].jobs[].id|tostring] | (unique|length)==length' "$dir/attempts" >/dev/null ||
        refuse 'duplicate job ID across attempts'
    api_read "$api/actions/runs/$id" || refuse 'cannot recheck original run'
    jq -e --slurpfile run "$dir/run" --arg sha "$sha" "$json_defs"'
        identity($sha) and {id,run_number,head_sha,run_attempt,status,conclusion}==$run[0]
    ' "$dir/page" >/dev/null 2>&1 || refuse 'workflow run changed during discovery'
    jq -c --slurpfile attempts "$dir/attempts" '. + {$attempts}' "$dir/run" > "$dir/run-data"
}

collect() (
    local destination=$1 start before after head activation_before activation_after
    local context=unknown context_run=unknown repo_id dir grafts current row sha
    [[ -d $destination ]] || refuse 'expected private destination directory'
    dir=$(mktemp -d -- "$destination/.collect.XXXXXX") || refuse 'cannot create scratch directory'
    trap 'rm -rf -- "$dir"' EXIT
    rm -f -- "$destination/evidence.json"
    jq -en '(9007199254740993|tostring)=="9007199254740993"' >/dev/null ||
        refuse 'jq must preserve decimal API IDs'

    if [[ $# == 3 && ${GITHUB_ACTIONS-} != true ]]; then
        printf '%s\n' "$3" > "$dir/event"
    else
        read_original_event > "$dir/event" || refuse 'invalid original push payload'
    fi
    read -r before after < <(jq -r '[.before,.after] | @tsv' "$dir/event")
    context=$after
    release_activation "$destination/inventory.json" > "$dir/activation" || refuse 'invalid activation pair'
    read -r activation_before activation_after < <(jq -r '[.before,.after] | @tsv' "$dir/activation")
    start=${2-$activation_before}
    [[ $start =~ ^[a-f0-9]{40}$ ]] || refuse 'invalid discovery boundary'

    [[ $(git rev-parse --verify HEAD) == "$after" ]] || refuse 'checkout is not original push SHA'
    [[ $(git rev-parse --is-shallow-repository) == false ]] || refuse 'shallow checkout; fetch full history'
    grafts=$(git rev-parse --git-path info/grafts) || refuse 'cannot locate Git metadata'
    [[ ! -s $grafts && ! -s ${GIT_GRAFT_FILE:-$grafts} ]] || refuse 'grafted history'
    head=$(advertise) || refuse 'cannot verify advertised main'
    read_tags "$dir/tags" || refuse 'invalid direct tag advertisement'
    git fetch --no-tags --no-recurse-submodules --refmap= "$remote" "$main_ref" >/dev/null 2>&1 ||
        refuse 'cannot fetch main'
    [[ $(git rev-parse --verify FETCH_HEAD) == "$head" ]] || refuse 'main changed during fetch'
    commit "$before"
    commit "$start"
    commit "$activation_before"
    commit "$activation_after"
    if ! git rev-list "$head" >/dev/null 2>&1 ||
        ! git merge-base --is-ancestor "$activation_before" "$activation_after" ||
        ! git merge-base --is-ancestor "$start" "$before" ||
        ! git merge-base --is-ancestor "$before" "$after" ||
        ! git merge-base --is-ancestor "$after" "$head" ||
        ! git merge-base --is-ancestor "$activation_after" "$head"; then
        refuse 'cannot verify forward main ancestry'
    fi
    if [[ $start != "$activation_before" ]] && ! git merge-base --is-ancestor "$activation_after" "$start"; then
        refuse 'discovery boundary does not follow activation'
    fi

    jq -n --slurpfile tags "$dir/tags" '{tags:$tags[0]}' > "$dir/inventory"
    verify_inventory "$dir/inventory" "$dir" >/dev/null 2>&1 || refuse 'local and advertised tag inventory disagrees'
    repo_id=$(read_repository_id) || refuse 'invalid API repository identity'
    read_activity "$start"

    : > "$dir/evidence-rows"
    while IFS= read -r row; do
        sha=$(jq -r '.after' <<< "$row")
        context=$sha context_run=unknown
        collect_run "$sha"
        jq -c --slurpfile run "$dir/run-data" '. + {run:$run[0]}' <<< "$row" >> "$dir/evidence-rows"
    done < "$dir/pushes"
    context=$after context_run=$GITHUB_RUN_ID
    current=$(advertise) && [[ $current == "$head" ]] || refuse 'main changed during discovery'
    if ! read_tags "$dir/tags-final" || ! cmp -s "$dir/tags" "$dir/tags-final"; then
        refuse 'tag advertisement changed during discovery'
    fi
    jq -cn --arg head "$head" --arg discovery_start "$start" --slurpfile event "$dir/event" --slurpfile activation "$dir/activation" \
        --slurpfile tags "$dir/tags" --slurpfile pushes "$dir/evidence-rows" \
        '{event:$event[0],activation:$activation[0],$head,$discovery_start,tags:$tags[0],$pushes}' > "$dir/evidence.json"
    mv -T -- "$dir/evidence.json" "$destination/evidence.json"
)

# Bootstrap only the expected projection. Recovery must authenticate it
# against the bound producer or release envelopes before using the decision.
recovery_run() (
    local destination=$1 context_run=$2 context=unknown dir repo_id after
    [[ ${GITHUB_ACTIONS-} != true && $context_run =~ ^[1-9][0-9]*$ ]] || refuse 'invalid local recovery run'
    dir=$(mktemp -d -- "$destination/.bootstrap.XXXXXX")
    trap 'rm -rf -- "$dir"' EXIT
    repo_id=$(read_repository_id) || refuse 'invalid API repository identity'
    api_read "$api/actions/runs/$context_run" || refuse 'cannot read original run'
    jq -ec --arg run "$context_run" "$json_defs"'
        select((.head_sha|sha) and identity(.head_sha) and (.id|tostring)==$run and .status=="completed") |
        {id,run_number,run_attempt,head_sha,created_at}
    ' "$dir/page" > "$dir/origin" || refuse 'invalid or active original run'
    after=$(jq -er .head_sha "$dir/origin")
    context=$after
    read_pages activity 'direction=desc&per_page=100&ref=refs%2Fheads%2Fmain' activity "$dir/activity"
    jq -ces --arg after "$after" --slurpfile origin "$dir/origin" "$json_defs"'
        map(select(.after==$after)) | select(length==1) | .[0] |
        select((.id|posint) and (.before|sha) and .before!=.after and
            .ref=="refs/heads/main" and (.activity_type|IN("push","pr_merge","merge_queue_merge"))) |
        {run:$origin[0],activity:{id,timestamp},
         event:{event:"push",repository:"cwimmer/devcontainer",ref,before,after,
                created:false,deleted:false,forced:false}}
    ' "$dir/activity" || refuse 'original Activity missing or ambiguous'
)

recovery_idle() (
    local destination=$1 context=$2 context_run=$3 dir repo_id state
    [[ ${GITHUB_ACTIONS-} != true ]] || refuse 'local recovery cannot run in Actions'
    dir=$(mktemp -d -- "$destination/.idle.XXXXXX")
    trap 'rm -rf -- "$dir"' EXIT
    repo_id=$(read_repository_id) || refuse 'cannot authenticate writer queue'
    for state in queued in_progress requested pending waiting; do
        read_pages "actions/workflows/$workflow/runs" "status=$state&per_page=100" workflow_runs "$dir/active"
        [[ ! -s $dir/active ]] || refuse "competing workflow run ($state); keep the pause and drain the writer"
    done
)

classify() (
    local destination=$1 dir context=unknown context_run=unknown start tip outcome status
    [[ -d $destination ]] || refuse 'expected private destination directory'
    dir=$(mktemp -d -- "$destination/.classify.XXXXXX") || refuse 'cannot create scratch directory'
    trap 'rm -rf -- "$dir"' EXIT
    read -r context context_run < <(jq -er '
        .event.after as $after | .pushes[] | select(.after==$after) |
        [$after,(.run.id|tostring)] | @tsv
    ' "$destination/evidence.json" 2>/dev/null) || refuse 'missing original push evidence'
    jq -ecn --slurpfile evidence "$destination/evidence.json" --slurpfile facts "$destination/facts.json" \
        -f "$scripts/release-outcomes.jq" > "$dir/classification" 2>/dev/null ||
        refuse 'invalid collected evidence or publication facts'
    jq -r '.predecessors[] | [.before,.after,.outcome] | @tsv' "$dir/classification" > "$dir/predecessors"
    : > "$dir/validated"
    while read -r start tip outcome; do
        if [[ $outcome == fold ]]; then
            status=0
            validate_range "$start" "$tip" false "$dir" > /dev/null 2>&1 || status=$?
            case $status in
                0) outcome=failed_checks ;;
                1) outcome=invalid_messages ;;
                *) context=$tip
                   context_run=$(jq -r --arg tip "$tip" '
                       .pushes[] | select(.after==$tip) | .run.id | tostring
                   ' "$destination/evidence.json")
                   refuse 'cannot revalidate original predecessor range' ;;
            esac
        fi
        jq -cn --arg before "$start" --arg after "$tip" --arg outcome "$outcome" \
            '{$before,$after,$outcome}' >> "$dir/validated"
    done < "$dir/predecessors"
    jq -c --slurpfile predecessors "$dir/validated" '. + {$predecessors}' "$dir/classification"
)

migration() (
    local dir revision repo_id after='' context_run=unknown
    revision=$(jq -er '.activation.before' "$1/evidence.json") || refuse 'missing activation before'
    # The Git milestone did not publish images. The five migration aliases
    # still belong to the successful RM-023 push.
    if [[ $revision == "$milestone_commit" ]]; then
        revision=27afab0ab3fbe3934f4621b8f434e1b7c02e8715
        git merge-base --is-ancestor "$revision" "$milestone_commit" || refuse 'invalid migration ancestry'
    fi
    local context=$revision
    commit "$revision"
    dir=$(mktemp -d -- "$1/.migration.XXXXXX")
    trap 'rm -rf -- "$dir"' EXIT
    repo_id=$(read_repository_id) || refuse 'cannot authenticate migration repository'
    collect_run "$revision"
    jq -ce --arg revision "$revision" '
        select(.status=="completed" and .conclusion=="success") |
        [.attempts[].jobs[] | select(.name=="release")] as $jobs |
        select(($jobs|last|.status)=="completed" and ($jobs|last|.conclusion)=="success") |
        {prior_release:null,migration:{$revision,run:{id:(.id|tostring),number:(.run_number|tostring)}}}
    ' "$dir/run-data" || refuse 'no successful publication at migration revision'
)

authority() (
    local destination=$1 dir context=unknown context_run=unknown repo_id head target_tree main_tree id source policy
    read -r context context_run < <(jq -er "$json_defs"'
        .event as $event |
        select($event.repository=="cwimmer/devcontainer" and $event.ref=="refs/heads/main" and
            $event.event=="push" and ($event.after|sha) and ($event.before|sha) and
            $event.created==false and $event.deleted==false and $event.forced==false) |
        [.pushes[] | select(.after==$event.after and .before==$event.before and
            .run.head_sha==$event.after and (.run.id|posint))] |
        select(length==1) | .[0] | [.after,(.run.id|tostring)] | @tsv
    ' "$destination/evidence.json" 2>/dev/null) || refuse 'missing original authority context'
    [[ $(git rev-parse --verify HEAD) == "$context" ]] || refuse 'authority target is not the original checkout'
    head=$(advertise) || refuse 'cannot verify main for tag creation'
    if ! git fetch --no-tags --no-recurse-submodules --refmap= "$remote" "$main_ref" >/dev/null 2>&1 ||
        [[ $(git rev-parse --verify FETCH_HEAD) != "$head" ]] ||
        ! git merge-base --is-ancestor "$context" "$head"; then
        refuse 'cannot confirm target on freshly fetched main'
    fi
    target_tree=$(git ls-tree "$context" -- .github/workflows) || refuse 'cannot read original workflow tree'
    main_tree=$(git ls-tree "$head" -- .github/workflows) || refuse 'cannot read main workflow tree'
    [[ -z $target_tree || $target_tree == "040000 tree "* ]] &&
        [[ -z $main_tree || $main_tree == "040000 tree "* ]] || refuse 'invalid workflow tree'

    # Check live policy before publication and again at Git finalization.
    dir=$(mktemp -d -- "$destination/.authority.XXXXXX") || refuse 'cannot create authority scratch'
    trap 'rm -rf -- "$dir"' EXIT
    repo_id=$(read_repository_id) || refuse 'cannot authenticate authority repository'
    read_pages rulesets 'includes_parents=true&per_page=100' rulesets "$dir/rulesets"
    jq -ers "$json_defs"'
        select(all(.[]; (.id|posint) and (.source_type|IN("Repository","Organization","Enterprise")) and
            (.source|type=="string" and test("^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)?\\z"))) and
            (unique_by(.id)|length)==length) |
        sort_by(.id)[] | [.id,.source_type,.source] | @tsv
    ' "$dir/rulesets" > "$dir/rules" || [[ ! -s $dir/rulesets ]] || refuse 'invalid visible rulesets'
    : > "$dir/details"
    while IFS=$'\t' read -r id kind source; do
        local endpoint
        case "$kind" in
            Repository) [[ $source == "$repo" ]] || refuse 'ruleset belongs to another repository'
                        endpoint="$api/rulesets/$id" ;;
            Organization) [[ $source =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || refuse 'invalid ruleset organization'
                          endpoint="orgs/$source/rulesets/$id" ;;
            *) refuse 'inherited ruleset details cannot be verified' ;;
        esac
        if ! api_read "$endpoint" ||
            ! jq -ce --arg id "$id" --arg kind "$kind" --arg source "$source" '
                select((.id|tostring)==$id and .source_type==$kind and .source==$source and
                    (.rules|type=="array") and (.conditions|type=="object") and
                    (.enforcement|IN("active","evaluate","disabled"))) |
                del(._links,.current_user_can_bypass)
            ' "$dir/page" >> "$dir/details"; then
            refuse "cannot verify ruleset $id"
        fi
    done < "$dir/rules"
    if [[ ${GITHUB_ACTIONS-} != true && -n ${RELEASE_TAG_POLICY_SHA256-} ]]; then
        jq -csS . "$dir/details" > "$dir/policy"
        policy=$(sha256sum < "$dir/policy") || refuse 'cannot hash tag policy'
        [[ ${policy%% *} == "$RELEASE_TAG_POLICY_SHA256" ]] || refuse 'visible rules differ from reviewed tag policy'
    else
        # Protection against moving or deleting tags permits creation.
        # Do not assume the workflow token can bypass other tag rules.
        jq -es 'all(.[]; .enforcement!="active" or .target=="branch" or
            (.target=="tag" and all(.rules[]; .type=="update" or .type=="deletion")))' \
            "$dir/details" >/dev/null || refuse 'cannot establish permission to create release tags'
    fi
    [[ $(advertise) == "$head" ]] || refuse 'main changed during authority check'
    if [[ $target_tree != "$main_tree" ]]; then
        printf 'Git tag authority: historical workflow tree differs from main (push %s, run %s)\n' \
            "$context" "$context_run" >&2
        exit 3
    fi
)

if [[ ${BASH_SOURCE[0]} != "$0" ]]; then
    return
elif [[ ${1-} == collect && ( $# == 2 || $# == 3 ) ]]; then
    collect "${@:2}"
elif [[ ${1-} == classify && $# == 2 ]]; then
    classify "$2"
elif [[ ${1-} == migration && $# == 2 ]]; then
    migration "$2"
elif [[ ${1-} == authority && $# == 2 ]]; then
    authority "$2"
else
    echo 'usage: release-evidence.sh collect D [START_SHA] | classify D | migration D | authority D' >&2
    exit 2
fi
