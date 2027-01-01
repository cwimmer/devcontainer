#!/usr/bin/env bats

load '../test_helper/common'
load '../test_helper/runner-server-go'
load_bats_helpers

@test "Runner.Server Go probe regressions pass offline" {
    local helpers="$REPO_ROOT/tests/test_helper"
    GOROOT=/nonexistent GOFIPS140=v1.99.0 \
        run runner_server_go go test -count=1 -timeout=30s \
        "$helpers/runner-server-http.go" "$helpers/runner-server-http_test.go" \
        "$helpers/runner-server-probe.go" "$helpers/runner-server-probe_test.go"
    assert_success
}
