#!/usr/bin/env bats

load 'test_helper/common'
load_bats_helpers

@test "Dockerfile installs pinned gh version" {
    run grep -Fq -- "apt-get install -y gh=\$GH_VERSION" "$REPO_ROOT/Dockerfile"
    assert_success
}
