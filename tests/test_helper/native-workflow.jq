include "action-refs";
def check($ok;$where): if $ok then . else error($where) end;
def expr: "${{ \(.) }}";
def matrix:
  .["runs-on"]==("matrix.runner"|expr) and
  .strategy=={"fail-fast":false,matrix:{include:[
    {arch:"amd64",runner:"ubuntu-24.04"},{arch:"arm64",runner:"ubuntu-24.04-arm"}]}} and
  (has("needs")|not);

"github.repository == 'cwimmer/devcontainer' && (github.ref == 'refs/heads/main' || github.ref == 'refs/heads/v1') && github.event_name == 'push'" as $eligible |
check((.on.push|IN({branches:["main"]},{branches:["v1"]})) and .on.pull_request=={branches:["main"]} and
  .on.workflow_dispatch.inputs.fresh.default==true and (.on|keys)==["pull_request","push","workflow_dispatch"]; "triggers") |
check(.permissions=={contents:"read"} and (.jobs|keys)==["build","native","release","source","trusted"];
  "permissions or unexpected jobs") |
check(.concurrency=={group:(($eligible + " && format('{0}-image-release', github.ref_name) || github.run_id")|expr),
  queue:"max","cancel-in-progress":false}; "queue") |
check(all(.jobs|to_entries[]; .key as $job | .value.steps | consistent_refs($job)); "job action references") |
check([.jobs[].steps[]] | consistent_refs("workflow"); "workflow action references") |
check(all(.jobs|to_entries[]; .key as $job | .value |
  (has("continue-on-error")|not) and
  (.steps[0] | require_action("actions/checkout";$job) |
    .with.ref==("github.sha"|expr) and ($job=="release" or .with["persist-credentials"]==false)) and
  all(.steps[]; (has("continue-on-error")|not) and
    (if .id=="validate_push" then .if==("!cancelled() && github.event_name == 'push' && steps.checkout.outcome == 'success'"|expr)
     elif $job=="trusted" and (.uses=="./.github/actions/native-image" or (.uses//""|startswith("actions/upload-artifact@")))
     then .if=="steps.check.outputs.covered != 'true'"
     else (has("if")|not) end) and
    ((has("id")|not) or (.id|type=="string")) and ((has("run")|not) or (.run|type=="string")))); "checkout or bypass") |
check(all(.jobs.source,.jobs.native,.jobs.build; has("permissions")|not); "read-only jobs") |
check(.jobs.source |
  (has("needs")|not) and (has("if")|not) and (.steps|length)==8 and
  .steps[0].id=="checkout" and .steps[0].with["fetch-depth"]==("github.event_name == 'push' && '0' || '1'"|expr) and
  .steps[1].id=="host_prerequisites" and
  (.steps[1].run|contains("bash scripts/ci/updatecli-version.sh Dockerfile >> \"$GITHUB_OUTPUT\"")) and
  (.steps[2] | require_action("updatecli/updatecli-action"; "source") |
    check(.with.version==("steps.host_prerequisites.outputs.updatecli"|expr);
      "source: updatecli/updatecli-action has incorrect with.version") | true) and
  .steps[3].run=="make setup_tests" and
  .steps[4].run=="bash scripts/ci/workflow-parser.sh setup\nbash scripts/ci/setup-svu.sh\n" and
  .steps[5].run=="env -u SKIP pre-commit run --all-files" and
  .steps[6].id=="validate_push" and
  .steps[6].env=={BEFORE:("github.event.before"|expr),AFTER:("github.event.after"|expr),CREATED:("github.event.created"|expr)} and
  .steps[6].run=="if [[ $GITHUB_REF == refs/heads/v1 ]]; then\n  bash scripts/ci/registry.sh check\nelse\n  bash scripts/ci/validate-push.sh \"$BEFORE\" \"$AFTER\" \"$CREATED\"\nfi\n" and
  .steps[7].run=="make test_integration"; "source order") |
check(.jobs.native | matrix and .if==("!(\($eligible))"|expr) and (.steps|length)==2 and
  .steps[1]=={uses:"./.github/actions/native-image",with:{arch:("matrix.arch"|expr),trusted:"false",
    fresh:("github.event_name == 'workflow_dispatch' && inputs.fresh"|expr)}}; "read-only native lane") |
check(.jobs.trusted | matrix and .if==(($eligible+" && github.event.deleted != true")|expr) and
  .steps[0].with["fetch-depth"]==("github.ref == 'refs/heads/v1' && '0' || '1'"|expr) and
  .steps[1].id=="check" and .outputs.covered==("steps.check.outputs.covered"|expr) and
  .permissions=={contents:"read",packages:"write"} and (.steps|length)==4 and
  .steps[1].run=="bash scripts/ci/registry.sh check" and
  .steps[2].uses=="./.github/actions/native-image" and
  .steps[2].with=={arch:("matrix.arch"|expr),trusted:"true",fresh:"false"} and
  (.steps[3]|require_action("actions/upload-artifact";"trusted") |
    .with=={name:"native-${{ matrix.arch }}",path:"${{ runner.temp }}/native/records-${{ matrix.arch }}.json",
      "if-no-files-found":"error",overwrite:true}); "trusted native upload") |
check(.jobs.build | .if==("always()"|expr) and .needs==["source","native","trusted"] and
  .steps[1].env=={SOURCE:("needs.source.result"|expr),NATIVE:("needs.native.result"|expr),
    TRUSTED:("needs.trusted.result"|expr)} and
  .steps[1].run=="bash scripts/ci/aggregate.sh \"$GITHUB_EVENT_NAME\" \"$GITHUB_REF\" \"$SOURCE\" \"$NATIVE\" \"$TRUSTED\""; "aggregate") |
check(.jobs.release | .needs==["source","trusted","build"] and
  .if==("!cancelled() && \($eligible) && needs.trusted.outputs.covered != 'true' && needs.source.result == 'success' && needs.trusted.result == 'success' && needs.build.result == 'success'"|expr) and
  .permissions=={contents:"write",packages:"write"} and (.steps|length)==6 and
  .steps[0].with["fetch-depth"]==0 and .steps[1].run=="bash scripts/ci/setup-svu.sh" and
  (.steps[2]|require_action("actions/download-artifact";"release") |
    .with=={pattern:"native-*","merge-multiple":true,path:"${{ runner.temp }}/records"}) and
  (.steps[3]|require_action("oras-project/setup-oras";"release")|.with.version=="1.3.0") and
  (.steps[4]|require_action("docker/login-action";"release")|.with.password==("github.token"|expr)) and
  .steps[5].run=="bash scripts/ci/release.sh \"$RUNNER_TEMP/records\""; "release") | true
