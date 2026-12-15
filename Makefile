# archminimal-browser — run `make help`.
#
# Hardened Firefox: the signed Arch package plus one root-owned, locked policy file
# (ADR 0001). Nothing in your Firefox profile is touched.
#
#   make deps            # firefox from the official repos
#   sudo make install    # copy the policy to /etc/firefox/policies/
#   make check           # installed, identical, root-owned
#   sudo make uninstall  # remove the policy (Firefox defaults return on next start)

SHELL         := /bin/bash
.DEFAULT_GOAL := help

POLICY_SRC    := etc/firefox/policies/policies.json
POLICY_DIR    := /etc/firefox/policies
POLICY        := /etc/firefox/policies/policies.json
SCHEMA        := schema/policies-schema-162.json

.PHONY: help deps install uninstall check lint

help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z_-]+:.*##/ {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

define need_root
	@if [ "$$(id -u)" -ne 0 ]; then echo "error: run with sudo: sudo make $@"; exit 1; fi
endef

deps: ## Install Firefox (official, signed Arch package)
	sudo pacman -S --needed firefox

install: lint ## Install the locked policy (root)
	$(need_root)
	install -d -o root -g root -m 0755 /etc/firefox $(POLICY_DIR)
	install -o root -g root -m 0644 $(POLICY_SRC) $(POLICY)
	@./check.sh
	@echo "Restart Firefox, then open about:policies: every policy Active, no Errors tab."

uninstall: ## Remove the policy (root)
	$(need_root)
	rm -f /etc/firefox/policies/policies.json
	-rmdir /etc/firefox/policies /etc/firefox 2>/dev/null
	@echo "Removed. Firefox uses its defaults from the next start."

check: ## Verify the installed policy against the repo
	@./check.sh

lint: ## Validate the policy against Firefox's schema, shellcheck
	@python3 -I bin/lint-policies $(POLICY_SRC) $(SCHEMA)
	@if command -v shellcheck >/dev/null; then shellcheck check.sh && echo "shellcheck: ok"; else echo "shellcheck: not installed, skipped"; fi
