#!/usr/bin/env bash
set -euo pipefail
# The unselected matrix must be the only skipped dependency.
if [[ $2 == refs/heads/main && ($1 == push || $1 == workflow_dispatch) ]]; then
    expected=success:skipped:success
else
    expected=success:success:skipped
fi
echo "source=$3 native=$4 trusted=$5"
[[ $3:$4:$5 == "$expected" ]]
