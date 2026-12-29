# Makefile
# Canonical local development and verification commands for yaml-util.

# Last tested 2026-10-20 (Linux, pinned Go active, writable caches):
# ci (includes check/lint), test-race, coverage. All passed.
# All 18 target recipes expand with valid shell syntax.

SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help
.DELETE_ON_ERROR:

APP_NAME := yaml-util
GO_ROOT ?= $(shell ./scripts/EnsureGoToolchain.sh)
GO_BIN ?= $(GO_ROOT)/bin
GO ?= $(GO_BIN)/go
GO_VERSION ?= $(shell tr -d '[:space:]' < .go-version)
GO_TOOLCHAIN ?= local
GO_LOCAL_ENV = GOTOOLCHAIN=local GOROOT="$(GO_ROOT)" PATH="$(GO_BIN):$(PATH)"
GO_RUN = $(GO_LOCAL_ENV) $(GO)
GO_OFFLINE = GOPROXY=off $(GO_RUN)
BIN_DIR ?= $(CURDIR)/bin
COVERAGE_FILE ?= coverage.out
# golangci-lint v2 supports Go from .go-version. Never downgrade to v1 as a workaround;
# rebuild the pinned v2 binary with the repository Go toolchain instead.
GOLANGCI_LINT_VERSION ?= v2.14.0
GOLANGCI_LINT_MODULE ?= github.com/golangci/golangci-lint/v2/cmd/golangci-lint
GOLANGCI_LINT_TIMEOUT ?= 5m
GO_TOOLS_CACHE_ROOT ?= $(HOME)/.cache/go-tools
# Reuse pinned binaries across repositories with matching Go and platform.
GOLANGCI_LINT_BIN ?= $(GO_TOOLS_CACHE_ROOT)/golangci-lint/$(GOLANGCI_LINT_VERSION)/go$(GO_VERSION)/$(shell $(GO_RUN) env GOOS)-$(shell $(GO_RUN) env GOARCH)/golangci-lint
GO_TEST_FLAGS ?=
PKGS ?= ./...

.PHONY: ensure-go-local toolchain-setup toolchain-test setup-toolchain-test
.PHONY: help all doctor deps tidy update upgrade tools format format-check vet lint test test-race coverage build check ci clean modernize-check golangci-lint-bin

help:
	@printf '%s\n' \
	  'yaml-util Make targets:' \
	  '  make doctor       - Verify the local Go development toolchain.' \
	  '  make toolchain-setup - Explicitly obtain the shared pinned Go compiler.' \
	  '  make toolchain-test - Verify compiler selection without network.' \
	  '  make deps         - Explicitly download and verify module dependencies.' \
	  '  make tools        - Explicitly prepare the pinned linter.' \
	  '  make format       - Apply gofmt simplifications to Go source.' \
	  '  make format-check - Fail when Go source is not gofmt clean.' \
	  '  make lint         - Run golangci-lint using the repository-pinned version.' \
	  '  make modernize-check - Check for Go modernization suggestions.' \
	  '  make test         - Run the Go test suite.' \
	  '  make test-race    - Run tests with the race detector.' \
	  '  make coverage     - Write $(COVERAGE_FILE) with package coverage.' \
	  '  make build        - Compile the project.' \
	  '  make check        - Run formatting, vet, lint, modernization, race tests, and build.' \
	  '  make ci           - Download dependencies and run make check.' \
	  '  make clean        - Remove generated build/test artifacts.' \
	  ''
	@printf '%s\n' \
	  '  Additional Make targets:' \
	  '  make help                   - Display available Make targets.' \
	  '  make all                    - Alias for make build.' \
	  '  make tidy                   - Normalize Go module files (modifies files).' \
	  '  make update                 - Upgrade dependencies and tidy modules (modifies files).' \
	  '  make upgrade                - Update compatible patch dependencies, verify and check.' \
	  '  make vet                    - Run go vet across packages.' \
	  '  make golangci-lint-bin      - Install or verify the shared versioned linter binary (internal).' \
	  '  make go-version-check       - Check the pinned Go version/module contract.'

all: build

ensure-go-local:
	@test "$(GO_TOOLCHAIN)" = local || { echo "GO_TOOLCHAIN must be local; use make toolchain-setup explicitly." >&2; exit 1; }
	@test -n "$(GO_ROOT)" && test -x "$(GO_ROOT)/bin/go" || { echo "Matching Go toolchain unavailable; run make toolchain-setup." >&2; exit 1; }

toolchain-setup:
	@./scripts/EnsureGoToolchain.sh --install

toolchain-test:
	@bash scripts/test-go-toolchain.sh

setup-toolchain-test:
	@bash scripts/test-toolchain-setup.sh

doctor: ensure-go-local
	@command -v "$(GO)" >/dev/null || { echo "Go is required but was not found in PATH." >&2; exit 1; }
	@$(GO_RUN) version
	@actual="$$($(GO_RUN) env GOVERSION)"; expected="go$(GO_VERSION)"; \
	if [[ "$$actual" != "$$expected" ]]; then echo "Go toolchain mismatch: expected $$expected from .go-version, got $$actual." >&2; exit 1; fi
	@$(GO_RUN) env GOMOD

deps: doctor
	$(GO_RUN) mod download
	$(GO_RUN) mod verify

tidy: doctor
	$(GO_RUN) mod tidy

update: doctor
	$(GO_RUN) get -u ./...
	$(GO_RUN) mod tidy

upgrade: doctor
	$(GO_RUN) get -u=patch ./...
	$(GO_RUN) mod tidy
	$(GO_RUN) mod verify
	$(MAKE) ci

# Never traverse hidden caches, dependency trees or generated build areas.
format: doctor
	@gofmt_bin="$$($(GO_RUN) env GOROOT)/bin/gofmt"; \
	find . -type d \( -name '.*' ! -name '.' -o -name vendor -o -name bin -o -name build -o -name dist \) -prune -o -type f -name '*.go' -exec "$$gofmt_bin" -s -w {} +

format-check: doctor
	@gofmt_bin="$$($(GO_RUN) env GOROOT)/bin/gofmt"; \
	bad="$$(find . -type d \( -name '.*' ! -name '.' -o -name vendor -o -name bin -o -name build -o -name dist \) -prune -o -type f -name '*.go' -exec "$$gofmt_bin" -s -l {} +)"; \
	if [[ -n "$$bad" ]]; then echo "The following Go files need formatting:"; echo "$$bad"; exit 1; fi

vet: doctor
	$(GO_OFFLINE) vet -mod=readonly $(PKGS)

golangci-lint-bin: doctor
	@case "$(GOLANGCI_LINT_VERSION)" in \
	  v2.*) ;; \
	  *) echo "GOLANGCI_LINT_VERSION must remain on v2.x; do not downgrade to v1." >&2; exit 1 ;; \
	esac
	@mkdir -p "$(dir $(GOLANGCI_LINT_BIN))"
	@expected="$(GOLANGCI_LINT_VERSION)"; expected="$${expected#v}"; current_go="$$($(GO_RUN) env GOVERSION)"; rebuild=0; \
	if [[ ! -x "$(GOLANGCI_LINT_BIN)" ]]; then rebuild=1; else \
	  installed="$$($(GOLANGCI_LINT_BIN) --version | awk '{for (i=1;i<=NF;i++) if ($$i=="version") {print $$(i+1); exit}}')"; \
	  built_go="$$($(GO_RUN) version -m "$(GOLANGCI_LINT_BIN)" | awk 'NR==1 {print $$2}')"; \
	  built_cgo="$$($(GO_RUN) version -m "$(GOLANGCI_LINT_BIN)" | awk '$$1 == "build" && $$2 ~ /^CGO_ENABLED=/ {sub(/^CGO_ENABLED=/, "", $$2); print $$2; exit}')"; \
	  [[ "$$installed" == "$$expected" && "$$built_go" == "$$current_go" && "$$built_cgo" == "0" ]] || rebuild=1; fi; \
	if [[ $$rebuild -eq 1 ]]; then echo "Installing golangci-lint $(GOLANGCI_LINT_VERSION) with $$current_go..."; GOBIN="$(dir $(GOLANGCI_LINT_BIN))" CGO_ENABLED=0 $(GO_RUN) install $(GOLANGCI_LINT_MODULE)@$(GOLANGCI_LINT_VERSION); fi; \
	installed="$$($(GOLANGCI_LINT_BIN) --version | awk '{for (i=1;i<=NF;i++) if ($$i=="version") {print $$(i+1); exit}}')"; \
	built_go="$$($(GO_RUN) version -m "$(GOLANGCI_LINT_BIN)" | awk 'NR==1 {print $$2}')"; \
	built_cgo="$$($(GO_RUN) version -m "$(GOLANGCI_LINT_BIN)" | awk '$$1 == "build" && $$2 ~ /^CGO_ENABLED=/ {sub(/^CGO_ENABLED=/, "", $$2); print $$2; exit}')"; \
	[[ "$$installed" == "$$expected" && "$$built_go" == "$$current_go" && "$$built_cgo" == "0" ]] || { echo "golangci-lint verification failed: expected $$expected built with $$current_go, got $$installed built with $$built_go." >&2; exit 1; }

tools: golangci-lint-bin

lint: doctor
	@test -x "$(GOLANGCI_LINT_BIN)" || { echo "Pinned linter missing; run make tools first." >&2; exit 1; }
	@expected="$(GOLANGCI_LINT_VERSION)"; expected="$${expected#v}"; current_go="$$($(GO_RUN) env GOVERSION)"; \
	installed="$$($(GOLANGCI_LINT_BIN) --version | awk '{for (i=1;i<=NF;i++) if ($$i=="version") {print $$(i+1); exit}}')"; \
	built_go="$$($(GO_RUN) version -m "$(GOLANGCI_LINT_BIN)" | awk 'NR==1 {print $$2}')"; \
	built_cgo="$$($(GO_RUN) version -m "$(GOLANGCI_LINT_BIN)" | awk '$$1 == "build" && $$2 ~ /^CGO_ENABLED=/ {sub(/^CGO_ENABLED=/, "", $$2); print $$2; exit}')"; \
	[[ "$$installed" == "$$expected" && "$$built_go" == "$$current_go" && "$$built_cgo" == "0" ]] || { echo "Pinned linter mismatch; run make tools first." >&2; exit 1; }
	GOPROXY=off $(GO_LOCAL_ENV) "$(GOLANGCI_LINT_BIN)" run --timeout="$(GOLANGCI_LINT_TIMEOUT)" $(PKGS)

test: doctor
	$(GO_OFFLINE) test -mod=readonly -count=1 $(GO_TEST_FLAGS) $(PKGS)

test-race: doctor
	$(GO_OFFLINE) test -mod=readonly -race -count=1 $(GO_TEST_FLAGS) $(PKGS)

coverage: doctor
	$(GO_OFFLINE) test -mod=readonly -count=1 -coverprofile="$(COVERAGE_FILE)" $(GO_TEST_FLAGS) $(PKGS)
	$(GO_RUN) tool cover -func="$(COVERAGE_FILE)"

build: doctor
	$(GO_OFFLINE) build -mod=readonly -trimpath ./...

modernize-check: doctor
	@out="$$($(GO_OFFLINE) fix -mod=readonly -diff $(PKGS))"; [[ -z "$$out" ]] || { printf '%s\n' "$$out"; exit 1; }

check: toolchain-test setup-toolchain-test format-check vet lint modernize-check test-race build

ci: deps tools
	$(MAKE) check

clean:
	rm -rf "$(BIN_DIR)" "$(COVERAGE_FILE)"

.PHONY: go-version-check
go-version-check:
	@bash scripts/check-go-version.sh

doctor: go-version-check
