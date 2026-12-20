pin_fixture() { printf '%s\n' "$1" > "$BATS_TEST_TMPDIR/Dockerfile"; }
pin() { (cd "$BATS_TEST_TMPDIR" && bash "$CI_SCRIPTS/updatecli-version.sh" Dockerfile); }
