#!/usr/bin/env bash
set -euo pipefail
if [[ $1 == ancestry ]]; then
    jq -es --arg digest "$4" '
        .[0] as $base | .[1] as $child | ($base.layers|length) as $n |
        ($base|[.arch,.run_id,.sha,.run_number]) == ($child|[.arch,.run_id,.sha,.run_number]) and
        $base.manifest.digest==$digest and ($child.materials|index($digest)!=null) and
        $base.image=="base" and ($child.image|IN("opencode1","opencode2")) and $n>0 and
        ($child.layers[:$n]|map(.digest))==($base.layers|map(.digest)) and
        $child.diff_ids[:$n]==$base.diff_ids' "$2" "$3" >/dev/null
    exit
fi

[[ $1 == load ]]
dir=$(realpath "$2")
record=$3
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
arch=$(jq -er .arch "$record")
name="native-ci:${tmp##*.}"
name=${name,,}
# Give Docker one selection, with both OCI and classic import metadata.
# Stream the shared blobs directly, without modifying the release layout.
jq --arg ref "docker.io/library/$name" --arg tag "${name#*:}" '
  {schemaVersion:2,mediaType:"application/vnd.oci.image.index.v1+json",
   manifests:[.manifest + {annotations:{"io.containerd.image.name":$ref,
      "org.opencontainers.image.ref.name":$tag}}]}' "$record" > "$tmp/index.json"
jq --arg name "$name" '
  def path: "blobs/sha256/" + .digest[7:];
  [{Config:(.config|path),RepoTags:[$name],Layers:[.layers[]|path]}]' "$record" > "$tmp/manifest.json"
tar -cf - -C "$tmp" index.json manifest.json -C "$dir" oci-layout blobs |
    docker load --platform "linux/$arch" >&2
if [[ -n ${4-} ]]; then
    # Local Make keeps only the primary name, even across repeated builds.
    trap 'rm -rf "$tmp"; docker rmi "$name" >&2' EXIT
fi
id=$(docker image inspect "$name" | jq -er '.[0].Id')
[[ $id =~ ^sha256:[0-9a-f]{64}$ ]]
docker image inspect "$id" | jq -e --arg id "$id" --slurpfile r "$record" '
  length==1 and .[0].Id==$id and .[0].Os=="linux" and
  .[0].Architecture==$r[0].arch and .[0].RootFS.Layers==$r[0].diff_ids' >/dev/null
if ! jq -e --arg id "$id" '.manifest.digest==$id or .config.digest==$id' "$record" >/dev/null; then
    # The containerd store can expose an index rather than a config ID.
    if [[ $(sha256sum < "$tmp/index.json") != "${id#*:}  -" ]]; then
        socket=/run/docker/containerd/containerd.sock
        if [[ ! -S $socket ]]; then socket=/run/containerd/containerd.sock; fi
        # The runner owns the temporary file; only socket access needs sudo.
        # shellcheck disable=SC2024
        sudo ctr --address "$socket" --namespace moby content get "$id" > "$tmp/index.json"
    fi
    [[ $(sha256sum < "$tmp/index.json") == "${id#*:}  -" ]]
    # This import contains only the selected manifest. A second entry,
    # even without platform metadata, could select a different image.
    jq -e --slurpfile r "$record" '
      $r[0] as $x | .schemaVersion==2 and .mediaType=="application/vnd.oci.image.index.v1+json" and
      (.manifests|length)==1 and
      ([.manifests[] | select(.platform.os=="linux" and .platform.architecture==$x.arch) |
        [.digest,.size,.mediaType]] == [($x.manifest|[.digest,.size,.mediaType])])' "$tmp/index.json" >/dev/null
fi
if [[ -n ${4-} ]]; then docker tag "$id" "$4"; fi
echo "$id"
