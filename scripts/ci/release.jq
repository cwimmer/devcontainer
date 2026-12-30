def valid($arch):
  length==1 and (.[0] |
  type=="array" and (map(.image)|sort)==["base","opencode1","opencode2"] and
  all(.[]; keys==["arch","attestations","config","diff_ids","image","layers",
                 "manifest","materials","root","run_id","run_number","sha"] and
    .arch==$arch and .sha==$ENV.GITHUB_SHA and
    .run_id==$ENV.GITHUB_RUN_ID and .run_number==$ENV.GITHUB_RUN_NUMBER and
    .manifest.platform.os=="linux" and .manifest.platform.architecture==$arch and
    (.attestations|type=="array" and length>0)));

if ($ENV.GITHUB_SHA|test("^[a-f0-9]{40}$")|not) or
   ($ENV.GITHUB_RUN_ID|test("^[1-9][0-9]*$")|not) or
   ($ENV.GITHUB_RUN_NUMBER|test("^[1-9][0-9]*$")|not) or
   ($amd64|valid("amd64")|not) or ($arm64|valid("arm64")|not)
then error("expected exactly six records for this run and commit") else
  $amd64[0]+$arm64[0] | group_by(.image) | map(sort_by(.arch) |
    {key:.[0].image, value:{
      schemaVersion:2,mediaType:"application/vnd.oci.image.index.v1+json",
      annotations:{"org.opencontainers.image.revision":$ENV.GITHUB_SHA,
        "io.cwimmer.run-id":$ENV.GITHUB_RUN_ID,
        "io.cwimmer.run-number":$ENV.GITHUB_RUN_NUMBER},
      manifests:(map(.manifest)+[.[].attestations[]])
    }}) | from_entries
end
