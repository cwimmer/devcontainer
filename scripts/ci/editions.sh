#!/usr/bin/env bash

editions=(base opencode1 opencode2)
declare -A recipe=(
    [base]=Dockerfile [opencode1]=Dockerfile.OpenCode [opencode2]=Dockerfile.OpenCode2
)
declare -A primary_repo=(
    [base]=ghcr.io/cwimmer/devcontainer
    [opencode1]=ghcr.io/cwimmer/devcontainer-opencode1
    [opencode2]=ghcr.io/cwimmer/devcontainer-opencode2
)
declare -A primary_tag=([base]=latest [opencode1]=latest [opencode2]=latest)
declare -A legacy_repo=(
    [base]='' [opencode1]=ghcr.io/cwimmer/devcontainer [opencode2]=ghcr.io/cwimmer/devcontainer
)
declare -A legacy_tag=([base]='' [opencode1]=opencode [opencode2]=opencode2)

validate_editions() {
    local edition name ref
    local -A seen=()
    [[ ${#editions[@]} == 3 && ${editions[0]-} == base &&
        ${editions[1]-} == opencode1 && ${editions[2]-} == opencode2 ]] || return 1
    for name in recipe primary_repo primary_tag legacy_repo legacy_tag; do
        local -n map=$name
        [[ ${#map[@]} == 3 ]] || return 1
        for edition in base opencode1 opencode2; do
            [[ -v map[$edition] ]] || return 1
        done
    done
    [[ -z ${legacy_repo[base]} && -z ${legacy_tag[base]} ]] || return 1
    for edition in base opencode1 opencode2; do
        [[ -n ${recipe[$edition]} && -n ${primary_repo[$edition]} &&
            -n ${primary_tag[$edition]} ]] || return 1
        ref=${primary_repo[$edition]}:${primary_tag[$edition]}
        [[ ! -v seen[$ref] ]] || return 1
        seen[$ref]=1
        if [[ $edition != base ]]; then
            [[ -n ${legacy_repo[$edition]} && -n ${legacy_tag[$edition]} ]] || return 1
            ref=${legacy_repo[$edition]}:${legacy_tag[$edition]}
            [[ ! -v seen[$ref] ]] || return 1
            seen[$ref]=1
        fi
    done
}

repositories_for() {
    local edition=$1
    case $edition in
        base|opencode1|opencode2) ;;
        *) echo "Unknown edition: $edition" >&2; return 1 ;;
    esac
    printf '%s\n' "${primary_repo[$edition]}"
    if [[ -n ${legacy_repo[$edition]} ]]; then
        printf '%s\n' "${legacy_repo[$edition]}"
    fi
}

promotion_refs() {
    local edition
    validate_editions || return 1
    for edition in opencode1 opencode2 base; do
        printf '%s\t%s:%s\n' "$edition" "${primary_repo[$edition]}" "${primary_tag[$edition]}" || return
    done
    for edition in opencode1 opencode2; do
        printf '%s\t%s:%s\n' "$edition" "${legacy_repo[$edition]}" "${legacy_tag[$edition]}" || return
    done
}

# Publish only canonical tags. Legacy destinations remain in graph verification.
release_refs() {
    local version=$1 tag edition
    [[ $version =~ ^v(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}$ ]] || return 1
    validate_editions || return 1
    local tags=("$version" "${version%.*}" "${version%%.*}")
    if [[ $GITHUB_REF == refs/heads/main ]]; then tags+=(latest); fi
    for tag in "${tags[@]}"; do
        for edition in opencode1 opencode2 base; do
            printf '%s\t%s:%s\n' "$edition" "${primary_repo[$edition]}" "$tag" || return
        done
    done
}
