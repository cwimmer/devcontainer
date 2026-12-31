#!/usr/bin/env bash
set -euo pipefail

bin=$(mktemp -d "${RUNNER_TEMP:?}/svu.XXXXXX")
archive="$bin/svu_3.4.4_linux_amd64.tar.gz"
url=https://github.com/caarlos0/svu/releases/download/v3.4.4
curl -fsSL -o "$archive" "$url/${archive##*/}"
sha=f113776c1c4c2a2a3c6e27991efaa8071aafc1ec5644fa77ff809ec69aacd5da
echo "$sha  $archive" | sha256sum -c -
tar -xzf "$archive" -C "$bin" svu
version=$("$bin/svu" --version)
actual=$(awk '$1=="GitVersion:" {print $2}' <<<"$version")
[[ $actual == 3.4.4 ]]
rm -- "$archive"
echo "$bin" >> "${GITHUB_PATH:?}"
