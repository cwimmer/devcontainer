#!/usr/bin/env bats

load 'test_helper/common'
load_bats_helpers

@test "README lists file as apt-managed" {
    run grep -Fq -- '| file | apt |' "$REPO_ROOT/README.md"
    assert_success
}

