#!/usr/bin/env bash
set +x
set -euo pipefail
export LC_ALL=C GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1
umask 077

# shellcheck source=scripts/ci/registry.sh
source "$(dirname "${BASH_SOURCE[0]}")/registry.sh"
# shellcheck source=scripts/ci/release-history.sh
source "$here/release-history.sh"

remote_git=https://github.com/cwimmer/devcontainer.git
main_ref=refs/heads/main
exact='^v(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}$'
declare -A tokens=() listed=()

# shellcheck disable=SC2016
json_defs='
    def sha: type=="string" and test("^[0-9a-f]{40}\\z") and .!="0"*40;
    def digest: type=="string" and test("^sha256:[0-9a-f]{64}\\z");
    def decimal: type=="string" and test("^[1-9][0-9]*\\z");
    def metadata: type=="object" and keys==["after","before","digests","run_id","run_number"] and
        (.after|sha) and (.before|sha) and .before!=.after and (.run_id|decimal) and
        (.run_number|decimal) and (.digests|type=="object" and keys==["base","opencode1","opencode2"] and
            all(.[]; digest));
'

refuse() {
    printf 'Release inventory: %s (push %s, run %s)\n' "$1" "${GITHUB_SHA:-unknown}" \
        "${GITHUB_RUN_ID:-unknown}" >&2
    exit 2
}

digest_file() {
    local sum
    sum=$(sha256sum < "$1") || return
    printf 'sha256:%s' "${sum%% *}"
}

http_get() {
    local url=$1 auth=$2 output=${3:-$tmp/body}
    # Keep the credential out of argv, errors and all durable scratch files.
    curl -q --config - --proto =https --silent --show-error --max-time 60 \
        --dump-header "$tmp/headers" --output "$output" --write-out '%{http_code}' \
        "$url" 2>/dev/null <<EOF
header = "Authorization: $auth"
header = "Accept: application/vnd.oci.image.index.v1+json, application/json"
EOF
}

registry_token() {
    local repo=$1 scope=${2:-pull} response credential
    [[ $scope == pull || $scope == pull,push ]] || return 1
    if [[ $scope == pull ]]; then
        credential=${RELEASE_REGISTRY_READ_TOKEN-${GH_TOKEN-}}
    else
        credential=${registry_write_token-${GH_TOKEN-}}
    fi
    [[ -n ${GITHUB_ACTOR-} && -n $credential ]] || return 1
    local key="$repo/$scope"
    if [[ ! -v tokens[$key] ]]; then
        response=$(http_get "https://ghcr.io/token?service=ghcr.io&scope=repository:${repo#ghcr.io/}:$scope" \
            "Basic $(printf '%s:%s' "$GITHUB_ACTOR" "$credential" | base64 -w0)" -) || return
        [[ ${response: -3} == 200 ]] || return 1
        tokens[$key]=$(jq -ers 'select(length==1) | .[0] | (.token // .access_token) |
            select(type=="string" and test("^[a-zA-Z0-9._~+/-]+=*\\z"))' <<< "${response::-3}" 2>/dev/null) || return
    fi
}

list_tags() {
    local repo=$1 package=${1#ghcr.io/} path status name link cursor='' next url
    local advertised_next=false
    local -a page=() links=()
    path="/v2/$package/tags/list"
    registry_token "$repo" || return
    while :; do
        url="https://ghcr.io$path?n=100"
        if [[ -n $cursor ]]; then url+="&last=$cursor"; fi
        status=$(http_get "$url" "Bearer ${tokens[$repo/pull]}") || return
        [[ $status == 200 ]] || return 1
        jq -ers --arg package "$package" 'select(length==1) | .[0] |
            select(.name==$package and (.tags|type=="array" and length<=100 and
                all(.[]; type=="string" and test("^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}\\z")))) |
            .tags | join("\n")' "$tmp/body" > "$tmp/page" 2>/dev/null || return
        mapfile -t page < "$tmp/page"
        if [[ ${page[0]-} == '' ]]; then page=(); fi
        [[ $advertised_next == false || ${#page[@]} -gt 0 ]] || return 1
        for name in "${page[@]}"; do
            [[ ! -v listed[$repo:$name] ]] || return 1
            listed[$repo:$name]=1
        done
        awk 'tolower($0) ~ /^link:/ {sub(/^[^:]+:[ \t]*/, ""); sub(/\r$/, ""); print}' \
            "$tmp/headers" > "$tmp/links" || return
        mapfile -t links < "$tmp/links"
        if ((${#links[@]} == 0)); then
            # A full page without a Link may still have a successor.
            if ((${#page[@]} < 100)); then return 0; fi
            cursor=${page[-1]}
            advertised_next=false
            continue
        fi
        ((${#links[@]} == 1 && ${#page[@]} > 0)) || return 1
        next=${page[-1]}
        [[ $next != "$cursor" ]] || return 1
        link=${links[0]}
        # Accept the two query orderings, with a relative or same-host URL.
        if [[ $link == '<https://ghcr.io/'* ]]; then
            link="<${link#'<https://ghcr.io'}"
        fi
        [[ $link == "<$path?last=$next&n=100>; rel=\"next\"" ||
           $link == "<$path?n=100&last=$next>; rel=\"next\"" ]] || return 1
        cursor=$next
        advertised_next=true
    done
}

tag_read() {
    local ref=$1 repo=${1%:*} status
    registry_token "$repo" || return 2
    status=$(http_get "https://ghcr.io/v2/${repo#ghcr.io/}/manifests/${ref##*:}" "Bearer ${tokens[$repo/pull]}") ||
        return 2
    case $status in
        200) return 0 ;;
        401|403) return 3 ;;
        404)
            jq -es 'length==1 and (.[0].errors |
                type=="array" and length==1 and .[0].code=="MANIFEST_UNKNOWN")' "$tmp/body" >/dev/null 2>&1 ||
                return 2
            return 1 ;;
        *) return 2 ;;
    esac
}

parse_index() {
    jq -ces "$json_defs"'
        def descriptor: .mediaType=="application/vnd.oci.image.manifest.v1+json" and
            (.digest|digest) and (.size|type=="number" and .>0 and floor==.) and
            (.platform.os|type=="string") and (.platform.architecture|type=="string");
        def runnable: .platform.os=="linux" and (.platform.architecture|IN("amd64","arm64")) and
            .annotations["vnd.docker.reference.type"]==null;
        select(length==1) | .[0] | .manifests as $all |
        select(.schemaVersion==2 and .mediaType=="application/vnd.oci.image.index.v1+json" and
            ($all|type=="array" and all(.[]; descriptor) and (map(.digest)|unique|length)==length)) |
        [$all[]|select(runnable)] as $native |
        select(($native|map(.platform.architecture)|sort)==["amd64","arm64"] and
            all($all[]|select(runnable|not);
                .platform.os=="unknown" and .platform.architecture=="unknown" and
                .annotations["vnd.docker.reference.type"]=="attestation-manifest" and
                (.annotations["vnd.docker.reference.digest"] as $parent | any($native[]; .digest==$parent))) and
            all($native[]; .digest as $parent |
                any($all[]; .annotations["vnd.docker.reference.digest"]==$parent))) |
        {revision:.annotations["org.opencontainers.image.revision"],
         run:{id:.annotations["io.cwimmer.run-id"],number:.annotations["io.cwimmer.run-number"]},
         platforms:($native | sort_by(.platform.architecture))} |
        select((.revision|sha) and (.run.id|decimal) and (.run.number|decimal))
    ' "$1" 2>/dev/null
}

read_graph() (
    local remote=true repo=$1 edition=$2 index=$3 metadata=$4 work=$5 arch dir
    local downloaded=0 unique=0 reused=0 failed_digest=
    export GITHUB_SHA GITHUB_RUN_ID GITHUB_RUN_NUMBER
    GITHUB_SHA=$(jq -er .revision "$metadata")
    GITHUB_RUN_ID=$(jq -er .run.id "$metadata")
    GITHUB_RUN_NUMBER=$(jq -er .run.number "$metadata")
    # Share only digest-verified objects from this package during this scan.
    dir="$tmp/ledger/$repo"
    mkdir -p "$dir/blobs/sha256" "$work"
    for arch in amd64 arm64; do
        jq --arg arch "$arch" '
            (.manifests[]|select(.platform.os=="linux" and .platform.architecture==$arch)) as $native |
            {schemaVersion:2,manifests:[$native, (.manifests[] |
                select(.annotations["vnd.docker.reference.digest"]==$native.digest))]}
        ' "$index" > "$dir/index.json"
        record_layout "$dir" "$edition" "$arch" > "$work/$arch"
    done
    jq -cn --slurpfile amd64 "$work/amd64" --slurpfile arm64 "$work/arm64" \
        '{verified:true,records:{amd64:$amd64[0],arm64:$arm64[0]}}' > "$work/graph"
)

observe() {
    local edition=$1 ref=$2 status digest graph
    if tag_read "$ref"; then
        [[ -v listed[$ref] ]] || refuse "registry listing disagrees with GET for $ref"
    else
        status=$?
        [[ $status == 1 ]] || refuse "cannot read registry reference $ref"
        [[ ! -v listed[$ref] ]] || refuse "registry listing disagrees with GET for $ref"
        jq -cn --arg edition "$edition" --arg ref "$ref" \
            '{$edition,$ref,present:false,bytes:null,digest:null,revision:null,run:null,platforms:null,graph:null}'
        return
    fi
    digest=$(digest_file "$tmp/body")
    awk 'tolower($0) ~ /^docker-content-digest:/ {sub(/^[^:]+:[ \t]*/, ""); sub(/\r$/, ""); print}' \
        "$tmp/headers" > "$tmp/advertised-digest"
    if [[ -s $tmp/advertised-digest && $(<"$tmp/advertised-digest") != "$digest" ]]; then
        refuse "registry digest disagrees with GET for $ref"
    fi
    parse_index "$tmp/body" > "$tmp/index-metadata" || refuse "malformed OCI index for $ref"
    graph="$tmp/graphs/${ref%:*}/$edition/$digest"
    if [[ ! -f $graph/graph ]]; then
        # The existing RM-023 walker relies on errexit; run it as a plain
        # command rather than disabling errexit in an if/|| condition.
        trap 'refuse "cannot verify OCI graph for $ref"' ERR
        read_graph "${ref%:*}" "$edition" "$tmp/body" "$tmp/index-metadata" "$graph" 2>"$tmp/graph-error"
        trap - ERR
    fi
    base64 -w0 "$tmp/body" > "$tmp/index-bytes"
    jq -c --arg edition "$edition" --arg ref "$ref" --arg digest "$digest" \
        --rawfile bytes "$tmp/index-bytes" --slurpfile graph "$graph/graph" \
        '. + {$edition,$ref,$digest,$bytes,present:true,graph:$graph[0]}' "$tmp/index-metadata"
}

read_annotation() {
    jq -cesR "$json_defs"'
        split("\n\n") |
        select(length>=3 and (.[2:]|join("\n\n")|test("[^[:space:]]"))) |
        .[1] | select(contains("\n")|not) | fromjson | select(metadata)
    ' "$1" 2>/dev/null
}

capture_git() {
    local head advertisement ref oid sha kind object metadata
    [[ $(git rev-parse --is-shallow-repository) == false ]] || refuse 'shallow Git history'
    local grafts
    grafts=$(git rev-parse --git-path info/grafts)
    [[ ! -s $grafts && ! -s ${GIT_GRAFT_FILE:-$grafts} ]] || refuse 'grafted Git history'
    advertisement=$(git ls-remote --refs "$remote_git" "$main_ref" 2>/dev/null) || refuse 'cannot advertise main'
    [[ $advertisement =~ ^([0-9a-f]{40})$'\t'"$main_ref"$ ]] || refuse 'invalid main advertisement'
    head=${BASH_REMATCH[1]}
    git fetch --no-tags --no-recurse-submodules --refmap= "$remote_git" "$main_ref" >/dev/null 2>&1 ||
        refuse 'cannot fetch main'
    if [[ $(git rev-parse --verify FETCH_HEAD) != "$head" ]] || ! git rev-list "$head" >/dev/null 2>&1; then
        refuse 'unreadable or changed main history'
    fi
    git ls-remote --tags "$remote_git" > "$tmp/advertised" 2>/dev/null || refuse 'cannot advertise Git tags'
    jq -Rn "$json_defs"'
        [inputs|split("\t")|
            if length==2 and (.[0]|sha) and (.[1]|test("^refs/tags/[^\u0000-\u0020\u007f]+\\z"))
            then {oid:.[0],ref:.[1]} else error("invalid advertisement") end] |
        if length==(unique_by(.ref)|length) then . else error("duplicate Git ref") end |
        map(select(.ref|endswith("^{}")|not)) as $tags |
        ($tags|INDEX(.ref)) as $direct |
        if all(.[]|select(.ref|endswith("^{}")); $direct[.ref|rtrimstr("^{}")]!=null)
        then {$tags} else error("peeled ref without direct ref") end
    ' < "$tmp/advertised" > "$tmp/advertised.json" 2>/dev/null || refuse 'invalid Git tag advertisement'
    # A full checkout supplies objects; compare every direct release ref
    # to the remote before examining the locally fetched bytes.
    verify_inventory "$tmp/advertised.json" "$tmp" >/dev/null 2>&1 || refuse 'Git tag inventory disagrees with checkout'
    : > "$tmp/git-rows"
    while IFS=$'\t' read -r ref oid; do
        kind=$(git cat-file -t "$oid") || refuse "unreadable Git object $ref"
        sha=$(git rev-parse --verify "$oid^{commit}" 2>/dev/null) || refuse "unreadable Git target $ref"
        object='' metadata=null
        if [[ $kind == tag ]]; then
            grep -Fxq -- "$sha"$'\t'"$ref^{}" "$tmp/advertised" || refuse "peeled Git advertisement disagrees for $ref"
            git cat-file tag "$oid" > "$tmp/tag" || refuse "unreadable annotated object $ref"
            [[ $(git hash-object -t tag "$tmp/tag") == "$oid" ]] || refuse "Git object bytes disagree for $ref"
            object=$(base64 -w0 "$tmp/tag")
            metadata=$(read_annotation "$tmp/tag") || metadata=null
            if ! awk -v sha="$sha" -v tag="${ref#refs/tags/}" '
                NR==1 && $0!="object "sha {exit 1}
                NR==2 && $0!="type commit" {exit 1}
                NR==3 {exit ($0!="tag "tag)}
                END {if (NR<3) exit 1}
            ' "$tmp/tag"; then
                metadata=null
            fi
        elif [[ $kind != commit || $sha != "$oid" ]] || grep -qF -- $'\t'"$ref^{}" "$tmp/advertised"; then
            refuse "unexpected Git object or peeled ref $ref"
        fi
        jq -cn --arg ref "$ref" --arg tag "${ref#refs/tags/}" --arg oid "$oid" --arg sha "$sha" \
            --arg kind "$kind" --arg object "$object" --argjson metadata "$metadata" \
            '{$ref,$tag,$oid,$sha,$kind,$metadata,object:(if $kind=="tag" then $object else null end)}' >> "$tmp/git-rows"
    done < "$tmp/direct"
    jq -cn --arg head "$head" --slurpfile tags "$tmp/git-rows" '{$head,$tags}' > "$tmp/git"
}

family_ancestry() {
    local file=$1 arch edition base
    for arch in amd64 arm64; do
        for edition in "${editions[@]}"; do
            jq -ce --arg edition "$edition" --arg arch "$arch" \
                '.[$edition].graph.records[$arch] | select(type=="object")' "$file" > "$tmp/record-$edition" ||
                return
        done
        base=$(jq -er .manifest.digest "$tmp/record-base") || return
        for edition in opencode1 opencode2; do
            bash "$here/identity.sh" ancestry "$tmp/record-base" "$tmp/record-$edition" "$base" || return
        done
    done
}

git_ancestor() {
    local before=$1 after=$2 status
    if git merge-base --is-ancestor "$before" "$after" 2>/dev/null; then
        return 0
    else
        status=$?
    fi
    [[ $status == 1 ]] || refuse "cannot verify Git ancestry from $before to $after"
    return 1
}

scan() {
    local edition ref repo tag candidate before sha head current completion
    capture_git
    for edition in "${editions[@]}"; do
        repo=${primary_repo[$edition]}
        list_tags "$repo" || refuse "cannot list registry tags in $repo"
    done

    # Include the three exact names and their series for every version
    # seen on either transport. Also include orphaned numbered aliases.
    {
        jq -r '.tags[].tag' "$tmp/git"
        for ref in "${!listed[@]}"; do printf '%s\n' "${ref##*:}"; done
    } > "$tmp/names"
    {
        promotion_refs
        while read -r tag; do
            if [[ $tag =~ $exact ]]; then
                release_refs "$tag"
            elif [[ $tag =~ ^v(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*))?$ ]]; then
                for edition in "${editions[@]}"; do
                    printf '%s\t%s:%s\n' "$edition" "${primary_repo[$edition]}" "$tag"
                done
            fi
        done < <(sort -u "$tmp/names")
    } | sort -u -k2,2 > "$tmp/refs"
    : > "$tmp/registry-rows"
    while IFS=$'\t' read -r edition ref; do
        observe "$edition" "$ref" >> "$tmp/registry-rows"
    done < "$tmp/refs"

    jq -cn --slurpfile git "$tmp/git" --slurpfile registry "$tmp/registry-rows" \
        --arg exact "$exact" '
        $registry | INDEX(.ref) as $refs |
        ($git[0].tags|INDEX(.tag)) as $tags |
        [$registry[]| (.ref|split(":")|last) | select(test($exact))] | unique[] as $version |
        $tags[$version] as $tag |
        ["base","opencode1","opencode2"] | map(. as $e |
            (if .=="base" then "" else "-"+. end) as $suffix |
            $refs["ghcr.io/cwimmer/devcontainer"+$suffix+":"+$version] | {$e, value:.}) |
        map({key:.e,value}) | from_entries as $images |
        select($tag.metadata.after==$tag.sha and
            all($images[]; .present and .revision==$tag.sha and
                .run=={id:$tag.metadata.run_id,number:$tag.metadata.run_number} and
                .digest==$tag.metadata.digests[.edition])) |
        {$tag,$images}
    ' > "$tmp/candidates"
    head=$(jq -er .head "$tmp/git")
    : > "$tmp/completed"
    : > "$tmp/completed-targets"
    while read -r candidate; do
        before=$(jq -er .tag.metadata.before <<< "$candidate")
        sha=$(jq -er .tag.sha <<< "$candidate")
        if git_ancestor "$before" "$sha" && git_ancestor "$sha" "$head"; then
            jq -c .images <<< "$candidate" > "$tmp/family"
            if family_ancestry "$tmp/family"; then
                completion=$(jq -c '.tag | {tag,ref,oid,sha,before:.metadata.before,
                    run:{id:.metadata.run_id,number:.metadata.run_number},digests:.metadata.digests}' \
                    <<< "$candidate")
                printf '%s\n' "$completion" >> "$tmp/completed"
                tag=$(jq -er .tag <<< "$completion")
                release_refs "$tag" | jq -Rcn --argjson completion "$completion" '
                    {key:$completion.tag,value:(
                        [inputs | split("\t") | {key:.[1],value:$completion.digests[.[0]]}] +
                        [{key:$completion.ref,value:$completion.oid}] | from_entries)}
                ' >> "$tmp/completed-targets"
            fi
        fi
    done < "$tmp/candidates"

    current=$(git ls-remote --refs "$remote_git" "$main_ref" 2>/dev/null) || refuse 'cannot recheck main'
    [[ $current == "$head"$'\t'"$main_ref" ]] || refuse 'main changed during discovery'
    if ! git ls-remote --tags "$remote_git" > "$tmp/advertised-final" 2>/dev/null ||
        ! cmp -s "$tmp/advertised" "$tmp/advertised-final"; then
        refuse 'Git tags changed during discovery'
    fi
    jq -cn --slurpfile git "$tmp/git" --slurpfile registry "$tmp/registry-rows" \
        --slurpfile matches "$tmp/completed" --slurpfile targets "$tmp/completed-targets" \
        --arg milestone "$milestone_oid" --arg exact "$exact" '
        $git[0] as $git |
        (first($git.tags[]|select(.ref=="refs/tags/v1.0.0" and .oid==$milestone)) // null) as $marker |
        [($git.tags[] | select(.ref!=$marker.ref) | .tag),
         ($registry[] | select(.present) | .ref | split(":") | last | select(test($exact)))] as $versions |
        {$git,$registry,marker:$marker.ref,completed:($matches | group_by(.sha) | map({key:.[0].sha,value:.}) | from_entries),
         completed_targets:($targets|from_entries),
         unpaired:(($versions|unique)-[$matches[].tag]),
         aliases:[$registry[]|.ref as $ref | select($ref | test(":v[0-9]+(\\.[0-9]+)?$|:latest$"))],
         migration:[$registry[]|select(.ref|test(":(latest|opencode|opencode2)$"))]}
    ' > "$tmp/inventory.json"
    mv -T -- "$tmp/inventory.json" "$destination/inventory.json"
}

discovery_boundary() {
    local before activation_before activation_after tag sha parent previous start revision cutoff
    local cutoff_candidate=false initial
    initial=$(first_release "$destination/inventory.json") || refuse 'invalid tag inventory'
    before=$(jq -er "$json_defs"'.before | select(sha)' "${GITHUB_EVENT_PATH:?}") ||
        refuse 'invalid original push before'
    read -r activation_before activation_after < <(
        release_activation "$destination/inventory.json" | jq -er '[.before,.after]|@tsv'
    ) || refuse 'invalid activation pair'
    jq -r '
        .completed | if all(.[];length==1) then
            [.[][]] | sort_by(.tag|ltrimstr("v")|split(".")|map([length,.])) |
            .[] | [.tag,.before,.sha]|@tsv
        else error("competing completions") end
    ' "$destination/inventory.json" > "$tmp/completion-chain" || refuse 'invalid completed history'
    # An independently observed unpaired exact can belong to a push older
    # than the latest completion. Keep its original Activity and run in scope.
    jq -r '
        .unpaired as $unpaired |
        [.registry[] | select(.present) | (.ref|split(":")|last) as $tag |
            select($unpaired|index($tag)) | .revision] +
        [.git.tags[] | .tag as $tag | select($unpaired|index($tag)) | .sha] |
        unique[]
    ' "$destination/inventory.json" > "$tmp/unpaired-revisions"
    cutoff=$before
    while IFS= read -r revision; do
        if git_ancestor "$activation_after" "$revision" && git_ancestor "$revision" "$cutoff"; then
            cutoff=$revision
            cutoff_candidate=true
        fi
    done < "$tmp/unpaired-revisions"
    previous=$activation_before start=$activation_before
    while IFS=$'\t' read -r tag parent sha; do
        if [[ $previous == "$activation_before" ]]; then
            [[ $tag == "$initial" && $parent == "$activation_before" && $sha == "$activation_after" ]] ||
                refuse 'completed history does not start at activation'
        fi
        git_ancestor "$previous" "$parent" || refuse "contradictory completion order at $tag"
        if git_ancestor "$sha" "$cutoff" && [[ $cutoff_candidate == false || $sha != "$cutoff" ]]; then
            start=$sha
        fi
        previous=$sha
    done < "$tmp/completion-chain"
    printf '%s\n' "$start"
}

verify_prior_series() {
    local inventory=$1 previous=$2 digests=$3 tag edition ref
    for tag in "${previous%.*}" "${previous%%.*}"; do
        for edition in "${editions[@]}"; do
            ref="${primary_repo[$edition]}:$tag"
            jq -e --arg ref "$ref" --arg edition "$edition" --argjson digests "$digests" '
                [.registry[]|select(.ref==$ref)] |
                length==1 and .[0].present and .[0].digest==$digests[$edition]
            ' "$inventory" >/dev/null || refuse "unexpected prior digest for $ref"
        done
    done
}

snapshot() {
    local version=$1 edition ref tag digest prior known proposed oid previous prior_digests expected
    local prepared="$destination/prepared" inventory="$destination/inventory.json" baseline="$destination/baseline.json"
    release_refs "$version" > "$tmp/target-refs" || refuse "invalid release version $version"
    jq -ces "$json_defs"'
        select(length==1) | .[0] | select(type=="object" and keys==["migration","prior_release"]) |
        select(if .prior_release==null then .migration |
            (.revision|sha) and (.run.id|decimal) and (.run.number|decimal)
        else .migration==null and (.prior_release|keys==["oid","sha","tag"] and (.sha|sha) and (.oid|sha)) end)
    ' "$baseline" > "$tmp/baseline" 2>/dev/null || refuse 'missing verified baseline or migration run'
    local initial
    initial=$(first_release "$inventory") || refuse 'invalid tag inventory'
    jq -e --arg initial "$initial" --arg version "$version" --slurpfile baseline "$tmp/baseline" '
        $baseline[0] as $b | (.unpaired==[]) and
        (if $b.prior_release==null then $version==$initial and .completed=={} and
            all(.aliases[]; (.ref|endswith(":latest")) or .present==false)
         else $b.prior_release as $p |
            .completed[$p.sha] as $entries |
            ($entries|length)==1 and ($entries[0]|{tag,oid,sha})==$p and
            all(.git.tags[]; .tag!=$version)
         end)
    ' "$inventory" >/dev/null || refuse 'inventory does not match a fresh preparation'
    previous=$(jq -r '.prior_release.tag // ""' "$tmp/baseline")
    if [[ -z $previous ]]; then
        jq -ce --slurpfile baseline "$tmp/baseline" '
            $baseline[0].migration as $m | .migration |
            select(length==5 and all(.[]; .present and .graph.verified and .revision==$m.revision and .run==$m.run)) |
            group_by(.edition) | select(all(.[]; (map(.digest)|unique|length)==1)) |
            map({key:.[0].edition,value:.[0]}) | from_entries
        ' "$inventory" > "$tmp/family" || refuse 'migration indexes do not match the verified migration run'
        family_ancestry "$tmp/family" || refuse 'migration graph does not verify Base ancestry'
    else
        prior_digests=$(jq -ce --slurpfile baseline "$tmp/baseline" \
            '.completed[$baseline[0].prior_release.sha][0].digests' "$inventory")
        verify_prior_series "$inventory" "$previous" "$prior_digests"
    fi

    read_annotation "$prepared/tag" > "$tmp/prepared-metadata" || refuse 'invalid prepared Git annotation'
    proposed=$(jq -er .after "$tmp/prepared-metadata")
    [[ $(head -n3 "$prepared/tag") == "object $proposed"$'\n'"type commit"$'\n'"tag $version" ]] ||
        refuse 'prepared Git tag names the wrong version or commit'
    oid=$(git hash-object -t tag "$prepared/tag") || refuse 'cannot hash prepared Git tag'
    for edition in "${editions[@]}"; do
        digest=$(digest_file "$prepared/$edition") || refuse "cannot hash prepared $edition index"
        parse_index "$prepared/$edition" > "$tmp/index-metadata" || refuse "malformed prepared $edition index"
        jq -e --arg edition "$edition" --arg digest "$digest" --slurpfile metadata "$tmp/prepared-metadata" '
            $metadata[0] as $m | .revision==$m.after and .run=={id:$m.run_id,number:$m.run_number} and
            $digest==$m.digests[$edition]
        ' "$tmp/index-metadata" >/dev/null || refuse "prepared $edition index does not match Git annotation"
    done

    : > "$tmp/target-rows"
    while IFS=$'\t' read -r edition ref; do
        tag=${ref##*:}
        expected=null
        case $tag in
            latest|opencode|opencode2)
                if [[ -z $previous ]]; then
                    expected=$(jq -ce --arg edition "$edition" '.[$edition].digest' "$tmp/family")
                fi ;;
        esac
        if [[ -n $previous && ( $tag == latest || $tag == opencode || $tag == opencode2 ||
            $tag == "${previous%.*}" || $tag == "${previous%%.*}" ) ]]; then
            expected=$(jq -ce --arg edition "$edition" '.[$edition]' <<< "$prior_digests")
        fi
        known=$(jq -ce --arg ref "$ref" '[.registry[]|select(.ref==$ref)] | select(length<=1)' "$inventory")
        prior=$(jq -c '.[0].digest' <<< "$known")
        if [[ $known == '[]' ]]; then
            local status
            if tag_read "$ref"; then
                refuse "unexpected existing destination $ref"
            else
                status=$?
                [[ $status == 1 ]] || refuse "cannot read registry reference $ref"
            fi
        fi
        [[ $prior == "$expected" ]] || refuse "unexpected prior digest for $ref"
        jq -cn --arg edition "$edition" --arg ref "$ref" --argjson prior "$prior" \
            --arg edition_key "$edition" --slurpfile m "$tmp/prepared-metadata" \
            '{$edition,$ref,$prior,desired:$m[0].digests[$edition_key]}' >> "$tmp/target-rows"
    done < "$tmp/target-refs"
    jq -cn --arg ref "refs/tags/$version" --arg oid "$oid" --slurpfile registry "$tmp/target-rows" \
        '{git:{$ref,prior:null,desired:$oid},$registry}' > "$tmp/targets.json"
    mv -T -- "$tmp/targets.json" "$destination/targets.json"
}

[[ ${BASH_SOURCE[0]} == "$0" ]] || return 0
[[ $# -ge 2 && -d $2 ]] || refuse 'usage: scan D | boundary D | snapshot D VERSION'
destination=$2
tmp=$(mktemp -d -- "$destination/.inventory.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
case $1/$# in
    scan/2)
        rm -f -- "$destination/inventory.json"
        scan ;;
    boundary/2) discovery_boundary ;;
    snapshot/3)
        rm -f -- "$destination/targets.json"
        snapshot "$3" ;;
    *) refuse 'usage: scan D | boundary D | snapshot D VERSION' ;;
esac
