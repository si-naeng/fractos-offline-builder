REPO_ROOT ?=
FRACTOS_REPO_ROOT_ARG := $(if $(REPO_ROOT),--repo-root $(REPO_ROOT),)
OUTPUT ?=
BUNDLE ?= $(if $(OUTPUT),$(OUTPUT),$(if $(REPO_ROOT),$(REPO_ROOT)/build/offline-bundle,$(PWD)/build/offline-bundle))
OUTPUT_ARG := $(if $(OUTPUT),--output $(OUTPUT),)

.PHONY: dry-run bundle verify prereqs repos

dry-run:
	bash scripts/build_offline_bundle.sh $(FRACTOS_REPO_ROOT_ARG) $(OUTPUT_ARG) --dry-run --include-gpu

bundle:
	bash scripts/build_offline_bundle.sh $(FRACTOS_REPO_ROOT_ARG) $(OUTPUT_ARG) --include-gpu --auto-pull-chart-images

verify:
	bash scripts/verify_offline_bundle.sh $(BUNDLE)

prereqs:
	sudo bash scripts/install_bundle_host_prereqs.sh

repos:
	sudo bash scripts/configure_bundle_package_repos.sh v1.34
