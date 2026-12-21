# syntax=docker/dockerfile:1
FROM ubuntu.azurecr.io/ubuntu:24.04_stable
ARG ASDF_VERSION=v0.20.2
ARG BATS_VERSION=1.14.0
ARG BATS_ASSERT_VERSION=2.1.0
ARG BATS_SUPPORT_VERSION=0.3.0
ARG DOCTL_VERSION=2.20.0
ARG GH_VERSION=2.108.0
ARG GOLANG_VERSION=1.27.5
ARG HELM_VERSION=4.3.3
ARG KIND_VERSION=0.33.0
ARG KUBECTX_VERSION=0.11.0
ARG KUBECTL_VERSION=1.38.0
ARG RUNNER_SERVER_VERSION=3.14.0
ARG TERRAFORM_DOCS_VERSION=0.25.1
ARG TERRAFORM_VERSION=1.17.3
ARG TFLINT_VERSION=0.66.0
ARG TRIVY_VERSION=0.77.0
ARG UPDATECLI_VERSION=0.127.0
ARG YQ_VERSION=4.55.1
ARG TARGETARCH

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y \
    ca-certificates \
    libc6 \
    libgcc-s1 \
    libgssapi-krb5-2 \
    libicu74 \
    libssl3t64 \
    libstdc++6 \
    tzdata \
    zlib1g \
    unzip \
    curl \
    git \
    make \
    bash \
    python3 \
    python3-venv \
    sed \
    coreutils \
    python3-pip \
    pipx \
    jq \
    wget \
    direnv \
    golang-go \
    httpie \
    iproute2 \
    iputils-ping \
    socat \
    dnsutils \
    ripgrep \
    file

RUN install -d -m 0755 /etc/apt/keyrings \
    && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      -o /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update \
    && apt-get install -y gh=$GH_VERSION

RUN GOBIN=/usr/local/bin go install github.com/asdf-vm/asdf/cmd/asdf@$ASDF_VERSION

COPY scripts/.bashrc /tmp/.bashrc
RUN install -D -m 0755 -o root -g root /tmp/.bashrc /root/.bashrc
RUN rm /tmp/.bashrc

ENV PATH="/root/.asdf/bin:/root/.asdf/shims:/root/.local/bin:$PATH"

RUN asdf plugin add terraform
RUN asdf install terraform $TERRAFORM_VERSION

# Install Python-based development tools
RUN pipx install pre-commit==4.7.0
RUN pipx install commitizen  # Tool for creating Conventional Commits

RUN wget https://github.com/digitalocean/doctl/releases/download/v$DOCTL_VERSION/doctl-$DOCTL_VERSION-linux-amd64.tar.gz
RUN tar xf doctl-$DOCTL_VERSION-linux-amd64.tar.gz
RUN install -D -m 0755 -o root -g root doctl /usr/local/bin/
RUN rm doctl-$DOCTL_VERSION-linux-amd64.tar.gz doctl

RUN asdf plugin add kubectl
RUN asdf install kubectl $KUBECTL_VERSION
RUN asdf plugin add terraform-docs https://github.com/looztra/asdf-terraform-docs
RUN asdf install terraform-docs $TERRAFORM_DOCS_VERSION
RUN asdf plugin add tflint https://github.com/skyzyx/asdf-tflint
RUN asdf install tflint $TFLINT_VERSION
RUN asdf plugin add trivy https://github.com/zufardhiyaulhaq/asdf-trivy.git
RUN asdf install trivy $TRIVY_VERSION
RUN asdf plugin add golang https://github.com/asdf-community/asdf-golang.git
RUN asdf install golang $GOLANG_VERSION
RUN asdf plugin add bats https://github.com/timgluz/asdf-bats.git
RUN asdf install bats $BATS_VERSION
RUN asdf plugin add helm
RUN asdf install helm $HELM_VERSION
RUN asdf plugin add kind
RUN asdf install kind $KIND_VERSION
RUN asdf plugin add kubectx https://github.com/virtualstaticvoid/asdf-kubectx.git
RUN asdf install kubectx $KUBECTX_VERSION
RUN asdf plugin add updatecli https://github.com/updatecli/asdf-updatecli.git
RUN asdf install updatecli $UPDATECLI_VERSION
RUN asdf plugin add yq https://github.com/sudermanjr/asdf-yq.git
RUN asdf install yq $YQ_VERSION

RUN case "$TARGETARCH" in \
        amd64) runtime_arch=x64 ;; \
        arm64) runtime_arch=arm64 ;; \
        *) echo "Unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac \
    && curl -fsSL "https://github.com/ChristopherHX/runner.server/releases/download/v${RUNNER_SERVER_VERSION}/runner.server-linux-${runtime_arch}.tar.gz" -o /tmp/runner-server.tar.gz \
    && mkdir -p /opt/runner-server \
    && tar -xzf /tmp/runner-server.tar.gz -C /opt/runner-server \
    && rm /tmp/runner-server.tar.gz \
    && test -x /opt/runner-server/Runner.Server \
    && for file in Runner.Server.dll Runner.Server.runtimeconfig.json System.Private.CoreLib.dll libcoreclr.so libhostfxr.so libhostpolicy.so; do \
        test -f "/opt/runner-server/$file" || exit 1; \
    done \
    && test -f /opt/runner-server/appsettings.json \
    && test -d /opt/runner-server/wwwroot \
    && test -f /opt/runner-server/wwwroot/index.html \
    && jq -er '.files | if type == "object" and length > 0 and all(.[]; type == "string" and startswith("/") and (split("/") | index("..") | not) and (test("[[:cntrl:]]") | not)) then .[] else error("invalid web asset manifest") end' \
       /opt/runner-server/wwwroot/asset-manifest.json > /tmp/runner-server-web-assets \
    && while IFS= read -r asset; do \
        test -f "/opt/runner-server/wwwroot$asset" || { echo "Missing Runner.Server web asset: $asset" >&2; exit 1; }; \
    done < /tmp/runner-server-web-assets \
    && rm /tmp/runner-server-web-assets \
    && jq -e --arg version "$RUNNER_SERVER_VERSION" --arg arch "$runtime_arch" \
       '(.libraries | to_entries | map(select(.key | startswith("Runner.Server/")))) as $entries | \
        ($entries | length) == 1 and $entries[0].key == ("Runner.Server/" + $version) and \
        $entries[0].value.type == "project" and \
        (.runtimeTarget.name | startswith(".NETCoreApp,Version=") and endswith("/linux-" + $arch)) and \
        (.runtimeTarget.name as $target | .targets[$target][("Runner.Server/" + $version)].runtime | has("Runner.Server.dll"))' \
       /opt/runner-server/Runner.Server.deps.json > /dev/null \
    && jq -r '.runtimeTarget.name as $target | .targets[$target] | .[] | ((.runtime // {}) + (.native // {})) | keys[]' \
       /opt/runner-server/Runner.Server.deps.json > /tmp/runner-server-assets \
    && test -s /tmp/runner-server-assets \
    && while IFS= read -r asset; do \
        case "$asset" in */|*/_._|_._) continue ;; esac; \
        test -f "/opt/runner-server/${asset##*/}" || { echo "Missing Runner.Server asset: $asset" >&2; exit 1; }; \
    done < /tmp/runner-server-assets \
    && rm /tmp/runner-server-assets \
    && jq -r '.runtimeTarget.name as $target | .targets[$target] | .[] | (.resources // {}) | keys[]' \
       /opt/runner-server/Runner.Server.deps.json > /tmp/runner-server-resources \
    && while IFS= read -r asset; do \
        file="${asset##*/}"; directory="${asset%/*}"; culture="${directory##*/}"; \
        test -f "/opt/runner-server/$culture/$file" || { echo "Missing Runner.Server resource: $asset" >&2; exit 1; }; \
    done < /tmp/runner-server-resources \
    && rm /tmp/runner-server-resources \
    && ln -s /opt/runner-server/Runner.Server /usr/local/bin/Runner.Server \
    && ln -s /opt/runner-server/Runner.Client /usr/local/bin/Runner.Client

# BATS helper libraries (loaded from /usr/local/share/bats-{support,assert} by .bats tests)
RUN git clone --depth 1 --branch v$BATS_SUPPORT_VERSION \
        https://github.com/bats-core/bats-support.git /usr/local/share/bats-support
RUN git clone --depth 1 --branch v$BATS_ASSERT_VERSION \
        https://github.com/bats-core/bats-assert.git /usr/local/share/bats-assert

# Seed the shared test cache using the checkout's authoritative inputs.
COPY Dockerfile /usr/local/share/devcontainer-test-setup/Dockerfile
COPY tests/requirements.txt /usr/local/share/devcontainer-test-setup/tests/requirements.txt
COPY tests/test_helper/test_environment.py /usr/local/share/devcontainer-test-setup/tests/test_helper/test_environment.py
RUN mkdir -p /usr/local/share/devcontainer-test-setup/tools \
    && ln -s "$(asdf where bats "$BATS_VERSION")" /usr/local/share/devcontainer-test-setup/tools/bats \
    && ln -s /usr/local/share/bats-support /usr/local/share/devcontainer-test-setup/tools/bats-support \
    && ln -s /usr/local/share/bats-assert /usr/local/share/devcontainer-test-setup/tools/bats-assert \
    && python3 /usr/local/share/devcontainer-test-setup/tests/test_helper/test_environment.py setup

# Write default asdf tool versions for optional use by consumers.
# See README.md for usage instructions.
RUN printf '%s\n' \
    "golang $GOLANG_VERSION" \
    "bats $BATS_VERSION" \
    "helm $HELM_VERSION" \
    "kind $KIND_VERSION" \
    "kubectx $KUBECTX_VERSION" \
    "kubectl $KUBECTL_VERSION" \
    "terraform $TERRAFORM_VERSION" \
    "terraform-docs $TERRAFORM_DOCS_VERSION" \
    "tflint $TFLINT_VERSION" \
    "trivy $TRIVY_VERSION" \
    "updatecli $UPDATECLI_VERSION" \
    "yq $YQ_VERSION" \
    > /usr/local/share/asdf-tool-versions

# Record build timestamp in an OS-release style file.
# This creates /etc/cwimmer-info containing a single line like:
# BUILD_DATE=2026-02-20T14:23:00+00:00
RUN date -u --iso-8601=seconds | awk '{print "BUILD_DATE="$0}' > /etc/cwimmer-info
