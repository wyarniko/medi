# Medi — common tasks. Run `make` to build, install and launch.

BUNDLE_ID := com.yarniko.medi
APP       := $(HOME)/Applications/Medi.app

.DEFAULT_GOAL := install
.PHONY: install build test run logs permissions cert clean help

install: ## Build, install to ~/Applications and (re)launch
	@./scripts/build-app.sh --install

build: ## Build build/Medi.app without installing
	@./scripts/build-app.sh

test: ## Run unit tests
	@xcrun swift test

run: ## Launch the installed app
	@open "$(APP)"

logs: ## Stream Medi's logs (Ctrl-C to stop)
	@/usr/bin/log stream --info --style compact --predicate 'subsystem == "$(BUNDLE_ID)"'

permissions: ## Drop stale privacy grants and relaunch; then enable Medi in Accessibility
	@tccutil reset Accessibility $(BUNDLE_ID)
	@tccutil reset PostEvent $(BUNDLE_ID)
	@tccutil reset ListenEvent $(BUNDLE_ID)
	@pkill -x Medi 2>/dev/null; sleep 1; open "$(APP)"
	@echo "Now enable Medi in System Settings › Privacy & Security › Accessibility."

cert: ## One-time: create the signing certificate (run from Terminal.app)
	@./scripts/make-signing-cert.sh

clean: ## Remove build products
	@rm -rf .build build

help: ## Show this list
	@grep -E '^[a-z]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{ printf "  make %-12s %s\n", $$1, $$2 }'
