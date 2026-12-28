# Agent Memory

A small, framework-agnostic Rust memory engine with formal verification in Lean 4 using [Aeneas](https://github.com/AeneasVerif/aeneas).

## Current implementation

The verified memory and inference operations are exposed through the native Rust API, a versioned JSON CLI, and an asynchronous Python client with optional Pydantic AI integration. The repository includes reproducible conversation replay and comparative evaluation. The native API uses an owned validated snapshot. The core has no persistence, serialization or LLM dependencies. The `crates/memory-cli` adapter owns JSON decoding, encoding and structured errors.

| Operation | Interface |
| --- | --- |
| Validate/import | `validate_snapshot(state, scope, evidence, capacity)` |
| Remember or apply a batch | `remember(state, changes, evidence)` or `apply` |
| Exact lookup | `recall(&state, key)` |
| Filtered lookup | `recall_filtered(&state, filter)` |
| Forget | `forget(state, key)` or a batch of `MemoryChange::Forget` actions |
| Profile convenience | `upsert(state, profile_key, profile, evidence)` |
| Event state | `current_observation(event)`, `current_status(event)` |
| Infer | `infer(&state, &rules, query, effort_limit)` |
| Check an external witness | `check_witness(&state, &rules, query, &witness)` |

### Identity and validation

The core uses caller-assigned `u32` symbols, scopes and globally stable source IDs, and `u64` source-order keys. The caller maintains a persistent, collision-free identifier mapping. Gists and descriptions are byte vectors, allowing an adapter to round-trip UTF-8 text, including Unicode. Profile keys contain `(subject, predicate)`, so changing a value or its evidence replaces the same slot. All predicates are single-valued in the current model. Event and record keys occupy separate kinds of identity.

`validate_snapshot` takes the raw `MemoryState`, expected scope, complete authoritative evidence catalog and capacity limit. It returns a `ValidatedState` with private fields. Checks cover:

- Scope and capacity, unique memory keys and agreement between key kind and payload kind.
- Unique source metadata IDs, including rejection of identical duplicate metadata rows.
- A nonempty source list for each profile, record and observation. Each reference resolves to eligible metadata.
- Nonempty event timelines with unique observation IDs and strict `(source_order, observation_id)` order, and nonempty record gists.

### Atomic changes

`MemoryChange` variants are `UpsertProfile`, `UpsertRecord`, `ObserveEvent` and `Forget`. Each action in a batch executes in the supplied order on a working snapshot. Successful inserts append to snapshot order, replacements retain their position, and removal preserves relative order. A batch returns its final snapshot on success. A failure returns a catalog error or the first failing zero-based action index and domain error, without exposing a partial snapshot. A full snapshot can still accept replacements and forgetting. Forgetting an absent key is a no-op.

Profile and record corrections explicitly replace the old payload and its evidence. Event updates require a stable event ID and topic. An observation with an existing ID and identical content, source order, status, description bytes and sources is a no-op. Reusing an ID with different information or changing an event's topic is an error. New observations are inserted in lexicographic `(source_order, observation_id)` order, retaining every prior observation and its sources. The latest observation is current; the latest explicit `Open` or `Resolved` status determines whether a typed event is open or resolved. `Unspecified` describes the event without changing its typed status. A later explicit `Open` observation reopens a resolved event. A late older observation cannot override a newer explicit status.

### Provenance and persistence

A source is eligible if its own scope matches the memory scope or the trusted caller supplies an explicit `SourceGrant::AdditionalScope` for it. This allows a client's memory to refer to authorized child chats. Metadata grants and comparable source-order keys are authoritative application inputs.

Writes check every proposed profile/record/observation reference against the supplied catalog. Unrelated entries and previously retained event observations may rely on their earlier validated metadata. Replaying a previously accepted observation uses the same evidence catalog or equivalent eligible rows. The caller maintains consistent authoritative IDs and grants across requests and revalidates on import, source purge or authorization change. `snapshot()` returns an immutable view and `into_snapshot()` exports the owned raw state for persistence. Restore it through `validate_snapshot` with complete metadata. The caller commits a successful batch using a stored revision or equivalent compare-and-swap and retains the previous snapshot on failure.

### Recall

`RecallFilter` combines kind, subject, predicate, topic, keyword and time constraints with a result limit. `RecallFilter::all(limit)` starts with no constraints. Subject/predicate apply to profiles, topic to events, keyword to record keywords, and time to any observation in an event. Fields unavailable for a memory kind exclude that kind when constrained. Time bounds are inclusive. A reversed range or zero results limit returns no matching entries. Filtered results borrow a single validated snapshot and appear in its stable entry order, before applying the limit.

### Ground inference

A `Fact` contains the canonical subject/predicate `ProfileKey` and a ground value. `GroundRule` contains a unique rule ID, an ordered vector of premise facts, and a conclusion fact. The application supplies the trusted immutable rule catalog for each request. Empty premise lists are allowed. Duplicate rule IDs are rejected even if the query is already a base fact.

The checker accepts a `ProofWitness` only if its conclusion matches the query, its final step establishes that exact fact, and all steps are valid. A base step identifies a current profile key and checks the exact value. A rule step identifies a declared rule and supplies one earlier zero-based step index for each premise in declaration order. A forward reference, self-reference, incorrect premise, unknown rule, missing or changed profile, or malformed final conclusion rejects the witness. Rules and derivations are recomputed on demand, so forgetting or correcting a premise invalidates its unsupported proofs. Derived facts are never added to stored profiles by inference.

The search seeds all current profile facts, then finds the first enabled ground rule with a novel conclusion in rule order. One effort unit permits one scan for a novel step or a final scan certifying closure. Base lookup, seed construction, individual premise comparisons and independent witness checking are outside the round count. An existing base fact can be proved at effort zero. Each successful nonterminal round adds one distinct fact. The witness contains the deterministic checked prefix of earlier base and rule steps, with explicit base keys and premise references.

| Outcome | Contract |
| --- | --- |
| `Proven(witness)` | The checker accepts the witness and Lean establishes that its conclusion is derivable. |
| `Unknown` | Search reached a fixed point within the budget, and the query is provably non-derivable from the current facts and declared rules. |
| `LimitExceeded` | Every permitted search round was consumed without proving the query or certifying closure. A larger budget may give a proof or a closure result. |

## Portable JSON interface

Build the separate adapter crate and send a JSON request containing the version, expected scope, capacity, raw snapshot, complete evidence catalog and operation.

```sh
cargo build -p memory-cli --locked
```

The response is either a tagged result or a structured error. The CLI supports remembering batches, exact and filtered recall, forgetting sets of keys, inference, independent witness checking, and snapshot validation. The caller persists returned snapshots and applies revision checks. Every CLI invocation validates its complete imported snapshot. Authoritative evidence for existing and newly proposed references must be supplied in each request.

All IDs are `u32` JSON integers. Source orders and proof indices use canonical decimal strings to preserve integer precision across languages. Gists and descriptions use byte arrays for lossless native parity, including arbitrary bytes and Unicode when encoded as UTF-8.

See the [protocol v1 specification](protocol/v1/README.md) and [JSON Schema](protocol/v1/schema.json) for exact request and response types, numeric bounds, error codes and process exit behavior. Schema and native/CLI parity are checked in the contract tests. The CLI is intentionally a single invocation per request.

Run the native example, workspace tests and cross-process snapshot restart demonstration:

```sh
cargo run
cargo test --workspace --locked
python3 examples/snapshot_restart.py target/debug/memory-cli
```

The [restart demonstration](examples/snapshot_restart.py) persists a snapshot, authoritative evidence, source history and an exact Unicode-safe identifier mapping in a temporary JSON file. Fresh CLI processes restore the three memory kinds, correct a preference, update an event and check a derivation before and after a premise is forgotten. The demo uses Python's standard library.

The example remembers all three kinds in one batch, recalls a profile and event, retrieves three entries and derives a checked ground consequence. The tests also cover cyclic rules, duplicate conclusions, malformed witnesses, round limits, zero-premise rules, premise retraction and alternative derivations.

## Python client and Pydantic AI

The Python package uses Pydantic v2 for the protocol models and invokes the Rust executable asynchronously. It can be used with Python 3.11 or newer, independently of an agent framework. Install the optional `ai` extra for Pydantic AI.

```sh
cargo build -p memory-cli --locked
python -m venv .venv
source .venv/bin/activate
python -m pip install -e '.[ai,eval]'
python -m unittest discover -s python/tests -v
python examples/pydantic_agent/demo.py target/debug/memory-cli
```

Use an authorized scope and a source-history adapter to create a client. The application assigns stable numeric IDs for subjects, predicates, values, sources, events and records. The example uses a small fixed catalog.

```python
from agent_memory import (
    AsyncCliTransport, InMemorySourceHistory, JsonFileSnapshotStorage,
    MemoryClient, SourceMessage,
)
from agent_memory.models import (
    FilterQuery, Profile, ProfileKey, RecallFilter, SourceMetadata, UpsertProfile,
)

history = InMemorySourceHistory([
    SourceMessage(
        metadata=SourceMetadata(id=42, scope=10),
        role="user",
        content="I prefer concise answers.",
    )
])

memory = MemoryClient(
    scope=10,
    capacity=100,
    storage=JsonFileSnapshotStorage("./snapshots"),
    history=history,
    transport=AsyncCliTransport("target/debug/memory-cli"),
)

# Inside an async function. IDs 1, 2 and 3 represent user, answer format and concise.
await memory.remember([
    UpsertProfile(
        key=ProfileKey(subject=1, predicate=2),
        profile=Profile(value=3, sources=[42]),
    )
])
entries = await memory.recall(FilterQuery(
    filter=RecallFilter(kind="profile", subject=1, limit=5)
))
```

`MemoryClient` also provides `validate`, `forget`, `infer`, `check_witness`, `recall_plan` (multiple retrieval budgets over one loaded snapshot) and `record_evidence` (exact original messages in source-reference order). Use `encode_text` and `decode_text` from `agent_memory.models` for lossless UTF-8 encoding of record gists and event descriptions. Each operation gathers metadata for all relevant existing and proposed references from the trusted history adapter. The engine performs snapshot validation, provenance checks and transitions.

The `SnapshotStorage` interface supplies asynchronous `load(scope)` and `commit(scope, expected_revision, state)` methods. `JsonFileSnapshotStorage` uses one atomically replaced JSON file per scope and process-wide revision checks. Every successful write, including an idempotent retry, advances the revision; the underlying snapshot is unchanged for an identical retry. An ignored proposal performs no write. A stale commit raises `StaleSnapshotError`, allowing the caller to reload and decide whether to retry. The file backend is for a single-process application. Multiple processes need a storage implementation with transactional compare-and-swap. If cancellation occurs during the final commit, reload the revision to determine its outcome.

An `EngineError` exposes the typed protocol error via `error`. Transport-level failures raise `TransportError`; invalid application storage or unavailable record evidence raise storage/history errors. A failed engine operation leaves the prior stored snapshot intact.

### Agent tools and extraction

`agent_memory.pydantic_ai.create_memory_toolset()` exposes recall, remember, forget, inference and original-record retrieval. Supply a `MemoryDependencies` instance with the client. Remember and forget are disabled by default. The caller can enable either, and supplies the set of source IDs available to memory proposals for that run. Inference uses the client's trusted rules.

```python
from pydantic_ai import Agent
from agent_memory.pydantic_ai import MemoryDependencies, create_memory_toolset

agent = Agent(
    model,
    deps_type=MemoryDependencies,
    toolsets=[create_memory_toolset()],
)
result = await agent.run(
    "Recall my answer format preference.",
    deps=MemoryDependencies(client=memory),
)
```

For background extraction, implement the `Extractor` protocol or use `PydanticAIExtractor(model, instructions=...)`. Pass caller-authorized messages to `retain(memory, extractor, messages)`. It filters blank messages, bounds the recent input window by message count and characters, and validates a typed `RememberProposal` or `IgnoreProposal`. Customize extraction instructions with the application's stable symbol and event identifiers. References outside that window are rejected, and the client resolves source metadata through its trusted adapter. Manual proposals can use `apply_proposal` directly. The application remains responsible for semantic correctness, source-order assignment, permissions, history retention and database persistence.

The [end-to-end Pydantic AI example](examples/pydantic_agent/demo.py) runs a deterministic local function model through the actual agent tools and Rust CLI. It demonstrates writes, ignored interactions, restored snapshots, corrections, chronological event updates, exact record evidence, invalid proposal rejection, and a checked inference that becomes invalid after deleting a supporting premise. It requires no model API credentials.

## Conversation replay and benchmarks

Run the benchmark from the repository root with one command.

```sh
make benchmark
```

The [evaluation harness](benchmarks/README.md) compares persistent verified memory with a stateless baseline on two realistic conversations, 40 original messages and 31 questions. Both arms receive the same current interaction. The engine also retrieves relevant past preferences, tasks, decisions and detailed records through the actual Rust CLI.

The [reference report](benchmarks/reference-report.md) shows full answer support on 31/31 questions with verified memory and 11/31 without memory. The repository includes the complete [JSON results](benchmarks/reference-results.json). Each run writes its own readable and JSON reports under `target/benchmark/`. The optional uniform-summary comparison remains available using `make benchmark BENCHMARK_ARGS='--include-summary'`.

The default mode is offline with scripted extraction and query planning. The [live gpt-4o-mini benchmark](benchmarks/live-reference-report.md) scored 19/31 answers with verified memory and 8/31 without memory under the predefined factual rubrics, with 32.1% more model tokens and comparable cumulative model-request latency. Run a shared live-model answer benchmark with `BENCHMARK_MODEL` and configured provider dependencies and credentials. See the benchmark documentation for methodology and detailed measurements.

## Verification

Install Rust via rustup and Lean via [elan](https://github.com/leanprover/elan). Then run:

```sh
make setup
make verify
```

`make setup` downloads the pinned Aeneas and matching Charon release into `.tools/` for Apple Silicon macOS and fetches Lean dependencies. On Linux, use `make setup AENEAS_PLATFORM=linux-x86_64` or `make setup AENEAS_PLATFORM=linux-aarch64`. Charon uses its matching nightly Rust toolchain.

`make verify` runs Charon on the `agent-memory` core package, translates `agent_memory.llbc` into `Proofs/Generated/AgentMemory.lean` with Aeneas, and runs `lake build` to check the handwritten specifications and proofs. Generated code is tracked. Run `make translate` after editing the Rust library, or `make verify` to regenerate and check the proofs together.

### Verified properties

| Claim | Principal Lean theorem |
| --- | --- |
| Canonical, kind-sensitive key equality and exact lookup | `memory_key_eq_spec`, `recall_spec` |
| Replacement and append, capacity errors, scope and uniqueness preservation | `upsert_entry_spec`, `upsert_preserves_unique_keys` |
| Source catalog uniqueness, source eligibility and validation | `validate_evidence_spec`, `source_eligible_spec`, `validate_sources_spec` |
| Complete imported snapshot validation, including acceptance and rejection | `validate_snapshot_spec` |
| Observation insertion, collision handling and chronological validity | `insert_observation_spec`, `insert_observation_preserves_validity` |
| Preservation of observation history | `inserted_observations_retained` |
| Exact latest observation and latest explicit typed status | `current_observation_spec`, `current_status_spec` |
| Explicit record and event updates | `upsert_record_spec`, `observe_event_spec` |
| Exact forgetting, deletion, isolation and idempotency | `forget_spec`, `forget_deletion`, `forget_isolation`, `forget_idempotent` |
| Sequential batch execution and error location | `apply_spec` |
| State and provenance preservation for all accepted actions and batches | `action_preserves_validity`, `apply_preserves_validity` |
| Exact bounded filtered retrieval | `entry_matches_spec`, `recall_filtered_spec` |
| Read-after-write | `profile_read_after_write`, `record_read_after_write`, `event_read_after_write` |
| Idempotent replay | `profile_upsert_idempotent`, `record_upsert_idempotent`, `observe_event_idempotent` |
| Preservation of unrelated entry content | `replace_or_append_isolation` |
| Exact base facts, unique rule IDs and earlier ordered premise references | `current_base_spec`, `rule_ids_unique_spec`, `premises_match_spec` |
| Witness acceptance and logical soundness | `check_witness_spec`, `check_witness_sound` |
| Complete base seeding and novel enabled steps or a closed fact set | `seed_steps_spec`, `next_rule_step_spec` |
| Search budget, duplicate suppression and non-derivability at a fixed point | `search_spec`, `infer_spec`, `infer_sound` |

The abstract predicates are in `Proofs/Spec/`; correspondence and invariant preservation proofs are in `Proofs/Properties/`. The snapshot validator establishes both that acceptance implies the independent predicate and that rejection implies its negation. The batch theorem relates successful execution to a sequence of accepted abstract changes and rejection to the exact failed action following a successful prefix. The preservation theorem assumes every supplied source row belongs to a consistent authoritative catalog against which the initial snapshot is valid. The batch result contains an updated state only on success. Inference specifications use an independent inductive `Derivable` relation with base facts and declared rule applications. The checker theorem proves soundness for validated snapshots with unique canonical keys. The search theorem proves duplicate suppression, exact round-budget exhaustion, and non-derivability upon obtaining a closed set containing all base facts.

`Proofs.lean` reports principal theorem dependencies on every build. The verification relies on the Aeneas translation and backend vector/integer models, normal allocation behavior, and Lean's standard `propext`, `Classical.choice` and `Quot.sound` axioms. Source availability, authorization, natural-language truth, and database transactions remain application responsibilities.
