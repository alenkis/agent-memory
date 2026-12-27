# Agent Memory

A minimal Rust project with formal verification in Lean 4 using [Aeneas](https://github.com/AeneasVerif/aeneas).

## Run

With Rust installed via rustup:

```sh
cargo run
```

```text
Hello, world! The answer is 42.
```

## Verify

Install Rust via rustup and Lean via [elan](https://github.com/leanprover/elan). Then run:

```sh
make setup
make verify
```

`make setup` downloads the pinned Aeneas and Charon release into `.tools/` for Apple Silicon macOS and fetches the Lean dependencies. On Linux, use `make setup AENEAS_PLATFORM=linux-x86_64` or `make setup AENEAS_PLATFORM=linux-aarch64`. Charon installs its matching nightly Rust toolchain on its first run.

`make verify` runs Charon on `src/lib.rs`, translates the resulting `agent_memory.llbc` to `Proofs/Generated/AgentMemory.lean` with Aeneas, and runs `lake build` to check the theorem in `Proofs.lean`.

The Rust binary (`src/main.rs`) handles terminal output. The library exposes a pure Rust function, `answer`, and Lean proves that its translated result is `ok 42`.

The generated Lean code is checked in. Run `make translate` after editing the Rust library, or run `make verify` to regenerate and check the proof in one step.
