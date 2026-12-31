# Compare only parsed YAML. Exact expressions also bound the offline evaluator.
include "action-refs";

def check($ok; $where): if $ok then . else error($where) end;
def expr: "${{ \(.) }}";
def passed($id): "steps.\($id).outcome == 'success'";
def after($id): ("success() && " + passed($id)) | expr;
def cleanup_after($id): ("always() && " + passed($id)) | expr;
def token: {GH_TOKEN:("github.token"|expr)};
def release_dir: "\"$RUNNER_TEMP/release\"";
def prepare($op): "bash scripts/ci/release-prepare.sh \($op) \(release_dir)";
def publish($op): "bash scripts/ci/release-publish.sh \($op) \(release_dir)";
def begin: "mkdir -m 700 -- \(release_dir)\n" + prepare("ready") + "\n";
def operation: "steps.admit.outputs.operation";
def when($op): "\(operation) == '\($op)'";
def admitted($status;$condition): "\($status) && \(passed("admit")) && \($condition)"|expr;
def admitted_write: admitted("always()"; "(" + when("prepare") + " || " + when("resume") + ")");
def step($name;$id;$if;$env;$run):
  {name:$name,run:$run}
  + (if $id==null then {} else {id:$id} end)
  + (if $if==null then {} else {if:$if} end)
  + (if $env==null then {} else {env:$env} end);
def action($action;$expected;$where):
  require_action($action;$where) | check(del(.uses)==$expected; "\($where): \($action) inputs") | true;
def checkout($where;$extra):
  action("actions/checkout"; {with:{ref:("github.sha"|expr),"persist-credentials":false}} * $extra; $where);
def native_fresh: "github.event_name == 'workflow_dispatch' && inputs.fresh"|expr;
def matrix:
  del(.steps,.if,.permissions)=={"runs-on":("matrix.runner"|expr),strategy:{"fail-fast":false,matrix:{include:[
    {arch:"amd64",runner:"ubuntu-24.04"},{arch:"arm64",runner:"ubuntu-24.04-arm"}]}}};
def release_env: {RELEASE_ACTIVATION:("vars.RELEASE_ACTIVATION"|expr),
  RELEASE_TAG_POLICY_SHA256:("vars.RELEASE_TAG_POLICY_SHA256"|expr)};
def setup($where):
  (.[0] | checkout($where;{with:{"fetch-depth":0}})) and
  .[1]=={run:"bash scripts/ci/setup-svu.sh"} and
  (.[2] | action("oras-project/setup-oras";{with:{version:"1.3.0"}};$where)) and
  (.[3] | action("docker/login-action";{with:{registry:"ghcr.io",username:("github.actor"|expr),
    password:("github.token"|expr)}};$where));
def upload_output($kind;$field): "steps.upload_\($kind).outputs.\($field)";
def upload_data($kind): {ARTIFACT_ID:(upload_output($kind;"artifact-id")|expr),
  ARTIFACT_DIGEST:(upload_output($kind;"artifact-digest")|expr)};
def arch: {NATIVE_ARCH:("matrix.arch"|expr)};
def upload($kind;$if):
  (if $kind=="native" then "native-artifact" else "release" end) as $dir |
  action("actions/upload-artifact";{
    name:"Upload \($kind)", id:"upload_\($kind)", if:$if, with:{
      name: (if $kind=="native" then "native-${{github.run_id}}-${{github.run_attempt}}-${{matrix.arch}}"
        else "\($kind)-\("github.run_id"|expr)-\("github.run_attempt"|expr)" end),
      path: "\("runner.temp"|expr)/\($dir)/\($kind).json",
      "if-no-files-found":"error",overwrite:false}}; "Upload \($kind)");
def bind($kind;$id;$if;$env):
  step("Bind \($kind)";$id;$if;upload_data($kind)+$env;"bash scripts/ci/release-artifacts.sh bind \($kind)");
def selected($release;$resume): "\(when("prepare")) && \($release) || \($resume)" | expr;
def arming:
  step("armed";"armed";admitted("success()";"((\(when("prepare")) && \(passed("bind_release"))) || (\(when("resume")) && \(passed("bind_resume"))))");
    token+{
      ARTIFACT_ID:selected(upload_output("release";"artifact-id");upload_output("resume";"artifact-id")),
      ARTIFACT_DIGEST:selected(upload_output("release";"artifact-digest");upload_output("resume";"artifact-digest")),
      BIND_OUTCOME:selected("steps.bind_release.outcome";"steps.bind_resume.outcome"),
      BINDING:selected("steps.bind_release.outputs.binding";"steps.bind_resume.outputs.binding")};publish("arm"));
def ordinal: "registry-\(if .<10 then "0" else "" end)\(.)";
def writes:
  [range(1;15) as $n | ($n|ordinal) as $name |
    step($name;$name;after(if $n==1 then "armed" else ($n-1|ordinal) end);
      token;publish("write") + " \($n)")] +
  [step("git-final";null;after("registry-14");token;publish("git"))];
def prereq($name): "needs.\($name).result == 'success'";
def ready_field($name): "needs.publication_ready.outputs.\($name)";
def validate: "!cancelled() && github.event_name == 'push' && steps.checkout.outcome == 'success'"|expr;

"github.repository == 'cwimmer/devcontainer' && github.ref == 'refs/heads/main' && github.event_name == 'push'" as $eligible |
check(.on=={push:{branches:["main"]},pull_request:{branches:["main"]},workflow_dispatch:{inputs:{
  fresh:{description:"Rebuild without cached layers",type:"boolean",default:true}}}}; "triggers") |
check(.permissions=={contents:"read"} and (.jobs|keys)==["build","native","publication_ready","release","source","trusted"];
  "permissions or unexpected jobs") |
check(([..|objects|select(has("queue"))]|length)==1 and
  .concurrency=={group:(($eligible + " && 'main-image-release' || github.run_id")|expr),
    queue:"max","cancel-in-progress":false}; "queue") |
check(all(.jobs|to_entries[]; .key as $job | .value.steps | consistent_refs($job)); "job action references") |
check([.jobs[].steps[]] | consistent_refs("workflow"); "workflow action references") |
check(.jobs.source |
  del(.steps)=={"runs-on":"ubuntu-24.04"} and (.steps|length)==8 and
  (.steps[0] | checkout("source";{id:"checkout",name:"Checkout repository",with:{
    "fetch-depth":("github.event_name == 'push' && '0' || '1'"|expr)}})) and
  (.steps[1] | keys==["id","name","run"] and .id=="host_prerequisites" and
    (.run|contains("bash scripts/ci/updatecli-version.sh Dockerfile >> \"$GITHUB_OUTPUT\""))) and
  (.steps[2] | require_action("updatecli/updatecli-action"; "source") |
    check(.with.version==("steps.host_prerequisites.outputs.updatecli"|expr);
      "source: updatecli/updatecli-action has incorrect with.version") | keys==["name","uses","with"]) and
  .steps[3:]==[
    {name:"Set up source test dependencies",id:"setup_source_tests",run:"make setup_tests"},
    {name:"Set up host workflow parser and svu",run:"bash scripts/ci/workflow-parser.sh setup\nbash scripts/ci/setup-svu.sh\n"},
    {name:"Run all pre-commit checks",run:"env -u SKIP pre-commit run --all-files"},
    step("Validate pushed commit messages";"validate_push";validate;
      {BEFORE:("github.event.before"|expr),AFTER:("github.event.after"|expr),CREATED:("github.event.created"|expr)};
      "bash scripts/ci/validate-push.sh \"$BEFORE\" \"$AFTER\" \"$CREATED\""),
    {name:"Run offline integration tests",run:"make test_integration"}]; "source order") |
check(.jobs.native | matrix and .if==("!(\($eligible))"|expr) and (has("permissions")|not) and
  (.steps[0]|checkout("native";{})) and (.steps|length)==2 and
  .steps[1]=={uses:"./.github/actions/native-image",with:{arch:("matrix.arch"|expr),trusted:"false",fresh:native_fresh}};
  "read-only native lane") |
check(.jobs.trusted | matrix and .if==($eligible|expr) and
  .permissions=={actions:"read",contents:"read",packages:"write"} and (.steps|length)==7 and
  (.steps[0]|checkout("trusted";{})) and
  .steps[1]=={name:"Validate staging push",run:"bash scripts/ci/registry.sh check"} and
  .steps[2]=={name:"Build and stage native images",id:"stage_native",uses:"./.github/actions/native-image",
    with:{arch:("matrix.arch"|expr),trusted:"true",fresh:"false"}} and
  .steps[3]==step("Prepare native records";"prepare_native";after("stage_native");token+arch;
    "mkdir -m 700 -- \"$RUNNER_TEMP/native-artifact\"\nbash scripts/ci/release-artifacts.sh native \\\n  \"$RUNNER_TEMP/native-artifact\" \\\n  \"$NATIVE_ARCH\" \"$RUNNER_TEMP/native/records-$NATIVE_ARCH.json\"\n") and
  (.steps[4]|upload("native";after("prepare_native"))) and
  .steps[5]==step("Verify native upload";"verify_native";after("upload_native");token+arch+upload_data("native");
    "bash scripts/ci/release-artifacts.sh verify \"$RUNNER_TEMP/native-artifact\" \"native-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT-$NATIVE_ARCH\" \"$ARTIFACT_ID\" \"$ARTIFACT_DIGEST\"") and
  .steps[6]==bind("native";null;after("verify_native");arch); "trusted native provenance") |
check(.jobs.build | del(.steps)=={name:"build","runs-on":"ubuntu-24.04",
  if:("always()"|expr),needs:["source","native","trusted"]} and
  (.steps[0]|checkout("build";{})) and (.steps|length)==2 and
  .steps[1]=={env:{SOURCE:("needs.source.result"|expr),NATIVE:("needs.native.result"|expr),
    TRUSTED:("needs.trusted.result"|expr)},
    run:"bash scripts/ci/aggregate.sh \"$GITHUB_EVENT_NAME\" \"$GITHUB_REF\" \"$SOURCE\" \"$NATIVE\" \"$TRUSTED\""};
  "aggregate") |
check(.jobs.publication_ready |
  del(.steps)=={"runs-on":"ubuntu-24.04",needs:["source","trusted","build"],
    if:("!cancelled() && \($eligible) && \(prereq("source")) && \(prereq("trusted")) && \(prereq("build"))"|expr),
    permissions:{actions:"read",contents:"read",packages:"read"},env:release_env,
    outputs:(reduce ("action","admission_b64","admission_sha256") as $k ({}; .[$k]=("steps.ready.outputs.\($k)"|expr)))} and
  (.steps|setup("publication_ready")) and .steps[4:]==[
    step("Check publication readiness";"ready";null;token;begin),
    step("Report read-only decision";null;("steps.ready.outputs.action == 'replay' || steps.ready.outputs.action == 'included'"|expr);
      null;publish("report"))]; "publication_ready") |
check(.jobs.release |
  del(.steps)=={"runs-on":"ubuntu-24.04",needs:["publication_ready"],
    if:("!cancelled() && \($eligible) && \(prereq("publication_ready")) && (\(ready_field("action")) == 'prepare' || \(ready_field("action")) == 'resume')"|expr),
    permissions:{actions:"read",contents:"write",packages:"write"},env:release_env} and
  (.steps|setup("release")) and
  .steps[4]==step("Admit publication";"admit";null;token+{
    READY_ACTION:(ready_field("action")|expr),ADMISSION_B64:(ready_field("admission_b64")|expr),
    ADMISSION_SHA256:(ready_field("admission_sha256")|expr)};begin+prepare("admit")+"\n") and
  .steps[5]==step("Freeze release";"freeze";admitted("success()";when("prepare"));token;prepare("freeze")) and
  (.steps[6]|upload("release";after("freeze"))) and
  .steps[7]==bind("release";"bind_release";after("upload_release");{}) and
  .steps[8]==step("Prepare resume";"resume";admitted("success()";when("resume"));null;prepare("resume")) and
  (.steps[9]|upload("resume";after("resume"))) and
  .steps[10]==bind("resume";"bind_resume";after("upload_resume");{}) and
  .steps[11]==arming and .steps[12:27]==writes and
  .steps[27]==step("Collect outcome";"collect_outcome";admitted_write;null;publish("outcome")) and
  (.steps[28]|upload("outcome";cleanup_after("collect_outcome"))) and
  .steps[29:]==[bind("outcome";null;cleanup_after("upload_outcome");{}),
    step("Report publication";null;cleanup_after("admit");null;publish("report"))]; "release") |
true
