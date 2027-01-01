setup_image_build() {
    IMAGE_REPO="$BATS_TEST_TMPDIR/image build repo"
    IMAGE_LOG="$BATS_TEST_TMPDIR/image docker calls.jsonl"
    IMAGE_BIN="$BATS_TEST_TMPDIR/image docker bin"
    mkdir -p "$IMAGE_REPO/scripts" "$IMAGE_BIN"
    mkdir -p "$IMAGE_REPO/scripts/ci"
    cp "$REPO_ROOT/scripts/local-image.sh" "$IMAGE_REPO/scripts/"
    cp "$REPO_ROOT/scripts/ci/editions.sh" "$IMAGE_REPO/scripts/ci/"
    cat > "$IMAGE_REPO/scripts/ci/identity.sh" <<'SH'
if [[ $1 == load ]]; then
    docker tag "$(jq -r .manifest.digest "$3")" "$4"
else
    bash "$IMAGE_REPO/scripts/ci/ancestry.sh" "$@"
fi
SH
    cp "$REPO_ROOT/scripts/ci/identity.sh" "$IMAGE_REPO/scripts/ci/ancestry.sh"
    # The OCI suite verifies real graphs. Give each local platform a distinct record.
    cat > "$IMAGE_REPO/scripts/ci/oci.sh" <<'SH'
if [[ $3 == base && ${BAD_BASE-} == true ]]; then exit 1; fi
jq -n --arg arch "$4" --arg image "$3" '{arch:$arch,image:$image,
  manifest:{digest:("sha256:"+$arch)},materials:[("sha256:"+$arch)],
  layers:[{digest:$arch}],diff_ids:[$arch]}'
SH

    local file
    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2 Makefile; do
        if [[ -f "$REPO_ROOT/$file" ]]; then
            cp "$REPO_ROOT/$file" "$IMAGE_REPO/$file"
        fi
    done
    if [[ -f "$REPO_ROOT/scripts/verify-opencode2.sh" ]]; then
        cp "$REPO_ROOT/scripts/verify-opencode2.sh" "$IMAGE_REPO/scripts/"
    fi
    install -m 0755 -- "$REPO_ROOT/tests/test_helper/image-docker.bash" "$IMAGE_BIN/docker" || return
    : > "$IMAGE_LOG" || return

    export IMAGE_REPO IMAGE_LOG IMAGE_BIN
    export PATH="$IMAGE_BIN:$PATH"
    unset IMAGE_FAIL IMAGE_ID IMAGE_VERSION_OUTPUT IMAGE_VERSION_STATUS IMAGE_BATS_STATUS
}

assert_image_trace() {
    local expected=$1 file
    # jq replaces invalid UTF-8 bytes when reading text. Require a lossless read.
    for file in "$expected" "$IMAGE_LOG"; do
        if ! cmp -s -- "$file" <(jq -Rsj . "$file"); then
            printf '%s: expected readable UTF-8 JSONL\n' "$file" >&2
            return 1
        fi
    done

    # shellcheck disable=SC2016 # jq variables are supplied by --arg and --rawfile.
    jq -n --rawfile expected "$expected" --rawfile actual "$IMAGE_LOG" \
        --arg expected_path "$expected" --arg actual_path "$IMAGE_LOG" '
        def calls($path):
            split("\n")
            | if .[-1] == "" then .[:-1] else . end
            | to_entries
            | map((.key + 1) as $record
                | try (.value
                    | if startswith("\uFEFF") then error("unexpected UTF-8 byte order mark") else fromjson end
                    | if type == "array" and length > 0 and
                        all(.[]; type == "string" and length > 0)
                      then .
                      else error("expected a nonempty array of nonempty strings")
                      end)
                  catch error("\($path): record \($record): \(.)"));

        ($expected | calls($expected_path)) as $want
        | ($actual | calls($actual_path)) as $got
        | if $want == $got then empty
          else error("image traces differ\nexpected: \($want | tojson)\nactual:   \($got | tojson)")
          end'
}

TRACE_IMAGE_ID=sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef

image_call() {
    # shellcheck disable=SC2016 # jq receives the arguments after --.
    jq -cn --args '$ARGS.positional' -- "$@"
}

expected_builder_calls() {
    image_call buildx inspect builder
    image_call buildx use builder
    image_call buildx inspect --bootstrap
}

expected_build() {
    local platform=$1 edition=$2 file=$3 tag=$4 mode=$5
    local dir="$IMAGE_REPO/.local-images/${platform#linux/}"
    local -a options=()
    if [[ $edition != base ]]; then
        options+=(--build-context "ghcr.io/cwimmer/devcontainer:latest=oci-layout://$dir/base@sha256:${platform#linux/}")
    fi
    image_call buildx build --platform "$platform" --file "$file" --tag "$tag" --provenance=mode=max \
        --output "type=oci,tar=false,compression=gzip,dest=$dir/$edition" "${options[@]}" .
    if [[ $mode == native ]]; then image_call tag "sha256:${platform#linux/}" "$tag"; fi
}

expected_base_calls() {
    local platform=$1 image=ghcr.io/cwimmer/devcontainer:latest bats_pin other=linux/amd64
    bats_pin=$(sed -n 's/^ARG BATS_VERSION=//p' "$IMAGE_REPO/Dockerfile")

    if [[ ${2-} != native ]]; then
        [[ $platform != linux/amd64 ]] || other=linux/arm64
        expected_build "$other" base Dockerfile "$image" foreign
    fi
    expected_build "$platform" base Dockerfile "$image" native
    image_call run --rm "$image" cat /usr/local/share/asdf-tool-versions
    image_call run --rm "$image" sh -lc \
        'ln -sf /usr/local/share/asdf-tool-versions ~/.tool-versions && bats --version'
    image_call run --rm "$image" gh --version
    image_call run --rm -e "ASDF_BATS_VERSION=$bats_pin" -v "$IMAGE_REPO:/repo" -w /repo/tests \
        "$image" bash /repo/tests/run-image-tests.sh
}

expected_variant_calls() {
    local target=$1 platform=$2 image other=linux/amd64
    [[ $platform != linux/amd64 ]] || other=linux/arm64

    case "$target" in
        test_opencode|test_native_opencode)
            image=ghcr.io/cwimmer/devcontainer-opencode1:latest
            if [[ "$target" == test_opencode ]]; then
                expected_build "$other" opencode1 Dockerfile.OpenCode "$image" foreign
            fi
            expected_build "$platform" opencode1 Dockerfile.OpenCode "$image" native
            image_call run --rm "$image" cat /usr/local/share/asdf-tool-versions
            image_call run --rm "$image" opencode --version
            ;;
        test_opencode2|test_native_opencode2)
            image=ghcr.io/cwimmer/devcontainer-opencode2:latest
            if [[ "$target" == test_opencode2 ]]; then
                expected_build "$other" opencode2 Dockerfile.OpenCode2 "$image" foreign
            fi
            expected_build "$platform" opencode2 Dockerfile.OpenCode2 "$image" native
            expected_v2_verifier_calls "$image" "$TRACE_IMAGE_ID"
            ;;
    esac
}

expected_v2_verifier_calls() {
    local image_ref=$1 image_id=$2
    image_call image inspect --format '{{.Id}}' "$image_ref"
    image_call run --rm --pull=never "$image_id" cat /usr/local/share/asdf-tool-versions
    image_call run --rm --pull=never "$image_id" opencode --version
}

expected_make_image_calls() {
    local target=$1 platform=$2

    expected_builder_calls
    case "$target" in
        test|test_opencode|test_opencode2) expected_base_calls "$platform" ;;
        *) expected_base_calls "$platform" native ;;
    esac
    expected_variant_calls "$target" "$platform"
}
