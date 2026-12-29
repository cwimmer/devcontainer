#!/usr/bin/env bats

load 'test_helper/common'
# shellcheck source=tests/test_helper/version-preview.bash
source "$BATS_TEST_DIRNAME/test_helper/version-preview.bash"
load_bats_helpers
bats_require_minimum_version 1.5.0

setup() {
    local bin
    bin=$(command -v svu) || return
    if [[ $bin == */shims/svu ]]; then
        bin=$(asdf which svu) || return
    fi
    [[ $bin == /* && -x $bin ]] || return 1
    export PATH="${bin%/*}:$PATH"
}

@test "failed advertisement cannot bootstrap a live preview" {
    new_history
    push_batch patch
    run_adapter failed_advertisement
    assert_failure
    grep -F 'PREVIEW' "$GITHUB_STEP_SUMMARY"
    grep -F 'refused' "$GITHUB_STEP_SUMMARY"
    refute_output --partial 'v1.0.0'
    run ! grep -F 'v1.0.0' "$GITHUB_STEP_SUMMARY"
}

@test "empty advertisement permits hypothetical bootstrap with a conditional summary" {
    new_history
    push_batch minor
    run_adapter empty
    assert_success
    assert_equal "$(cat "$DISCOVERY")" 'ls-remote --refs --tags https://github.com/cwimmer/devcontainer.git'
    grep -Fx '## PREVIEW — conditional on successful checks and builds' "$GITHUB_STEP_SUMMARY"
    grep -F 'preview' "$GITHUB_STEP_SUMMARY"
    grep -F 'Prior' "$GITHUB_STEP_SUMMARY"
    grep -F 'minor' "$GITHUB_STEP_SUMMARY"
    grep -F "$after" "$GITHUB_STEP_SUMMARY"
    grep -F 'v1.0.0' "$GITHUB_STEP_SUMMARY"
}

@test "partial, malformed or changed tag evidence warns without proposing" {
    new_history
    push_batch patch
    for scenario in partial malformed changed; do
        if [[ $scenario == changed ]]; then git tag v1.0.0 "$before"; fi
        run_adapter "$scenario"
        assert_failure
        assert_output --partial '::warning::'
        grep -F 'refused' "$GITHUB_STEP_SUMMARY"
        if [[ $scenario == partial ]]; then grep -F discovery_failed "$GITHUB_STEP_SUMMARY"; fi
        if [[ $scenario == changed ]]; then grep -F invalid_inventory "$GITHUB_STEP_SUMMARY"; fi
        refute_output --partial 'v1.0.0'
        ! grep -F 'v1.0.0' "$GITHUB_STEP_SUMMARY" || return 1
    done
}

@test "invalid origin or failed validation refuses before discovery; non-push events skip" {
    new_history
    push_batch patch
    for scenario in wrong_sha wrong_event_sha wrong_repository validation_failed; do
        run_adapter "$scenario"
        assert_failure
        [[ ! -s $DISCOVERY ]]
        grep -F 'refused' "$GITHUB_STEP_SUMMARY"
        ! grep -F 'v1.0.0' "$GITHUB_STEP_SUMMARY" || return 1
    done
    for scenario in pull_request workflow_dispatch; do
        run_adapter "$scenario"
        assert_success
        [[ ! -s $DISCOVERY && ! -s $GITHUB_STEP_SUMMARY ]]
    done
}

@test "untrusted tag text never enters Actions commands or summary markup" {
    new_history
    push_batch patch
    git tag '<img>```evil'
    run_adapter hostile
    assert_success
    refute_output --partial 'evil'
    [[ $stderr != *evil* ]]
    grep -F 'v1.0.0' "$GITHUB_STEP_SUMMARY"
    run ! grep -F 'evil' "$GITHUB_STEP_SUMMARY"
}

@test "preview, pending, replay and refusal preserve the entire fixture and issue no denied commands" {
    new_history
    seed_release v1.0.0
    push_batch minor
    protected_preview
    assert_read_only
    assert_success
    jq -e '.status=="preview"' <<<"$output"
    complete_release v1.1.0
    snapshot_tags
    change_request '.disposition={kind:"completed",before,after,tag:"v1.1.0",sha:.after}'
    protected_preview
    assert_read_only
    assert_success
    jq -e '.status=="replay"' <<<"$output"
    push_batch patch
    push_batch patch
    protected_preview
    assert_read_only
    assert_success
    jq -e '.status=="pending"' <<<"$output"
    push_batch missing
    protected_preview
    assert_read_only
    assert_failure 1
    jq -e '.status=="refused"' <<<"$output"
}

@test "one explicit svu increment per successful main push" {
    new_history
    seed_release v1.4.2
    while read -r expected impacts; do
        read -ra batch <<<"$impacts"
        push_batch "${batch[@]}"
        case $expected in
            v1.4.3) impact="patch"; winner=$(printf '%s\n' "${commits[@]}" | LC_ALL=C sort | head -1) ;;
            v1.5.0) impact=minor; winner=${commits[1]} ;;
            v2.0.0) impact=major; winner=${commits[0]} ;;
            v2.0.1) impact="patch"; winner=${commits[0]} ;;
        esac
        preview
        assert_success
        jq -e --arg winner "$winner" --arg bump "$impact" --arg version "$expected" \
            --slurpfile req "$request" '. == ($req[0] |
            {mode,repository,ref,before,after,status:"preview",winning_sha:$winner,
             winning_declaration:$bump,prior_release,proposed_version:$version,
             unresolved_predecessor:null,refusal_reason:null,invalid_ancestor_shas:[]})' <<<"$output"
        complete_release "$expected"
    done <<'CASES'
v1.4.3 patch patch patch
v1.5.0 patch minor patch
v2.0.0 major minor patch
v2.0.1 patch
CASES
}

@test "minor crosses nine numerically and outranks the previous tag" {
    new_history
    seed_release v1.9.9
    push_batch minor
    preview
    assert_success
    assert_equal "$(jq -r .proposed_version <<<"$output")" v1.10.0
    complete_release v1.10.0
    push_batch patch
    preview
    assert_success
    assert_equal "$(jq -r .proposed_version <<<"$output")" v1.10.1
}

@test "major cannot mask missing impact" {
    new_history
    seed_release v2.1.2
    push_batch major missing
    preview
    assert_refused 1
    jq -e '.winning_sha==null and .proposed_version==null' <<<"$output"
}

@test "annotated release uses the tag object for inventory and commit for history" {
    new_history
    seed_release v1.4.2 annotated
    oid=$(git rev-parse refs/tags/v1.4.2)
    sha=$(git rev-parse 'refs/tags/v1.4.2^{commit}')
    [[ $oid != "$sha" ]]
    push_batch minor
    git merge-base --is-ancestor "$sha" "$before"
    jq -e --arg oid "$oid" 'any(.tags[]; .ref=="refs/tags/v1.4.2" and .oid==$oid)' "$request"
    preview
    assert_success
    jq -e --arg sha "$sha" '.prior_release=={tag:"v1.4.2",sha:$sha} and
      .proposed_version=="v1.5.0"' <<<"$output"
    change_request ".tags[] |= if .oid==\"$oid\" then .oid=\"$sha\" else . end"
    preview
    assert_refused 2
}

@test "merged maintenance requires verified main endpoints" {
    new_history
    seed_release v2.0.0
    side=$(git commit-tree -p v1.0.0 -m backport 'HEAD^{tree}')
    git tag v1.0.1 "$side"
    git merge -q --no-ff "$side" -m merge
    complete_release v2.0.1
    push_batch patch
    preview
    assert_refused 2
    change_request ".main_releases=[{tag:\"v1.0.0\",sha:.activation.after},
        {tag:\"v2.0.0\",sha:\"$(git rev-parse v2.0.0)\"},.prior_release]"
    preview
    assert_success
    jq -e '.proposed_version=="v2.0.2"' <<<"$output"
    change_request 'del(.main_releases[1])'
    preview
    assert_refused 2
}

@test "explicit main history cannot hide a tagged predecessor on a merge's second parent" {
    new_history
    seed_release v1.0.0
    tagged=$(git commit-tree -p HEAD -m $'feat: change\n\nRelease-Bump: minor' 'HEAD^{tree}')
    git tag v1.0.1 "$tagged"
    git merge -q --no-ff "$tagged" -m $'fix: merge\n\nRelease-Bump: patch'
    push_batch patch
    change_request '.main_releases=[.prior_release]'
    preceding failed_checks "$(git rev-parse v1.0.0)" "$tagged"
    preceding failed_checks "$tagged" "$before"
    preview
    assert_refused 2
    jq -e '.refusal_reason=="invalid_release_history"' <<<"$output"
    # Either endpoint alone contradicts the baseline, even across a gap.
    cp "$request" "$request.orig"
    for i in 0 1; do
        jq "del(.predecessors[$i])" "$request.orig" > "$request"
        preview
        assert_refused 2
    done
}

@test "active history rejects missing, stale and contradictory evidence" {
    new_history
    seed_release v2.0.0
    push_batch patch
    cp "$request" "$request.orig"
    for edit in '.activation=null' '.activation.before=.activation.after' '.activation.after=.before' \
        '.prior_release=null' '.prior_release.sha=.after' '.prior_release={tag:"v1.0.0",sha:.activation.after}' \
        '.main_releases=[.prior_release]' '.main_releases=[]'; do
        jq "$edit" "$request.orig" > "$request"
        preview
        assert_refused 2
    done
    cp "$request.orig" "$request"
    git tag v2.0.2 "$before"
    snapshot_tags
    preview
    assert_refused 2
    git tag -d v2.0.2
    complete_release v1.9.9
    push_batch patch
    preview
    assert_refused 2
}

@test "isolated svu uses exact prior despite newer unrelated tags and refuses global collisions" {
    new_history
    seed_release v2.0.0
    side=$(git commit-tree -p v1.0.0 -m backport 'HEAD^{tree}')
    git tag v1.0.1 "$side"
    git tag v9.0.0 "$(git commit-tree -m unrelated 'HEAD^{tree}')"
    push_batch minor
    echo 'invalid: [' > .svu.yml
    export SVU_TAG_PATTERN=v9.0.0 SVU_TAG_PREFIX=bad
    preview
    assert_success
    jq -e '.proposed_version=="v2.1.0"' <<<"$output"
    git tag v2.1.0 "$side"
    snapshot_tags
    preview
    assert_refused 2
}

@test "svu must succeed with a single canonical increasing version" {
    new_history
    seed_release v1.4.2
    push_batch patch
    mkdir "$BATS_TEST_TMPDIR/shims"
    printf '#!/bin/bash\nexit 127\n' > "$BATS_TEST_TMPDIR/shims/svu"
    cp "$BATS_TEST_TMPDIR/shims/svu" "$BATS_TEST_TMPDIR/shims/asdf"
    chmod +x "$BATS_TEST_TMPDIR"/shims/*
    PATH="$BATS_TEST_TMPDIR/shims:$PATH" preview
    assert_refused 2
    for body in 'exit 127' 'echo v1.4.3; exit 1' 'echo v1.04.3' 'echo v1.4.2' \
        'echo v1.4.3; echo v1.4.4' 'printf "v1.4.3\0junk\n"' 'echo v1.4.3'; do
        cat > "$BATS_TEST_TMPDIR/svu" <<'BASH'
#!/bin/bash
if [[ $1 == --version ]]; then echo 'GitVersion:    3.4.4'; exit; fi
[[ $1 == patch && $2 == --tag.pattern && $3 == v1.4.2 ]] || exit 1
BASH
        echo "$body" >> "$BATS_TEST_TMPDIR/svu"
        chmod +x "$BATS_TEST_TMPDIR/svu"
        PATH="$BATS_TEST_TMPDIR:$PATH" preview
        if [[ $body == 'echo v1.4.3' ]]; then
            assert_success
        else
            assert_refused 2
        fi
    done
    cat > "$BATS_TEST_TMPDIR/svu" <<'BASH'
#!/bin/bash
if [[ $1 == --version ]]; then printf 'GitVersion: 3.4.4\0\n'; else echo v1.4.3; fi
BASH
    PATH="$BATS_TEST_TMPDIR:$PATH" preview
    assert_refused 2
}

assert_refused() {
    assert_failure "$1"
    jq -se 'length==1 and (.[0] | .status=="refused" and .proposed_version==null
        and (.refusal_reason | type=="string"))' <<<"$output"
    [[ -n $stderr ]]
}

@test "first push validates major without incrementing activation" {
    new_history
    push_batch major patch
    change_request '.mode="activate" | .activation={before,after}'
    preview
    assert_success
    jq -e '.status=="preview" and .winning_declaration=="major" and
      .prior_release==null and .proposed_version=="v1.0.0"' <<<"$output"
    change_request 'del(.tags)'
    preview
    assert_refused 2
}

@test "repeated hypothetical pushes retain the smallest winning SHA and ignore aliases" {
    new_history
    push_batch minor patch minor
    for name in other $'other\xc2\xa0tag' v1 v1.2 v1.2.3-rc1 v01.2.3 v1.02.3 v1.2.03 v1.2.3+build; do
        git tag "$name"
    done
    snapshot_tags
    winner=$(printf '%s\n' "${commits[0]}" "${commits[2]}" | LC_ALL=C sort | head -1)
    preview
    assert_success
    jq -e --arg winner "$winner" --slurpfile req "$request" '. == ($req[0] |
        {mode,repository,ref,before,after,status:"preview",winning_sha:$winner,
         winning_declaration:"minor",prior_release:null,proposed_version:"v1.0.0",
         unresolved_predecessor:null,refusal_reason:null,invalid_ancestor_shas:[]})' <<<"$output"
    first=$output
    preview
    assert_success
    assert_output "$first"
}

@test "invalid declarations through the last commit refuse activation without a partial winner" {
    new_history
    push_batch major missing missing
    change_request '.mode="activate" | .activation={before,after}'
    preview
    assert_refused 1
    jq -e --arg a "${commits[1]}" --arg b "$after" '.winning_sha==null and
        .winning_declaration==null and (.invalid_ancestor_shas|sort)==([$a,$b]|sort)' <<<"$output"
}

@test "invalid SHA lists larger than one command argument survive refusal intact" {
    new_history
    push_batch patch
    seq -f '%040g' 1 4096 > "$BATS_TEST_TMPDIR/expected"
    cat >> scripts/ci/push-range.sh <<'BASH'
validate_range() {
    cp "$BATS_TEST_TMPDIR/expected" "$4/invalid"
    return 1
}
BASH
    preview
    assert_refused 1
    jq -e --rawfile expected "$BATS_TEST_TMPDIR/expected" '
        .refusal_reason=="invalid_messages" and
        .invalid_ancestor_shas==($expected | split("\n")[:-1])' <<<"$output"
}

@test "two merges validate shared side history once, including invalid side commits and winning merge" {
    new_history
    # shellcheck disable=SC2016 # Expand inside the fixture validator.
    sed -i '2i printf "%s\\n" "$3" >> "$BATS_TEST_TMPDIR/seen"' scripts/validate-commit-message.sh
    git checkout -q --detach
    push_batch minor patch
    shared=${commits[0]}
    side=$after
    git checkout -q --detach "$shared"
    push_batch minor
    other=$after
    git checkout -q main
    push_batch patch
    git merge -q --no-ff "$side" -m $'feat: merge side\n\nRelease-Bump: patch'
    git merge -q --no-ff "$other" -m $'feat: merge other\n\nRelease-Bump: major'
    tip=$(git rev-parse HEAD)
    change_request ".after=\"$tip\""
    preview
    assert_success
    jq -e '.winning_sha==.after and .winning_declaration=="major"' <<<"$output"
    diff <(git rev-list "$before..$tip" | sort) <(sort "$BATS_TEST_TMPDIR/seen")
    git checkout -q --detach "$shared"
    push_batch missing
    bad=$after
    git checkout -q main
    git merge -q --no-ff "$bad" -m $'feat: merge bad\n\nRelease-Bump: major'
    change_request ".before=\"$boundary\" | .after=\"$(git rev-parse HEAD)\""
    preview
    assert_refused 1
    jq -e --arg bad "$bad" '.invalid_ancestor_shas==[$bad] and .winning_sha==null' <<<"$output"
}

@test "only one typed original main push with distinct full commit IDs qualifies" {
    new_history
    push_batch patch
    cp "$request" "$request.orig"
    for filter in '.created=true' '.deleted=true' '.forced=true' '.created="false"' \
        '.event="workflow_dispatch"' '.ref="refs/heads/topic"' 'del(.forced)' \
        '.repository=[]' '.tags={}' '.predecessors=null' '.before=.after' \
        '.before="0"*40' '.after="0"*40' '.before="a"*40' '.after="a"*40' \
        '.before |= .[:9]' '.after |= .[:9]' 'del(.before)' 'del(.after)' '.,.' 'empty'; do
        jq "$filter" "$request.orig" > "$request"
        preview
        assert_refused 2
    done
}

@test "checkout, forward ancestry and boundary must agree" {
    new_history
    push_batch patch
    git checkout -q --detach "$boundary"
    preview
    assert_refused 2
    git checkout -q main
    divergent=$(git commit-tree -p "$boundary" -m divergent 'HEAD^{tree}')
    change_request ".before=\"$divergent\""
    preview
    assert_refused 2
    jq -e '.refusal_reason=="non_forward_history"' <<<"$output"
    root=$(git commit-tree -m orphan 'HEAD^{tree}')
    change_request ".before=\"$root\""
    preview
    assert_refused 2
    git merge -q --allow-unrelated-histories "$root" -m $'feat: join\n\nRelease-Bump: minor'
    change_request ".after=\"$(git rev-parse HEAD)\""
    preview
    assert_refused 2
}

@test "shallow, grafted and missing parent histories cannot bootstrap" {
    new_history
    push_batch minor patch
    echo "${commits[0]}" > .git/shallow
    preview
    assert_refused 2
    rm .git/shallow
    mkdir -p .git/info
    echo "$after $before" > .git/info/grafts
    preview
    assert_refused 2
    rm .git/info/grafts
    rm ".git/objects/${commits[0]:0:2}/${commits[0]:2}"
    preview
    assert_refused 2
}

@test "activation requires exact approval and active mode never bootstraps" {
    new_history
    push_batch patch
    change_request '.mode="activate" | .activation={before,after:.before}'
    preview
    assert_refused 2
    change_request '.mode="active" | .activation=null'
    preview
    assert_refused 2
    change_request '.mode="preview" | .prior_release={tag:"v1.0.0",sha:.before}'
    preview
    assert_refused 2
}

@test "annotated inventory compares direct OIDs before recording peeled commits" {
    new_history
    push_batch patch
    git tag -a v1.4.2 -m 'U24 release' HEAD
    oid=$(git rev-parse refs/tags/v1.4.2)
    sha=$(git rev-parse 'refs/tags/v1.4.2^{commit}')
    [[ $oid != "$sha" ]]
    snapshot_tags
    source scripts/ci/release-history.sh
    verify_inventory "$request" "$BATS_TEST_TMPDIR"
    assert_equal "$(cat "$BATS_TEST_TMPDIR/releases")" $'v1.4.2\t'"$sha"
    change_request ".tags[0].oid=\"$sha\""
    run --separate-stderr verify_inventory "$request" "$BATS_TEST_TMPDIR"
    assert_failure
}

@test "duplicate, missing, extra, noncommit and unexpected canonical releases refuse bootstrap" {
    new_history
    push_batch patch
    git tag v1.0.0
    preview
    assert_refused 2
    snapshot_tags
    preview
    assert_refused 2
    source scripts/ci/release-history.sh
    change_request '.tags += .tags'
    run --separate-stderr verify_inventory "$request" "$BATS_TEST_TMPDIR"
    assert_failure
    git tag -d v1.0.0
    change_request '.tags |= .[:1]'
    preview
    assert_refused 2
    git tag -a v1.0.0 -m tree 'HEAD^{tree}'
    snapshot_tags
    run --separate-stderr verify_inventory "$request" "$BATS_TEST_TMPDIR"
    assert_failure
}

@test "failed empty tag enumeration cannot enable bootstrap" {
    new_history
    push_batch patch
    export REAL_GIT
    REAL_GIT=$(command -v git)
    cat > "$BATS_TEST_TMPDIR/git" <<'BASH'
#!/usr/bin/env bash
[[ $1 != for-each-ref ]] || exit 128
exec "$REAL_GIT" "$@"
BASH
    chmod +x "$BATS_TEST_TMPDIR/git"
    PATH="$BATS_TEST_TMPDIR:$PATH" preview
    assert_refused 2
}

ordered_builds() {
    new_history
    seed_release v1.4.2
    push_batch minor
    cp "$request" "$request.a"
    start=$before; a=$after
    push_batch patch
    b=$after
    preceding pending "$start" "$a"
    cp "$request" "$request.b"
    preview
    assert_success
    jq -e --arg a "$a" --arg start "$start" '.status=="pending" and
        .unresolved_predecessor=={before:$start,after:$a} and .proposed_version==null' <<<"$output"

    git checkout -q --detach "$a"
    cp "$request.a" "$request"
    preview
    assert_success
    jq -e '.proposed_version=="v1.5.0"' <<<"$output"
    cp "$request.b" "$request"
    if [[ $1 == pass ]]; then
        complete_release v1.5.0
        change_request ". + $(cat "$request.history") | .predecessors=[]"
        winner=$b; version=v1.5.1
    else
        change_request '.predecessors[0].outcome="failed_checks"'
        winner=$a; version=v1.5.0
    fi
    git checkout -q --detach "$b"
    snapshot_tags
    preview
    assert_success
    jq -e --arg winner "$winner" --arg version "$version" '
        .winning_sha==$winner and .proposed_version==$version' <<<"$output"
    if [[ $2 == pass ]]; then complete_release "$version"; fi
    assert_equal "$(git tag --list 'v1.5.*')" "$3"
}

@test "B waits for A and increments its completed minor" { ordered_builds pass pass $'v1.5.0\nv1.5.1'; }
@test "B waits for A and carries a failed minor" { ordered_builds fail pass v1.5.0; }
@test "failed B leaves only successful A released" { ordered_builds pass fail v1.5.0; }
@test "failed A and B leave no release" { ordered_builds fail fail ''; }

@test "gaps and publication wait, contradictory ranges and unknown outcomes refuse" {
    new_history
    seed_release v1.4.2
    push_batch minor
    start=$before; a=$after
    push_batch patch
    preview
    assert_success
    jq -e '.status=="pending" and .unresolved_predecessor.after==.before and
        .proposed_version==null' <<<"$output"
    preceding awaiting_publication "$start" "$a"
    preview
    assert_success
    jq -e '.status=="pending" and .proposed_version==null' <<<"$output"
    cp "$request" "$request.orig"
    for edit in '.outcome="unknown"' '.outcome="invalid_messages"' '.after=.before' \
        '{before:.after,after:.before,outcome}' '.repository="wrong/repo"'; do
        jq ".predecessors[0] |= ($edit)" "$request.orig" > "$request"
        preview
        assert_refused 2
    done
    cp "$request.orig" "$request"
    preceding failed_checks "$start" "$a"
    preview
    assert_refused 2
}

@test "invalid push fails independently and compliant recovery keeps valid impact only" {
    new_history
    seed_release v1.4.2
    push_batch minor missing
    start=$before; bad=$after; good=${commits[0]}
    cp "$request" "$request.a"
    preview
    assert_refused 1
    jq -e '.refusal_reason=="invalid_messages" and .invalid_ancestor_shas==[.after]' <<<"$output"
    push_batch patch
    preceding invalid_messages "$start" "$bad"
    preview
    assert_success
    jq -e --arg bad "$bad" --arg good "$good" '.invalid_ancestor_shas==[$bad] and
        .winning_sha==$good and .proposed_version=="v1.5.0"' <<<"$output"
    change_request '.predecessors[0].outcome="failed_checks"'
    preview
    assert_refused 2

    complete_release v1.5.0
    git checkout -q --detach "$bad"
    cp "$request.a" "$request"
    snapshot_tags
    change_request ".disposition={kind:\"included\",before,after,tag:\"v1.5.0\",sha:\"$after\"}"
    preview
    assert_refused 1
    [[ $stderr == *"$bad"* ]]
    jq -e --arg b "$after" '.refusal_reason=="already_included" and
        .covering_release=={tag:"v1.5.0",sha:$b} and .winning_sha==null and
        .invalid_ancestor_shas==[.after]' <<<"$output"
    change_request '.disposition.tag="v1.4.2"'
    preview
    assert_refused 2
    jq -e '.refusal_reason=="invalid_completion" and (has("covering_release")|not) and
        .invalid_ancestor_shas==[.after]' <<<"$output"
}

@test "partial failed-range walks cannot supply a winner" {
    new_history
    seed_release v1.4.2
    push_batch major
    start=$before; a=$after
    push_batch patch
    preceding failed_checks "$start" "$a"
    export HISTORICAL=$a
    printf '#!/bin/bash\nREAL_GIT=%q\n' "$(command -v git)" > "$BATS_TEST_TMPDIR/git"
    cat >> "$BATS_TEST_TMPDIR/git" <<'BASH'
if [[ $1 == rev-list && $2 == "$HISTORICAL" && $# == 4 ]]; then
    echo "$HISTORICAL"
    echo partial >&2
    exit 128
fi
exec "$REAL_GIT" "$@"
BASH
    chmod +x "$BATS_TEST_TMPDIR/git"
    PATH="$BATS_TEST_TMPDIR:$PATH" preview
    assert_refused 2
    assert_regex "$stderr" partial
}

@test "activation replays its original tuple after newer releases" {
    new_history
    seed_release v1.0.0
    change_request '.mode="active" | .activation={before,after} |
        .disposition={kind:"completed",before,after,tag:"v1.0.0",sha:.after}'
    cp "$request" "$request.a"
    push_batch minor
    complete_release v1.1.0
    git checkout -q --detach v1.0.0
    cp "$request.a" "$request"
    snapshot_tags
    preview
    assert_success
    jq -e '.status=="replay" and .prior_release==null and .winning_sha==.after and
        .proposed_version=="v1.0.0"' <<<"$output"
    change_request '.mode="activate"'
    preview
    assert_success
    jq -e '.status=="replay" and .proposed_version=="v1.0.0"' <<<"$output"
    change_request '.disposition.before=.after'
    preview
    assert_refused 2
}

@test "consecutive failures fold once, replay the original winner and refuse historical retries" {
    new_history
    seed_release v1.4.2
    push_batch major
    start=$before; a=$after
    cp "$request" "$request.a"
    push_batch minor
    b=$after
    push_batch patch
    c=$after
    preceding failed_checks "$start" "$a"
    preceding failed_checks "$a" "$b"
    preview
    assert_success
    jq -e --arg a "$a" '.winning_sha==$a and .proposed_version=="v2.0.0"' <<<"$output"
    cp "$request" "$request.c"
    complete_release v2.0.0 annotated
    push_batch patch
    complete_release v2.0.1
    later=$after
    git checkout -q --detach "$c"
    cp "$request.c" "$request"
    snapshot_tags
    preview
    assert_refused 2
    change_request '.disposition={kind:"completed",tag:"v2.0.0",sha:.after,before,after}'
    preview
    assert_success
    jq -e --arg a "$a" --arg c "$c" '.status=="replay" and .after==$c and
        .prior_release.tag=="v1.4.2" and .winning_sha==$a and .proposed_version=="v2.0.0"' <<<"$output"
    change_request '.predecessors=[]'
    preview
    assert_refused 2
    git checkout -q --detach "$a"
    cp "$request.a" "$request"
    snapshot_tags
    preview
    assert_refused 2
    change_request ".disposition={kind:\"included\",tag:\"v2.0.0\",sha:\"$c\",before,after}"
    preview
    assert_refused 1
    jq -e --arg c "$c" '.refusal_reason=="already_included" and
        .covering_release=={tag:"v2.0.0",sha:$c}' <<<"$output"
    preceding pending "$a" "$start"
    preview
    assert_refused 2
    change_request '.predecessors=[]'
    change_request ".disposition += {tag:\"v2.0.1\",sha:\"$later\"}"
    preview
    assert_refused 2
}

@test "current merge can exclude confirmed maintenance but cannot conceal a main completion" {
    new_history
    seed_release v2.0.0
    side=$(git commit-tree -p v1.0.0 -m 'fix: backport' -m 'Release-Bump: patch' 'HEAD^{tree}')
    git tag v1.0.1 "$side"
    push_batch patch
    first=$after
    git merge -q --no-ff "$side" -m $'fix: merge\n\nRelease-Bump: patch'
    change_request ".after=\"$(git rev-parse HEAD)\""
    preview
    assert_refused 2
    change_request '.main_releases=[{tag:"v1.0.0",sha:.activation.after},.prior_release]'
    preview
    assert_success
    jq -e '.proposed_version=="v2.0.1"' <<<"$output"
    git tag v2.0.5 "$first"
    snapshot_tags
    preview
    assert_refused 2
}
