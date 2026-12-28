# Memory benchmark

Compare the same agent questions with and without persistent memory. The suite covers project coordination and personal travel planning across a sequence of separate interactions. It measures whether the information needed to answer each question is available, including durable preferences, changed decisions, chronological task history and exact original records.

## Run

From the repository root:

```sh
make benchmark
```

This builds the release Rust CLI, creates or reuses the repository's `.venv`, installs the evaluation dependencies if needed, and runs five replays. It prints a comparison table and saves:

- `target/benchmark/report.md` — readable per-question results, expected answers, and examples of the original context and memory actually retrieved.
- `target/benchmark/report.json` — complete results, source IDs, exact retrieval scores, context strings, token counts, latency distributions and fixture hashes.

The first run requires Python 3.11+, Rust/Cargo and network access to install packages and cache the pinned `o200k_base` tokenizer. Subsequent offline runs use the installed packages and cached vocabulary. There are no model API calls by default.

Use `BENCHMARK_ARGS` to change the configuration.

```sh
make benchmark BENCHMARK_ARGS='--repeats 1'
make benchmark BENCHMARK_ARGS='--include-summary --summary-tokens 128'
make benchmark BENCHMARK_ARGS='--context-tokens 512 --repeats 5'
```

The equivalent manual command for an existing Python environment is:

```sh
cargo build -p memory-cli --release --locked
python -m pip install -e '.[eval]'
python -m benchmarks.replay --repeats 5 --output /tmp/memory-report.json --markdown /tmp/memory-report.md
```

## Reference results

Five repetitions on macOS arm64 using the release build. The same current interaction and question are provided to both arms; the memory arm can additionally retrieve up to 256 tokens of memory and original evidence.

| Metric | No memory | Verified memory |
| --- | ---: | ---: |
| Questions with full evidential support | 11/31 | 31/31 |
| History-dependent questions with full support | 0/20 | 20/20 |
| Current-interaction controls | 9/9 | 9/9 |
| Absence controls | 2/2 | 2/2 |
| Gold answer claims supported | 13/55 | 55/55 |
| Exact original evidence available | 2/8 | 8/8 |
| Retention checkpoints passed | 0/6 | 6/6 |
| Additional memory-context tokens | 0 | 2,014 |
| Total question input tokens | 1,371 | 3,385 |
| Median local query preparation | 0.01 ms | 4.17 ms |
| Persisted memory bytes | 0 | 6,520 |

The stateless baseline can handle the nine immediate questions and two deliberately absent-information controls. The engine supplies the information required for the twenty questions whose supporting facts span earlier interactions. The additional context and local processing are the measured costs of persistent memory.

Inspect the [readable reference report](reference-report.md) or [full JSON reference](reference-results.json) for the individual cases. These are results of controlled replay with scripted extraction and query planning. The scores measure evidential support for an answer. Actual answer accuracy can be measured in the live model mode below.

## Realistic scenarios

| Conversation | Turns | Messages | Questions | Examples |
| --- | ---: | ---: | ---: | --- |
| [Project rollout](fixtures/project-rollout.json) | 16 | 20 | 16 | Correct answer style and time zone, reopening a shipped release, separating billing and engineering, recovering exact rollout instructions |
| [Travel coordination](fixtures/travel-coordination.json) | 17 | 20 | 15 | Changing diet and receipt currency, hotel cancellation and rebooking, distinct Lisbon and Berlin records, retrieving workshop details |
| Total | 33 | 40 | 31 | 6 retention checkpoints and 8 exact-evidence questions |

The practical handoff question asks the agent to combine the user's latest reply preference, release task state, billing audit state and precise rollback threshold. The trip-preparation question combines the latest diet, receipt currency and two evolving travel tasks. These questions require multiple memory kinds or topics within one bounded context.

Each fixture contains the original messages, annotated memory proposals, expected state checkpoints, question selectors and a short answer rubric. An optional restricted set of answer-support claims describes what the question actually requires; alternate source sets acknowledge cases where the current interaction independently provides sufficient information. Timeline questions retain the full chronological requirements. The fixture validation rules reject future-source references and inconsistent annotations.

## Live model answer benchmark

Use an explicitly selected Pydantic AI model to measure actual answer quality, model input/output tokens, request counts and model latency. Both arms use the same model and instructions. Each answer is a fresh agent run with only the current interaction and that arm's retrieved context. Model-written answers are scored against independent required factual terms (with listed alternatives), prohibited stale facts, expected unknown status, chronological terms where applicable, and citations to visible, relevant sources.

After the initial `make benchmark`, install the provider dependencies for your chosen model (for example, OpenAI's optional provider):

```sh
.venv/bin/python -m pip install 'pydantic-ai-slim[openai]>=2.84,<3'
make benchmark BENCHMARK_MODEL=openai:gpt-4o-mini BENCHMARK_ARGS='--repeats 1'
```

Use your configured provider credentials and select a model available to your account. Selecting a model enables external requests for the synthetic fixture contents, with 62 agent runs for the two-arm suite (one per question per arm, even when local replays are repeated). Replace the model identifier and provider extra as appropriate. The output includes the actual answer, cited sources, scoring diagnostics and provider-reported usage. The offline reference report has no model-generated answers. See the separate live reference below for measured answer quality.

The live mode keeps extraction and query planning scripted in both the offline and model-backed experiments. This isolates the effect of supplying the engine's context to the answering model. The lexical rubrics are designed for these constrained factual questions; open-ended semantic answer assessment and model extraction quality need separate evaluations.

## Live reference results

A live run on December 28, 2026 (UTC) used the same `openai:gpt-4o-mini` model and answer instructions for both arms. Each of the 31 questions was evaluated independently for each arm, producing 62 actual model requests. The two absence controls with identical inputs were separately submitted to each arm. The memory extraction and query selectors remained scripted.

| Metric | No memory | Verified memory |
| --- | ---: | ---: |
| Strict rubric accuracy | 8/31 (25.8%) | 19/31 (61.3%) |
| Correct history-dependent answers | 0/20 | 12/20 |
| Correct current-turn answers | 6/9 | 5/9 |
| Correct absence answers | 2/2 | 2/2 |
| Model input tokens | 6,672 | 8,686 |
| Model output tokens | 1,161 | 1,659 |
| Total model tokens | 7,833 | 10,345 |
| Median model latency | 1.54 s | 1.79 s |
| Model latency p95 | 4.27 s | 3.52 s |
| Total model request latency, 31 requests | 63.86 s | 64.04 s |

The verified-memory arm improved strict answer accuracy by 35.5 percentage points and answered 12 historical questions correctly. It used 32.1% more total model tokens, with closely comparable cumulative model-request time in this run. On the practical handoff question, the stateless model invented a 15% rollback threshold. Memory recovered the original 0.8% threshold, corrected the reply-format preference and supplied the resolved billing state. The memory answer still mixed an older rehearsal state into the current task.

The lexical grading rubric is intentionally fixed before the run. It penalized some correct paraphrases, such as “Breakfast: Not included,” “EUR instead of USD,” and “no further action is needed.” The retrieved context also supported several questions that the model answered incompletely or incorrectly, including an open transport task. These outcomes show the distinction between availability of verified memory and the answering model's reasoning. The table uses the original automated score for every response.

See the [live readable report](live-reference-report.md) for the actual answers and [full live JSON data](live-reference-results.json) for the rubric diagnostics, cited sources, actual provider token usage and per-answer latency.

## Methodology

- **No-memory baseline** receives the bounded original messages from the current interaction and the same natural-language question. It has no memory store or access to sources from earlier interactions.
- **Verified memory** uses the real retention pipeline, Rust CLI, JSON snapshot storage and authorized history adapter. It receives the same current input and supplements it with recalled profiles, event state and chronological observations, and original records. Composite queries prioritize current state and record gists before fitting older timeline observations.
- **Optional uniform summary** updates a citation-bearing rolling text document with scripted sentence revisions and complete-sentence eviction under a storage quota. It assembles a bounded context from that summary and expands citations using an annotated search term. Enable it with `--include-summary`.
- **Shared context budget** limits the current-turn messages for all arms and separately limits additional memory context. The additional context is part of the cost of the memory approach. In the reference run, both arms see 256 tokens or fewer of current messages per question; the memory arm can retrieve another 256.
- **Evidential support** means every answer claim is present as an exact cited memory entry or is supported by its annotated original source messages available in the actual context. Requested original evidence must match the full source records. Questions are categorized independently using whether their gold source requirements can be met from the bounded current turn. Absence controls require an empty recalled context. Existing strict retrieval scores separately measure exact claims, source precision/recall, stale claims, chronological order, and original evidence ordering.
- **Latency and token counts** use local pipeline timings and an actual pinned BPE tokenizer. Local model-free payload tokens exclude static model instructions, tool schemas and generated answers; provider usage is additionally measured in live mode. Query preparation includes current context construction. CLI round trips and memory writes are measured separately. Persisted storage is measured from the files; token totals are for one replay and latency samples span all repetitions.

The benchmark is empirical. Formal correctness of the core comes from the checked Lean proofs. The regression suite verifies retrieval, retention, evidence expansion, the no-memory isolation boundary, current-turn controls, and the shared-model scoring mechanism.
