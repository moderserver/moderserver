.PHONY: all help verify-all update-all build-all build-components build-image build-conformance run-qemu stop-qemu test-conformance test-conformance-runtime test-e2e test-upgrade

all: verify-all

help: ## Show this help message
	@echo "ModerServer Core Build & Verification Automation"
	@echo ""
	@echo "Usage:"
	@echo "  make <target>"
	@echo ""
	@echo "Available targets:"
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-24s\033[0m %s\n", $$1, $$2}'

verify-all: ## Run all static verifications (boilerplate, shellcheck, actionlint, yamllint, renovate, gitleaks, image tags, CRDs, upstream manifests)
	./hack/verify-all.sh

update-all: ## Update pinned versions (Renovate) and component CRDs in the working tree
	./hack/update-all.sh

build-all: build-components build-image build-conformance ## Build all platform components, OS image ISO, and conformance container

build-components: ## Build platform component container images (or COMPONENT=<name>)
	./hack/build-components.sh $(COMPONENT)

build-image: ## Build bootable unattended installer ISO (bundles platform images and offline packages)
	./os/build-image.sh

build-conformance: ## Build Conformance Suite container image
	./hack/build-conformance.sh

run-qemu: ## Install and run an interactive ModerServer QEMU virtual machine (Ctrl+C to stop)
	./hack/run-qemu.sh

stop-qemu: ## Stop and clean up the ModerServer QEMU virtual machine
	./hack/run-qemu.sh --stop

test-conformance: ## Run Static Conformance on platform components (or COMPONENT=<name>)
	./hack/test-conformance.sh $(COMPONENT)

test-conformance-runtime: ## Deploy platform layer and run live Runtime Conformance analysis
	./hack/test-conformance-runtime.sh $(NAMESPACE)

test-e2e: ## Install on a QEMU virtual machine and run the E2E suite (node, security, CIS, workloads, gateway, logins, reboot)
	./hack/test-e2e-qemu.sh

test-upgrade: ## Install the previous released version on a QEMU virtual machine, upgrade it to the working tree and test the return on failure
	./hack/test-upgrade-qemu.sh
