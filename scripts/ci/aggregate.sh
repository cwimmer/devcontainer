#!/usr/bin/env bash
set -euo pipefail
# The unselected matrix must be the only skipped dependency.
if [[ ${GITHUB_REPOSITORY-} == cwimmer/devcontainer &&
    ($2 == refs/heads/main || $2 == refs/heads/v1) && $1 == push ]]; then
    expected=success:skipped:success
else
    expected=success:success:skipped
fi
echo "source=$3 native=$4 trusted=$5"
[[ $3:$4:$5 == "$expected" ]]
