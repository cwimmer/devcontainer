#!/usr/bin/env bash
set -euo pipefail

if [[ ${0##*/} == curl ]]; then
    [[ $# == 13 ]] || exit 98
    [[ $* == '-q --fail --silent --proto =https --max-time 60 --output '* &&
        ( $9 == "$D"/.artifacts.*/* || $9 == "$D"/verified-artifacts.*/* ||
          $9 == "$D"/.publish.*/recheck/.artifacts.*/* ||
          $9 == "$D"/.recovery.*/state/.artifacts.*/* ||
          $9 == "$D"/.recovery.*/state/verified-artifacts.*/* ||
          $9 == "$D"/.publish.*/recheck/verified-artifacts.*/* ) ]] || exit 98
    output=$9
    shift 9
    # Authenticated request never follows a redirect; the second request
    # is issued without an Authorization header.
    IFS= read -r url
    if [[ $1 == --dump-header && $2 == - && $3 == --config && $4 == - ]]; then
        IFS= read -r authorization
        [[ $authorization == 'header = "Authorization: Bearer fixture-token"' ]] || exit 98
        ! IFS= read -r || exit 98
        pattern='^url = "https://api.github.com/repos/cwimmer/devcontainer/(actions/jobs/[0-9]+/steps/[0-9]+/logs|actions/artifacts/[0-9]+/zip)"$'
        [[ $url =~ $pattern ]] || exit 98
        endpoint=${BASH_REMATCH[1]}
        printf 'repos/cwimmer/devcontainer/%s\n' "$endpoint" >> "$GH_LOG"
        if [[ $endpoint =~ jobs/([0-9]+)/steps/([0-9]+)/logs ]]; then
            file="log-${BASH_REMATCH[1]}-${BASH_REMATCH[2]}"
            [[ -f $FIXTURE_API/$file ]] || exit 22
        elif [[ $endpoint =~ artifacts/([0-9]+)/zip ]]; then
            file="zip-${BASH_REMATCH[1]}"
        else
            exit 98
        fi
        : > "$output"
        printf 'HTTP/2 302\r\nLocation: https://download.invalid/%s?sig=fixture\r\n\r\n' "$file"
    elif [[ $1 == --write-out && $2 == '%{http_code}' && $3 == --config && $4 == - ]]; then
        ! IFS= read -r || exit 98
        pattern='^url = "https://download.invalid/(log-[0-9]+-[0-9]+|zip-[0-9]+)\?sig=fixture"$'
        [[ $url =~ $pattern ]] || exit 98
        cp "$FIXTURE_API/${BASH_REMATCH[1]}" "$output" 2>/dev/null || exit 22
        printf '200'
    else
        exit 98
    fi
    exit
fi

if [[ ${GH_TOKEN:-} == fixture-token && $# == 4 && $* == 'auth token --hostname github.com' ]]; then
    printf '%s\n' "$GH_TOKEN"
    exit
fi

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

after_recovery_send() {
    [[ ${RECOVERY_DRIFT-} == "$1" && -n ${RECOVERY_DRIFT_REF-} ]] &&
        grep -Fxq -- "$RECOVERY_DRIFT_REF" "$REG/manifest.writes"
}

printf '%s\n' "$endpoint" >> "$GH_LOG"
case $endpoint in
    "$api") emit repository ;;
    "$api/rulesets?includes_parents=true&per_page=100")
        if after_recovery_send policy; then emit rulesets-after-send; else emit rulesets; fi ;;
    "$api/rulesets/17") emit ruleset-17 ;;
    "$api/actions/workflows/image-build.yaml/runs?status="*"&per_page=100")
        state=${endpoint#*status=}
        state=${state%&per_page=100}
        [[ $state =~ ^(queued|in_progress|requested|pending|waiting)$ ]] || exit 98
        if [[ $state == queued ]] && after_recovery_send queue; then
            emit queued-after-send
            exit
        fi
        printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n'
        jq -sc --arg status "$state" 'map(select(.status==$status)) |
            {workflow_runs:.,total_count:length}' "$FIXTURE_API"/run-[0-9]*
        ;;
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
        artifacts="^$api/actions/runs/([0-9]+)/artifacts\\?per_page=100$"
        artifacts_next="^$canonical/actions/runs/([0-9]+)/artifacts\\?per_page=100&page=2$"
        if [[ $endpoint =~ $list ]]; then
            emit "list-${BASH_REMATCH[1]}"
        elif [[ $endpoint =~ $attempts ]]; then
            kind=attempt
            if [[ -n ${BASH_REMATCH[3]} ]]; then kind='jobs'; fi
            emit "$kind-${BASH_REMATCH[1]}-${BASH_REMATCH[2]}"
        elif [[ $endpoint =~ $run ]]; then
            emit "run-${BASH_REMATCH[1]}"
        elif [[ $endpoint =~ $artifacts ]]; then
            id=${BASH_REMATCH[1]}
            if [[ $CASE_NAME == paged_artifacts && $id == "$GITHUB_RUN_ID" ]]; then
                link="https://api.github.com/$canonical/actions/runs/$id/artifacts?per_page=100&page=2"
            fi
            emit "artifacts-$id"
        elif [[ $endpoint =~ $artifacts_next && $CASE_NAME == paged_artifacts ]]; then
            emit "artifacts-${BASH_REMATCH[1]}-next"
        else
            printf 'unexpected gh endpoint: %s\n' "$endpoint" >&2
            exit 98
        fi
        ;;
esac
