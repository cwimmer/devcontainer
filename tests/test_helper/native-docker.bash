#!/usr/bin/env bash
set -euo pipefail
jq -cn --args '{argv:$ARGS.positional}' -- "$@" >> "$EVENTS"
case $1 in
    buildx)
        [[ $2 == build ]]
        shift 2
        while (($#)); do
            case $1 in
                --file) file=$2; shift ;;
                --tag) tag=$2; shift ;;
                --build-context) context=$2; shift ;;
                --output) dir=${2##*dest=}; shift ;;
            esac
            shift
        done
        edition=$(basename "$(dirname "$dir")")
        case $edition in
            base) [[ $file == Dockerfile && $tag == ghcr.io/cwimmer/devcontainer:local-base ]] ;;
            opencode1) [[ $file == Dockerfile.OpenCode && $tag == ghcr.io/cwimmer/devcontainer-opencode1:local-opencode1 ]] ;;
            opencode2) [[ $file == Dockerfile.OpenCode2 && $tag == ghcr.io/cwimmer/devcontainer-opencode2:local-opencode2 ]] ;;
            *) exit 44 ;;
        esac
        if [[ $edition != base ]]; then
            [[ -e $F/base-pass && $context == "ghcr.io/cwimmer/devcontainer:latest=oci-layout://$OUT/base/oci@$PARENT" ]]
            touch "$F/$edition.started"
            for ((i=0;i<200;i++)); do
                if [[ -e $F/opencode1.started && -e $F/opencode2.started ]]; then break; fi
                sleep 0.02
            done
            ((i<200))
            [[ $FAULT != child-build-failed || $edition != opencode1 ]]
        fi
        cp -R "$F/$edition" "$dir"
        echo '#1 CACHED'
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
