# YAML is parsed before these checks. Keep the accepted Actions expression
# grammar deliberately narrow so gate tests cannot execute arbitrary YAML.
include "action-refs";

def check($ok; $where): if $ok then . else error($where) end;
def checkout($where):
  .steps[0] | require_action("actions/checkout"; $where) |
  check(.with.ref=="${{ github.sha }}" and .with["persist-credentials"]==false;
    "\($where): actions/checkout has incorrect with inputs") | true;
def write: .permissions=={contents:"read",packages:"write"};
def matrix($trusted):
  (has("needs")|not) and .["runs-on"]=="${{ matrix.runner }}" and
  .strategy=={"fail-fast":false,matrix:{include:[
    {arch:"amd64",runner:"ubuntu-24.04"},{arch:"arm64",runner:"ubuntu-24.04-arm"}]}} and
  (.steps|length)==2 and .steps[1].uses=="./.github/actions/native-image" and
  .steps[1].with=={arch:"${{ matrix.arch }}",trusted:$trusted,
    fresh:"${{ github.event_name == 'workflow_dispatch' && inputs.fresh }}"};
def strict($job):
  (has("continue-on-error")|not) and
  all(.steps|to_entries[]; .key as $index | .value |
    (if $job=="source" and $index==6 then
       .if=="${{ !cancelled() && github.event_name == 'push' && steps.checkout.outcome == 'success' }}"
     elif $job=="source" and $index==7 then
       .if=="${{ !cancelled() && github.event_name == 'push' && github.ref == 'refs/heads/main' && steps.checkout.outcome == 'success' && (steps.validate_push.outcome == 'success' || steps.validate_push.outcome == 'failure') }}"
     else (has("if")|not) end) and
    (if $job=="source" and $index==7 then .["continue-on-error"]==true
     else (has("continue-on-error")|not) end) and
    ((has("run")|not) or (.run|type=="string")) and
    ((has("id")|not) or (.id|type=="string")));
def downloads:
  "actions/download-artifact" as $id |
  [.steps[]|select(action_id==$id)] as $steps |
  (["amd64","arm64"]|map({name:("native-${{ github.run_id }}-"+.),path:"${{ runner.temp }}/records"})) as $inputs |
  check(($steps|length)==2; "release: \($id) expected 2 steps, found \($steps|length)") |
  check($steps|consistent_refs("release"); "release: \($id) references") |
  check(all($steps[]; (.with|type)=="object"); "release: \($id) requires an object for with inputs") |
  check([$steps[].with.name]==[$inputs[].name]; "release: \($id) has incorrect with.name") |
  check([$steps[].with.path]==[$inputs[].path]; "release: \($id) has incorrect with.path") |
  check([$steps[].with]==$inputs; "release: \($id) has unexpected with inputs") | true;

"github.ref == 'refs/heads/main' && (github.event_name == 'push' || github.event_name == 'workflow_dispatch')" as $eligible |
check(.on.push.branches==["main"] and .on.pull_request.branches==["main"] and
  .on.workflow_dispatch.inputs.fresh.default==true and
  (.on|keys)==["pull_request","push","workflow_dispatch"]; "triggers") |
check(.permissions=={contents:"read"} and (.jobs|keys)==["build","native","release","source","trusted"];
  "permissions or unexpected jobs") |
check(all(.jobs|to_entries[]; .key as $job |
  .value | check(strict($job); "\($job): step types or failure bypass") | checkout($job)); "checkout") |
check(all(.jobs.source,.jobs.native,.jobs.build; has("permissions")|not); "read-only jobs") |
check(.jobs.source.steps[2] | require_action("updatecli/updatecli-action"; "source") |
  check(.with.version=="${{ steps.host_prerequisites.outputs.updatecli }}";
    "source: updatecli/updatecli-action has incorrect with.version") | true; "source setup") |
check(.jobs.source | (has("needs")|not) and (has("if")|not) and
  (.steps|length)==8 and .steps[0].id=="checkout" and
  .steps[0].with["fetch-depth"]=="${{ github.event_name == 'push' && '0' || '1' }}" and
  .steps[1].id=="host_prerequisites" and
  (.steps[1].run|contains("bash scripts/ci/updatecli-version.sh Dockerfile >> \"$GITHUB_OUTPUT\"")) and
  .steps[3].run=="make setup_tests" and .["runs-on"]=="ubuntu-24.04" and
  (.steps[4].run | split("\n")==[
    "bash scripts/ci/workflow-parser.sh setup",
    "bin=\"$RUNNER_TEMP/svu\"",
    "mkdir \"$bin\"",
    "archive=\"$bin/svu_3.4.4_linux_amd64.tar.gz\"",
    "url=https://github.com/caarlos0/svu/releases/download/v3.4.4",
    "curl -fsSL -o \"$archive\" \"$url/${archive##*/}\"",
    "sha=f113776c1c4c2a2a3c6e27991efaa8071aafc1ec5644fa77ff809ec69aacd5da",
    "echo \"$sha  $archive\" | sha256sum -c -",
    "tar -xzf \"$archive\" -C \"$bin\" svu",
    "version=$(\"$bin/svu\" --version)",
    "actual=$(awk '$1==\"GitVersion:\" {print $2}' <<<\"$version\")",
    "[[ $actual == 3.4.4 ]]",
    "echo \"$bin\" >> \"$GITHUB_PATH\"",""]);
  "source order") |
check(.jobs.source.steps[5].run=="env -u SKIP pre-commit run --all-files";
  "source: expected one all-files pre-commit run with SKIP unset") |
check(.jobs.source.steps[6] |
  .id=="validate_push" and
  .env=={BEFORE:"${{ github.event.before }}",AFTER:"${{ github.event.after }}",CREATED:"${{ github.event.created }}"} and
  .run=="bash scripts/ci/validate-push.sh \"$BEFORE\" \"$AFTER\" \"$CREATED\"";
  "source: push message validation") |
check(.jobs.source.steps[7] |
  .env=={VALIDATION_OUTCOME:"${{ steps.validate_push.outcome }}"} and
  .run=="bash scripts/ci/preview-push.sh"; "source: advisory version preview") |
check(.jobs.native | matrix("false") and .if==("${{ !("+$eligible+") }}"); "PR lane") |
check(.jobs.trusted | write and matrix("true") and .if==("${{ "+$eligible+" }}"); "trusted lane") |
check(.jobs.build | .name=="build" and .if=="${{ always() }}" and .needs==["source","native","trusted"] and
  (.steps|length)==2 and .steps[1].env=={SOURCE:"${{ needs.source.result }}",NATIVE:"${{ needs.native.result }}",
    TRUSTED:"${{ needs.trusted.result }}"} and
  .steps[1].run=="bash scripts/ci/aggregate.sh \"$GITHUB_EVENT_NAME\" \"$GITHUB_REF\" \"$SOURCE\" \"$NATIVE\" \"$TRUSTED\"";
  "aggregate") |
check(([..|objects|select(has("queue"))]|length)==1 and (has("concurrency")|not) and
  .jobs.release.concurrency=={group:"native-image-release",queue:"max","cancel-in-progress":false}; "queue") |
check(.jobs.release | downloads; "release downloads") |
check(all(.jobs|to_entries[]; .key as $job | .value.steps | consistent_refs($job)); "job action references") |
check([.jobs[].steps[]] | consistent_refs("workflow"); "workflow action references") |
check(.jobs.release | write and .needs==["source","trusted","build"] and
  .if==("${{ !cancelled() && "+$eligible+" && needs.source.result == 'success' && needs.trusted.result == 'success' && needs.build.result == 'success' }}") and
  .steps[-1].env.GH_TOKEN=="${{ github.token }}" and .steps[-1].run=="bash scripts/ci/release.sh \"$RECORDS_DIR\"";
  "release") | true
