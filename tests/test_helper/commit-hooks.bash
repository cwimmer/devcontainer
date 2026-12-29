copy_local_hooks() {
    local root=$1 dest=$2
    mkdir -p -- "$dest/scripts"
    cp -- "$root/scripts/validate-commit-message.sh" "$dest/scripts/"
    # Preserve production defaults and the local list without fetching remotes.
    awk '
        /^repos:/ { repos = 1 }
        /^  - repo:/ { keep = ($0 == "  - repo: local") }
        !repos || /^repos:/ || keep { print }
        keep && /^      - id:/ {
            hooks++
            source += ($3 == "source-tests")
            message += ($3 == "commit-message")
        }
        keep && /^        language: system$/ { systems++ }
        END {
            if (source != 1 || message != 1 || hooks != 2 || systems != 2) {
                print "expected source-tests and commit-message system hooks" > "/dev/stderr"
                exit 1
            }
        }
    ' "$root/.pre-commit-config.yaml" > "$dest/.pre-commit-config.yaml"
}

capture_incoming_message() {
    cat > "$1/.git/hooks/prepare-commit-msg" <<'SH'
#!/bin/sh
cp -- "$1" .git/incoming
SH
    chmod +x -- "$1/.git/hooks/prepare-commit-msg"
}
