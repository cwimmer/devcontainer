verify_runner_server_package() {
    local install_dir="$1" version="$2" architecture="$3"
    local apphost="$install_dir/Runner.Server" manifest="$install_dir/Runner.Server.deps.json"
    local file command actual expected

    if [[ -z "$version" ]]; then
        echo 'Runner.Server: expected version is empty' >&2
        return 1
    fi
    case "$architecture" in
        x64|arm64) ;;
        *) printf 'Runner.Server: unsupported runtime architecture: %s\n' "$architecture" >&2; return 1 ;;
    esac
    for file in Runner.Server Runner.Server.dll Runner.Server.runtimeconfig.json \
        System.Private.CoreLib.dll libcoreclr.so libhostfxr.so libhostpolicy.so; do
        if [[ ! -f "$install_dir/$file" ]]; then
            printf 'Runner.Server: missing %s\n' "$file" >&2
            return 1
        fi
    done
    if [[ ! -x "$apphost" ]]; then
        echo 'Runner.Server is not executable' >&2
        return 1
    fi

    if [[ ! -f "$manifest" || ! -r "$manifest" ]]; then
        echo 'Runner.Server.deps.json: expected a readable regular file' >&2
        return 1
    fi
    # jq replaces invalid UTF-8 when reading raw text. Detect any changed bytes.
    if ! cmp -s -- "$manifest" <(jq -Rsj . "$manifest"); then
        echo 'Runner.Server.deps.json: expected readable UTF-8' >&2
        return 1
    fi

    # fromjson checks the structure; check raw scalar spellings after masking strings.
    if ! jq -ne --rawfile manifest "$manifest" --arg project "Runner.Server/$version" \
        --arg suffix "/linux-$architecture" '
        ($manifest | try fromjson catch error("Runner.Server.deps.json: invalid JSON: \(.)")) as $package
        | if ($package | type) != "object" then error("Runner.Server.deps.json: expected an object") else . end
        | if ($manifest
              | gsub("\"(?:[^\"\\\\]|\\\\.)*\""; "\"\"")
              | all(scan("[^{}\\[\\]:, \t\r\n]+");
                    test("^(?:\"\"|true|false|null|-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)$")))
          then . else error("Runner.Server.deps.json: expected valid JSON literals and numbers") end
        | ($package.libraries
           | if type == "object" then with_entries(select(.key | startswith("Runner.Server/"))) else {} end) as $entries
        | if ($entries | keys) == [$project]
             and ($entries[$project] | type == "object" and .type == "project")
          then . else error("Runner.Server.deps.json: expected one project library \($project)") end
        | if ($package.runtimeTarget | type == "object" and
              (.name | type == "string" and startswith(".NETCoreApp,Version=") and endswith($suffix)))
          then true else error("Runner.Server.deps.json: expected .NETCoreApp runtime target ending in \($suffix)") end
    ' >/dev/null; then
        return 1
    fi

    # Look up PATH afresh, without changing the caller's hash table. Read NUL
    # terminated paths so a symlink target's trailing newline is significant.
    if ! command="$(hash -r; type -P Runner.Server)" ||
        ! IFS= read -r -d '' actual < <(realpath -ez -- "$command") ||
        ! IFS= read -r -d '' expected < <(realpath -ez -- "$apphost") ||
        [[ "$actual" != "$expected" ]]; then
        echo 'Runner.Server PATH does not resolve to the installed apphost' >&2
        return 1
    fi
}
