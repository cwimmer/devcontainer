def valid($arch):
  type=="array" and (map(.image)|sort)==["latest","opencode","opencode2"] and
  all(.[]; .arch==$arch and .sha==$ENV.GITHUB_SHA and
    .run_id==$ENV.GITHUB_RUN_ID and .run_number==$ENV.GITHUB_RUN_NUMBER and
    .manifest.platform==(.manifest.platform + {os:"linux",architecture:$arch}) and
    (.attestations|length)>0);

if length!=2 or (.[0]|valid("amd64")|not) or (.[1]|valid("arm64")|not)
then error("expected exactly six records for this run and commit") else
  add | group_by(.image) | map(sort_by(.arch) |
    {key:.[0].image, value:{
      schemaVersion:2,mediaType:"application/vnd.oci.image.index.v1+json",
      annotations:{"org.opencontainers.image.revision":$ENV.GITHUB_SHA,
        "io.cwimmer.run-id":$ENV.GITHUB_RUN_ID,
        "io.cwimmer.run-number":$ENV.GITHUB_RUN_NUMBER},
      manifests:(map(.manifest)+[.[].attestations[]])
    }}) | from_entries
end
