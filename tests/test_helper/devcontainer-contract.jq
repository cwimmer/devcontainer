def require(condition; $field; $expected):
  if condition then . else error("\($field): expected \($expected)") end;

def object_at($field):
  require(type == "object"; $field; "an object");

def document($file):
  require(length == 1; $file; "exactly one JSON document")
  | .[0] | object_at($file);

def expect(actual; $field; $expected):
  require(actual == $expected; $field; ($expected | tojson));

"ghcr.io/devcontainers/features/docker-in-docker" as $feature_repo
| "\($feature_repo):4" as $feature
| "sha256:fae40f3c8be5a7c3b0db344c1d30341bc2c91ba38d1d5b14cd2ad72e6d65d084" as $digest
| $config | document("devcontainer.json")
| require((.build | type) == "object"; "build"; "an object")
| expect(.build.dockerfile; "build.dockerfile"; "../Dockerfile.OpenCode2")
| expect(.build.context; "build.context"; "..")
| expect(.build.options; "build.options"; ["--pull"])
| expect(.postStartCommand; "postStartCommand"; ["bash", ".devcontainer/post-start.sh"])
| expect(.waitFor; "waitFor"; "postStartCommand")
| expect(.mounts; "mounts"; [
    "source=devcontainer-opencode2-data,target=/root/.local/share/opencode,type=volume"
  ])
| reduce ("initializeCommand", "onCreateCommand", "updateContentCommand",
          "postCreateCommand", "postAttachCommand") as $hook
    (.; require(has($hook) | not; $hook; "the key to be absent"))
| require((.features | type) == "object"; "features"; "an object")
| expect(.features[$feature]; "features.\($feature)"; {})
| .customizations | object_at("customizations")
| .vscode | object_at("customizations.vscode")
| expect(.extensions; "customizations.vscode.extensions"; [
    "ms-vscode.makefile-tools", "redhat.vscode-yaml", "DavidAnson.vscode-markdownlint",
    "Gruntfuggly.todo-tree", "sst-dev.opencode"
  ])
| $lock | document("devcontainer-lock.json")
| .features | object_at("lock.features")
| .[$feature] | object_at("lock.features.\($feature)")
| expect(.version; "lock.features.\($feature).version"; "4.1.3")
| expect(.resolved; "lock.features.\($feature).resolved"; "\($feature_repo)@\($digest)")
| expect(.integrity; "lock.features.\($feature).integrity"; $digest)
| true
