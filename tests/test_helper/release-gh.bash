#!/usr/bin/env bash
set -euo pipefail

[[ ${GH_TOKEN:-} == fixture-token && $# == 7 && $1 == api && $2 == --hostname &&
    $3 == github.com && $4 == --include && $5 == --method && $6 == GET ]] || exit 98
endpoint=$7
# Accept only the fixed read-only REST endpoints used by the fixture.
api=repos/cwimmer/devcontainer
canonical=repositories/895132679
activity='activity?direction=desc&per_page=100&ref=refs%2Fheads%2Fmain'
link=
link_header=
emit() {
    printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n'
    if [[ -n $link ]]; then printf 'Link: <%s>; rel="next"\r\n' "$link"; fi
    if [[ -n $link_header ]]; then printf '%s\r\n' "$link_header"; fi
    printf '\r\n'
    cat "$FIXTURE_API/$1"
}

printf '%s\n' "$endpoint" >> "$GH_LOG"
case $endpoint in
    "$api") emit repository ;;
    "$api/$activity")
        link="https://api.github.com/$canonical/$activity&after=fixture%3D"
        case $CASE_NAME in
            blank_activity_link) link=; link_header='Link: ' ;;
            activity_last_without_next) link_header="Link: <$link>; rel=\"last\""; link= ;;
        esac
        emit activity-first
        ;;
    "$canonical/$activity&after=fixture%3D")
        case $CASE_NAME in
            cursor_cycle) link="https://api.github.com/$api/$activity&after=fixture%3D" ;;
            lost_page)
                printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n[]\n'
                exit 0
                ;;
        esac
        emit activity-second
        ;;
    "$api/actions/runs/$GITHUB_RUN_ID/attempts/2/jobs?per_page=100")
        if [[ $CASE_NAME == two_pages ]]; then
            link="https://api.github.com/$canonical/actions/runs/$GITHUB_RUN_ID/attempts/2/jobs?per_page=100&page=2"
            link_header="Link: <$link>; rel=\"last\""
        fi
        emit "jobs-$GITHUB_RUN_ID-2"
        ;;
    "$canonical/actions/runs/$GITHUB_RUN_ID/attempts/2/jobs?per_page=100&page=2")
        [[ $CASE_NAME == two_pages ]] || exit 98
        link_header="Link: <https://api.github.com/$canonical/actions/runs/$GITHUB_RUN_ID/attempts/2/jobs?per_page=100&page=1>; rel=\"prev\""
        emit "jobs-$GITHUB_RUN_ID-2-next"
        ;;
    *)
        list="^$api/actions/workflows/image-build\\.yaml/runs\\?event=push&branch=main&head_sha=([a-f0-9]{40})&per_page=100$"
        attempts="^$api/actions/runs/([0-9]+)/attempts/([0-9]+)(/jobs\\?per_page=100)?$"
        run="^$api/actions/runs/([0-9]+)$"
        if [[ $endpoint =~ $list ]]; then
            emit "list-${BASH_REMATCH[1]}"
        elif [[ $endpoint =~ $attempts ]]; then
            kind=attempt
            if [[ -n ${BASH_REMATCH[3]} ]]; then kind='jobs'; fi
            emit "$kind-${BASH_REMATCH[1]}-${BASH_REMATCH[2]}"
        elif [[ $endpoint =~ $run ]]; then
            emit "run-${BASH_REMATCH[1]}"
        else
            printf 'unexpected gh endpoint: %s\n' "$endpoint" >&2
            exit 98
        fi
        ;;
esac
