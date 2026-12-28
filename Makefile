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

PYTHON ?= python3
BENCHMARK_ENV ?= .venv
BENCHMARK_PYTHON ?= $(BENCHMARK_ENV)/bin/python
BENCHMARK_ARGS ?=
BENCHMARK_MODEL ?=

.PHONY: benchmark
benchmark:
	cargo build -p memory-cli --release --locked
	@if [ ! -x "$(BENCHMARK_PYTHON)" ]; then $(PYTHON) -m venv "$(BENCHMARK_ENV)"; fi
	@$(BENCHMARK_PYTHON) -c 'import agent_memory, tiktoken, pydantic_ai; from importlib.metadata import version; assert version("tiktoken") == "0.14.0"' >/dev/null 2>&1 || $(BENCHMARK_PYTHON) -m pip install -e '.[ai,eval]'
	$(BENCHMARK_PYTHON) -m benchmarks.replay --output target/benchmark/report.json --markdown target/benchmark/report.md $(if $(BENCHMARK_MODEL),--model "$(BENCHMARK_MODEL)") $(BENCHMARK_ARGS)
