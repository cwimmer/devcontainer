#!/usr/bin/env bats

load 'test_helper/common'
load_bats_helpers

@test "base image pins yq to stable v4" {
    grep -Ex 'ARG YQ_VERSION=4\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)' "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server keeps a target-architecture self-contained release" {
    grep -Ex 'ARG RUNNER_SERVER_VERSION=(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)' "$REPO_ROOT/Dockerfile"
    grep -Fx 'ARG TARGETARCH' "$REPO_ROOT/Dockerfile"
    grep -F 'amd64) runtime_arch=x64' "$REPO_ROOT/Dockerfile"
    grep -F 'arm64) runtime_arch=arm64' "$REPO_ROOT/Dockerfile"
    grep -F 'Unsupported architecture' "$REPO_ROOT/Dockerfile"
    grep -F "runner.server-linux-\${runtime_arch}.tar.gz" "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server installation validates upstream release identity" {
    grep -F 'Runner.Server.deps.json' "$REPO_ROOT/Dockerfile"
    grep -F "\"Runner.Server/\" + \$version" "$REPO_ROOT/Dockerfile"
    grep -F '".NETCoreApp,Version=")' "$REPO_ROOT/Dockerfile"
    grep -F "endswith(\"/linux-\" + \$arch)" "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server build verifies essential self-contained files" {
    local file
    for file in Runner.Server.dll Runner.Server.runtimeconfig.json System.Private.CoreLib.dll libcoreclr.so libhostfxr.so libhostpolicy.so; do
        grep -E '^[[:space:]]*&& for file in .*; do \\$' "$REPO_ROOT/Dockerfile" | grep -Fw "$file"
    done
    grep -F "test -f \"/opt/runner-server/\$file\" || exit 1" "$REPO_ROOT/Dockerfile"
    grep -F '(.runtime // {}) + (.native // {})' "$REPO_ROOT/Dockerfile"
    grep -F "test -f \"/opt/runner-server/\${asset##*/}\"" "$REPO_ROOT/Dockerfile"
    grep -F 'System.Private.CoreLib.dll' "$REPO_ROOT/Dockerfile"
    grep -F 'appsettings.json' "$REPO_ROOT/Dockerfile"
    grep -F 'wwwroot' "$REPO_ROOT/Dockerfile"
    grep -F 'asset-manifest.json' "$REPO_ROOT/Dockerfile"
    grep -F 'wwwroot/index.html' "$REPO_ROOT/Dockerfile"
    grep -F '.resources' "$REPO_ROOT/Dockerfile"
    grep -F 'Runner.Server.dll")' "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server native prerequisites preserve existing image variants" {
    local dependency variant
    for dependency in ca-certificates libc6 libgcc-s1 libgssapi-krb5-2 libicu74 libssl3t64 libstdc++6 tzdata zlib1g; do
        awk -v name="$dependency" '$1 == name { found = 1 } END { exit !found }' "$REPO_ROOT/Dockerfile"
    done
    grep -F 'DEBIAN_FRONTEND=noninteractive apt-get install' "$REPO_ROOT/Dockerfile"
    for variant in Dockerfile.OpenCode Dockerfile.OpenCode2; do
        grep -Fx 'FROM ghcr.io/cwimmer/devcontainer:latest' "$REPO_ROOT/$variant"
    done
}
