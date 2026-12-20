#!/usr/bin/env bash
# The checkout needs YAML 1.2, but the image-seeded venv must stay unchanged.
set -euo pipefail
version=3.4.3
root=${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-workflow-parser
[[ $root == /* && ! -L $root ]] || { echo "Unsafe parser cache: $root" >&2; exit 1; }
dir=$root/$version
parser=$dir/bin/yq
export PYTHONDONTWRITEBYTECODE=1

probe() {
    [[ ! -L $dir && ! -L $dir/bin && ! -L $parser && -x $parser ]] &&
        [[ $("$parser" --version) == "yq $version" ]] &&
        printf 'on: push\nenabled: false\n' | "$parser" '.' |
            jq -e '.on=="push" and .enabled==false' >/dev/null
}

case ${1:-} in
    check)
        if [[ ! -f $dir/.ready ]] || ! probe; then
            echo "Missing or broken workflow parser. Run bash scripts/ci/workflow-parser.sh setup" >&2
            exit 1
        fi
        echo "$parser"
        ;;
    setup)
        for tool in jq flock python3; do
            command -v "$tool" >/dev/null || { echo "$tool required for workflow parser" >&2; exit 1; }
        done
        python3 -m venv --help >/dev/null
        mkdir -p "$root"
        [[ ! -L $root/.lock ]]
        exec 9>>"$root/.lock"
        flock 9
        if [[ -f $dir/.ready ]] && probe; then exit 0; fi
        [[ ! -L $dir ]] || { echo "Unsafe parser environment: $dir" >&2; exit 1; }
        rm -rf -- "$dir"
        python3 -m venv "$dir"
        "$dir/bin/python" -m pip install "yq==$version" >&2
        probe
        touch "$dir/.ready"
        ;;
    *) echo "usage: $0 setup|check" >&2; exit 2 ;;
esac
