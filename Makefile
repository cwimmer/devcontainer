CONTAINER_NAME:=ghcr.io/cwimmer/devcontainer
TAG:=latest
OPENCODE_TAG:=opencode
OPENCODE_DOCKERFILE:=Dockerfile.OpenCode
OPENCODE2_TAG:=opencode2
OPENCODE2_DOCKERFILE:=Dockerfile.OpenCode2
HOST_ARCH:=$(shell uname -m)
NATIVE_PLATFORM:=$(if $(filter aarch64 arm64,$(HOST_ARCH)),linux/arm64,linux/amd64)

.PHONY: test
test: Dockerfile builder
	docker buildx build \
	--platform linux/amd64,linux/arm64 \
	--tag $(CONTAINER_NAME):$(TAG) .
	docker buildx build --load \
	--platform $(NATIVE_PLATFORM) \
	--tag $(CONTAINER_NAME):$(TAG) .
	docker run --rm $(CONTAINER_NAME):$(TAG) cat /usr/local/share/asdf-tool-versions
	docker run --rm $(CONTAINER_NAME):$(TAG) sh -lc 'ln -sf /usr/local/share/asdf-tool-versions ~/.tool-versions && bats --version'
	docker run --rm $(CONTAINER_NAME):$(TAG) gh --version
	docker run --rm -e ASDF_BATS_VERSION=$$(grep '^ARG BATS_VERSION=' Dockerfile | cut -d= -f2) \
		-v "$(CURDIR):/repo" -w /repo/tests \
		$(CONTAINER_NAME):$(TAG) \
		bash /repo/tests/run-image-tests.sh

.PHONY: test_opencode
test_opencode: $(OPENCODE_DOCKERFILE) builder test
	docker buildx build \
	--platform linux/amd64,linux/arm64 \
	--tag $(CONTAINER_NAME):$(OPENCODE_TAG) -f $(OPENCODE_DOCKERFILE) .
	docker buildx build --load \
	--platform $(NATIVE_PLATFORM) \
	--tag $(CONTAINER_NAME):$(OPENCODE_TAG) -f $(OPENCODE_DOCKERFILE) .
	docker run --rm $(CONTAINER_NAME):$(OPENCODE_TAG) cat /usr/local/share/asdf-tool-versions
	docker run --rm $(CONTAINER_NAME):$(OPENCODE_TAG) opencode --version

.PHONY: builder
builder:
	docker buildx inspect builder || docker buildx create --name builder
	docker buildx use builder
	docker buildx inspect --bootstrap

.PHONY: clean
clean:
	-docker buildx rm builder
	-docker rmi $(CONTAINER_NAME):$(TAG)
	-docker rmi $(CONTAINER_NAME):$(OPENCODE_TAG)
	-docker rmi $(CONTAINER_NAME):$(OPENCODE2_TAG)

.PHONY: test_native
test_native: Dockerfile builder
	docker buildx build --load \
	--tag $(CONTAINER_NAME):$(TAG) .
	docker run --rm $(CONTAINER_NAME):$(TAG) cat /usr/local/share/asdf-tool-versions
	docker run --rm $(CONTAINER_NAME):$(TAG) sh -lc 'ln -sf /usr/local/share/asdf-tool-versions ~/.tool-versions && bats --version'
	docker run --rm $(CONTAINER_NAME):$(TAG) gh --version
	docker run --rm -e ASDF_BATS_VERSION=$$(grep '^ARG BATS_VERSION=' Dockerfile | cut -d= -f2) \
		-v "$(CURDIR):/repo" -w /repo/tests \
		$(CONTAINER_NAME):$(TAG) \
		bash /repo/tests/run-image-tests.sh

.PHONY: test_native_opencode
test_native_opencode: $(OPENCODE_DOCKERFILE) builder test_native
	docker buildx build --load \
	--tag $(CONTAINER_NAME):$(OPENCODE_TAG) -f $(OPENCODE_DOCKERFILE) .
	docker run --rm $(CONTAINER_NAME):$(OPENCODE_TAG) cat /usr/local/share/asdf-tool-versions
	docker run --rm $(CONTAINER_NAME):$(OPENCODE_TAG) opencode --version

.PHONY: test_opencode2
test_opencode2: $(OPENCODE2_DOCKERFILE) builder test
	docker buildx build \
	--platform linux/amd64,linux/arm64 \
	--pull \
	--tag $(CONTAINER_NAME):$(OPENCODE2_TAG) -f $(OPENCODE2_DOCKERFILE) .
	docker buildx build --load \
	--platform $(NATIVE_PLATFORM) \
	--pull \
	--tag $(CONTAINER_NAME):$(OPENCODE2_TAG) -f $(OPENCODE2_DOCKERFILE) .
	sh scripts/verify-opencode2.sh "$(CONTAINER_NAME):$(OPENCODE2_TAG)"

.PHONY: test_native_opencode2
test_native_opencode2: $(OPENCODE2_DOCKERFILE) builder test_native
	docker buildx build --load \
	--platform $(NATIVE_PLATFORM) \
	--pull \
	--tag $(CONTAINER_NAME):$(OPENCODE2_TAG) -f $(OPENCODE2_DOCKERFILE) .
	sh scripts/verify-opencode2.sh "$(CONTAINER_NAME):$(OPENCODE2_TAG)"

.PHONY: pre-commit
pre-commit:
	pre-commit install
	pre-commit autoupdate
	pre-commit run --all-files

UPGRADE_TARGETS := \
	upgrade-terraform upgrade-golang upgrade-kubectl \
	upgrade-tflint upgrade-trivy upgrade-terraform-docs \
	upgrade-doctl upgrade-gh upgrade-bats upgrade-helm \
	upgrade-kind upgrade-kubectx upgrade-svu upgrade-updatecli upgrade-yq \
	upgrade-runner-server upgrade-asdf upgrade-nodejs \
	upgrade-opencode upgrade-opencode2 upgrade-pre-commit upgrade-reuse \
	upgrade-github-actions

.PHONY: upgrade
upgrade:
	@for target in $(UPGRADE_TARGETS); do \
		$(MAKE) "$$target" || exit $$?; \
	done

.PHONY: install-dev-tools
install-dev-tools:
	@set -eu; \
	unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX \
		GIT_IMPLICIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES \
		GIT_GRAFT_FILE GIT_SHALLOW_FILE GIT_NAMESPACE; \
	fail() { \
		printf 'Development container setup failed: %s (exit %s)\n' "$$1" "$$2" >&2; \
		exit "$$2"; \
	}; \
	bash scripts/image-prerequisites.sh || \
		fail 'image prerequisites; rebuild with the updated published base' $$?; \
	if ! root=$$(git rev-parse --show-toplevel) || [ "$$root" != "$$(pwd -P)" ]; then \
		echo 'Expected the workspace itself to be the Git checkout root.' >&2; \
		fail 'Git checkout root' 1; \
	fi; \
	make setup_tests || fail 'test dependencies' $$?; \
	bash scripts/ci/workflow-parser.sh setup || fail 'workflow parser' $$?; \
	pre-commit install --install-hooks || fail 'Git hooks' $$?; \
	echo 'Development container setup complete.'

.PHONY: setup_tests
setup_tests:
	bash scripts/bats-tools.sh setup

.PHONY: test_source
test_source:
	bash tests/run-source-tests.sh

.PHONY: test_all
test_all:
	env -u SKIP pre-commit run --all-files
	$(MAKE) test_opencode test_opencode2

.PHONY: upgrade-terraform
upgrade-terraform:
	@echo "Updating Terraform version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/terraform.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-golang
upgrade-golang:
	@echo "Updating Go version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/golang.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-kubectl
upgrade-kubectl:
	@echo "Updating kubectl version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/kubectl.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-tflint
upgrade-tflint:
	@echo "Updating tflint version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/tflint.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-trivy
upgrade-trivy:
	@echo "Updating trivy version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/trivy.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-terraform-docs
upgrade-terraform-docs:
	@echo "Updating terraform-docs version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/terraform-docs.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-doctl
upgrade-doctl:
	@echo "Updating doctl version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/doctl.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-gh
upgrade-gh:
	@echo "Updating GitHub CLI version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/gh.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-bats
upgrade-bats:
	@echo "Updating bats version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/bats.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-helm
upgrade-helm:
	@echo "Updating helm version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/helm.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-kind
upgrade-kind:
	@echo "Updating kind version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/kind.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-kubectx
upgrade-kubectx:
	@echo "Updating kubectx version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/kubectx.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-svu
upgrade-svu:
	@echo "Updating svu version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/svu.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-updatecli
upgrade-updatecli:
	@echo "Updating Updatecli version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/updatecli.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-yq
upgrade-yq:
	@echo "Updating yq version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/yq.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-runner-server
upgrade-runner-server:
	@echo "Updating Runner.Server version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/runner-server.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-asdf
upgrade-asdf:
	@echo "Updating asdf version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/asdf.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-nodejs
upgrade-nodejs:
	@echo "Updating Node.js version in Dockerfile.OpenCode..."
	updatecli pipeline apply --config updatecli.d/nodejs.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-opencode
upgrade-opencode:
	@echo "Updating OpenCode v1 version in Dockerfile.OpenCode..."
	updatecli pipeline apply --config updatecli.d/opencode.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-opencode2
upgrade-opencode2:
	@echo "Updating OpenCode v2 version in Dockerfile.OpenCode2..."
	updatecli pipeline apply --config updatecli.d/opencode2.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-pre-commit
upgrade-pre-commit:
	@echo "Updating pre-commit version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/pre-commit.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-reuse
upgrade-reuse:
	@echo "Updating REUSE version in Dockerfile..."
	updatecli pipeline apply --config updatecli.d/reuse.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check

.PHONY: upgrade-github-actions
upgrade-github-actions:
	@echo "Updating GitHub Actions..."
	updatecli pipeline apply --config updatecli.d/github-actions.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check
