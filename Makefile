AENEAS_RELEASE := nightly-2026.12.27-fc4a884
AENEAS_PLATFORM ?= macos-aarch64
CHARON ?= .tools/charon
AENEAS ?= .tools/aeneas

.PHONY: verify setup translate

verify: translate
	lake build

setup:
	mkdir -p .tools
	if [ ! -x .tools/charon ] || [ ! -x .tools/aeneas ]; then \
		curl -fsSL https://github.com/AeneasVerif/aeneas/releases/download/$(AENEAS_RELEASE)/aeneas-$(AENEAS_PLATFORM).tar.gz -o .tools/aeneas.tar.gz && \
		tar -xzf .tools/aeneas.tar.gz -C .tools; \
	fi
	lake update

translate:
	$(CHARON) cargo --preset=aeneas -- --package agent-memory --lib
	$(AENEAS) -backend lean -warnings-as-errors -no-progress-bar -dest . -subdir Proofs/Generated agent_memory.llbc
