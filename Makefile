# raymodelgate — common tasks. `make` (or `make help`) lists them.

.DEFAULT_GOAL := help
.PHONY: help build test test-native check fmt clean

help: ## List the targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "} {printf "  %-12s %s\n", $$1, $$2}'

build: ## The native binary, ./raymodelgate
	rm -f raymodelgate
	ray build --native --release -o raymodelgate src/main.ray

test: ## Tests on the VM (the llm client → the gateway → a fake provider)
	ray test

test-native: ## The same tests as native binaries
	ray test --native

check: ## Type-check, also for the native backend
	ray check --native src/main.ray

fmt: ## Format the sources
	ray fmt -w src tests

clean: ## Remove the binary
	rm -f raymodelgate
