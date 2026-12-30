def require($ok; $message): if $ok then . else error($message) end;
def valid_attestation_config($objects; $target):
  # BuildKit emits either a legacy image config or an OCI artifact with {}.
  if .config.mediaType=="application/vnd.oci.empty.v1+json" then
    .artifactType=="application/vnd.docker.attestation.manifest.v1+json" and
    .config.size==2 and $objects[.config.digest]=={} and
    (.config.data==null or .config.data=="e30=") and
    (.subject | [.mediaType,.digest,.size])==($target | [.mediaType,.digest,.size])
  else .config.mediaType=="application/vnd.oci.image.config.v1+json" end;

def flatten_index($objects):
  if .mediaType=="application/vnd.oci.image.index.v1+json" then
    $objects[.digest].manifests[] | flatten_index($objects)
  elif .mediaType=="application/vnd.oci.image.manifest.v1+json" then .
  else error("unknown index entry") end;

add as $objects |
[$index[0].manifests[] | flatten_index($objects)] as $all |
[$all[] | select(.platform.os=="linux" and .platform.architecture==$arch)] as $native |
require(($native|length)==1 and ($arch=="amd64" or $arch=="arm64"); "expected one native manifest") |
$native[0] as $m | $objects[$m.digest] as $body |
$objects[$body.config.digest] as $c |
require($body.config.mediaType=="application/vnd.oci.image.config.v1+json" and
  $c.os=="linux" and $c.architecture==$arch and $c.rootfs.type=="layers" and
  ($body.layers|length)>0 and
  all($body.layers[]; .mediaType|startswith("application/vnd.oci.image.layer.v1.tar")) and
  $c.rootfs.diff_ids==[$body.layers[] | $objects[.digest]]; "platform or rootfs mismatch") |
(try $c.config.Labels["io.cwimmer.edition"] catch null) as $edition |
require(($edition|IN("base","opencode1","opencode2")) and $edition==$expected_edition; "edition mismatch") |
[$all[] | select(.digest!=$m.digest)] as $att |
require(($att|length)>0 and ($all|length)==1+($att|length) and
  all($att[]; .platform.os=="unknown" and .platform.architecture=="unknown" and
    .annotations["vnd.docker.reference.type"]=="attestation-manifest" and
    .annotations["vnd.docker.reference.digest"]==$m.digest and
    ($objects[.digest] | valid_attestation_config($objects; $m) and
      (.layers|length)>0 and all(.layers[]; .mediaType=="application/vnd.in-toto+json")));
  "missing or unrelated attestation") |
[$att[] | $objects[.digest].layers[] | $objects[.digest]] as $statements |
require(all($statements[]; (._type=="https://in-toto.io/Statement/v0.1" or ._type=="https://in-toto.io/Statement/v1")
  and (.subject|length)>0 and all(.subject[]; .digest.sha256==$m.digest[7:]));
  "wrong attestation subject") |
[$statements[] | select(.predicateType=="https://slsa.dev/provenance/v1" or
  .predicateType=="https://slsa.dev/provenance/v0.2") | .predicate | select(type=="object")] as $provenance |
require(($provenance|length)>0; "missing SLSA provenance") |
{run_id:$run,run_number:$number,sha:$sha,image:$edition,arch:$arch,
 root:{mediaType:"application/vnd.oci.image.index.v1+json",digest:$hash,size:$size},
 manifest:$m,config:$body.config,diff_ids:$c.rootfs.diff_ids,layers:$body.layers,
 attestations:$att,materials:[$provenance[] | (.buildDefinition.resolvedDependencies // .materials // [])[] |
   select(.uri|startswith("pkg:oci/")) | "sha256:"+.digest.sha256]}
