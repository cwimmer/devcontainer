runner_server_go() (
    cd "$REPO_ROOT" || return
    env -u GOOS -u GOARCH -u GOAMD64 -u GOARM -u GOARM64 -u GO386 \
        -u GOMIPS -u GOMIPS64 -u GOPPC64 -u GORISCV64 -u GOWASM \
        -u GOFLAGS -u GOEXPERIMENT -u GOROOT -u GOFIPS140 \
        GOENV=off GOTOOLCHAIN=local GO111MODULE=off GOWORK=off \
        GOPROXY=off GOSUMDB=off CGO_ENABLED=0 "$@"
)
