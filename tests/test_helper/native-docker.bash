#!/usr/bin/env bash
set -euo pipefail
jq -cn --args '{argv:$ARGS.positional}' -- "$@" >> "$EVENTS"
case $1 in
    buildx)
        [[ $2 == build ]]
        for arg in "$@"; do
            case $arg in
                type=oci,*dest=*) dir=${arg##*dest=} ;;
                ghcr.io/cwimmer/devcontainer:latest=oci-layout://*) context=${arg##*@} ;;
            esac
        done
        tag=$(basename "$(dirname "$dir")")
        if [[ $tag != latest ]]; then
            [[ -e $F/base-pass && $context == "$PARENT" ]]
            touch "$F/$tag.started"
            for ((i=0;i<200;i++)); do
                if [[ -e $F/opencode.started && -e $F/opencode2.started ]]; then break; fi
                sleep 0.02
            done
            ((i<200))
            [[ $FAULT != child-build-failed || $tag != opencode ]]
        fi
        cp -r "$F/$tag" "$dir"
        echo CACHED
        ;;
    load)
        tmp=$(mktemp -d "$F/load.XXXX")
        tar -xf - -C "$tmp" index.json
        ref=$(jq -r '.manifests[0].annotations["io.containerd.image.name"]' "$tmp/index.json")
        jq -r '.manifests[0].digest' "$tmp/index.json" > "$F/${ref##*/}"
        ;;
    image)
        [[ $2 == inspect ]]
        if [[ $3 == --format ]]; then
            [[ $4 == '{{.Id}}' && $5 == "$V2" ]]
            echo "$V2"
            exit
        fi
        id=$3
        if [[ $id == native-ci:* ]]; then id=$(cat "$F/$id"); fi
        cat "$F/$id.json"
        ;;
    run)
        [[ "$2 $3" == "--rm --pull=never" ]]
        case " $* " in
            *" $PARENT bash /repo/tests/run-image-tests.sh ")
                [[ $FAULT != base-failed ]]
                touch "$F/base-pass" ;;
            *" $V1 opencode --version ")
                case $FAULT in
                    v1-missing) exit 125 ;;
                    v1-nonzero) exit 42 ;;
                    v1-empty) exit 0 ;;
                    v1-wrong-version) echo 99.0.0 ;;
                    *) echo "v$V1_PIN" ;;
                esac ;;
            *" $V2 cat /usr/local/share/asdf-tool-versions ") [[ $FAULT != v2-failed ]] ;;
            *" $V2 opencode --version ") echo "$V2_PIN" ;;
            *) exit 41 ;;
        esac ;;
    *) exit 43 ;;
esac
