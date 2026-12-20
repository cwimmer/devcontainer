# YAML is parsed before these checks. Keep the accepted Actions expression
# grammar deliberately narrow so gate tests cannot execute arbitrary YAML.
def check($ok; $where): if $ok then . else error($where) end;
def checkout:
  .steps[0] | .uses=="actions/checkout@v6" and .with.ref=="${{ github.sha }}" and
    .with["persist-credentials"]==false;
def write: .permissions=={contents:"read",packages:"write"};
def matrix($trusted):
  (has("needs")|not) and .["runs-on"]=="${{ matrix.runner }}" and
  .strategy=={"fail-fast":false,matrix:{include:[
    {arch:"amd64",runner:"ubuntu-24.04"},{arch:"arm64",runner:"ubuntu-24.04-arm"}]}} and
  (.steps|length)==2 and .steps[1].uses=="./.github/actions/native-image" and
  .steps[1].with=={arch:"${{ matrix.arch }}",trusted:$trusted,
    fresh:"${{ github.event_name == 'workflow_dispatch' && inputs.fresh }}"};
def strict:
  (.["continue-on-error"] // false)==false and
  all(.steps[]; (has("if")|not) and (.["continue-on-error"] // false)==false and
    ((has("run")|not) or (.run|type=="string")) and
    ((has("id")|not) or (.id|type=="string")));

"github.ref == 'refs/heads/main' && (github.event_name == 'push' || github.event_name == 'workflow_dispatch')" as $eligible |
check(.on.push.branches==["main"] and .on.pull_request.branches==["main"] and
  .on.workflow_dispatch.inputs.fresh.default==true and
  (.on|keys)==["pull_request","push","workflow_dispatch"]; "triggers") |
check(.permissions=={contents:"read"} and (.jobs|keys)==["build","native","release","source","trusted"];
  "permissions or unexpected jobs") |
check(all(.jobs[]; strict and checkout); "checkout, step types or failure bypass") |
check(all(.jobs.source,.jobs.native,.jobs.build; has("permissions")|not); "read-only jobs") |
check(.jobs.source | (has("needs")|not) and (has("if")|not) and
  .steps[1].id=="host_prerequisites" and
  (.steps[1].run|contains("bash scripts/ci/updatecli-version.sh Dockerfile >> \"$GITHUB_OUTPUT\"")) and
  .steps[2].uses=="updatecli/updatecli-action@v3.14.0" and
  .steps[2].with.version=="${{ steps.host_prerequisites.outputs.updatecli }}" and
  [.steps[3:][]|.run]==["make setup_tests","bash scripts/ci/workflow-parser.sh setup","make test_source"];
  "source order or pin") |
check(.jobs.native | matrix("false") and .if==("${{ !("+$eligible+") }}"); "PR lane") |
check(.jobs.trusted | write and matrix("true") and .if==("${{ "+$eligible+" }}"); "trusted lane") |
check(.jobs.build | .name=="build" and .if=="${{ always() }}" and .needs==["source","native","trusted"] and
  (.steps|length)==2 and .steps[1].env=={SOURCE:"${{ needs.source.result }}",NATIVE:"${{ needs.native.result }}",
    TRUSTED:"${{ needs.trusted.result }}"} and
  .steps[1].run=="bash scripts/ci/aggregate.sh \"$GITHUB_EVENT_NAME\" \"$GITHUB_REF\" \"$SOURCE\" \"$NATIVE\" \"$TRUSTED\"";
  "aggregate") |
check(([..|objects|select(has("queue"))]|length)==1 and (has("concurrency")|not) and
  .jobs.release.concurrency=={group:"native-image-release",queue:"max","cancel-in-progress":false}; "queue") |
check(.jobs.release | write and .needs==["source","trusted","build"] and
  .if==("${{ !cancelled() && "+$eligible+" && needs.source.result == 'success' && needs.trusted.result == 'success' && needs.build.result == 'success' }}") and
  [.steps[]|select(.uses=="actions/download-artifact@v4")|.with]==
    (["amd64","arm64"]|map({name:("native-${{ github.run_id }}-"+.),path:"${{ runner.temp }}/records"})) and
  .steps[-1].env.GH_TOKEN=="${{ github.token }}" and .steps[-1].run=="bash scripts/ci/release.sh \"$RECORDS_DIR\"";
  "release") | true
