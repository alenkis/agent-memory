# Conversation replay benchmark

The replay evaluates memory maintenance, deterministic retrieval, provenance and local overhead on two synthetic, annotated conversations. Each conversation spans interleaved topics over multiple sessions, with changing task states, later-arriving older observations, corrections to stable preferences, low-value interactions and detailed records. One source has an explicit grant from another conversation scope.

## Run locally

From the repository root, using Python 3.11 or newer:

```sh
cargo build -p memory-cli --release --locked
python -m pip install -e '.[eval]'
python -m benchmarks.replay --repeats 5 --output /tmp/agent-memory-report.json
```

The evaluation extra pins the tokenizer version. The first use of the `o200k_base` encoding downloads its vocabulary into the tokenizer's cache. Subsequent evaluation runs can use the cached encoding offline. The replay uses scripted proposals and summary edits and does not need model API credentials.

Change the summary or retrieval budget with `--summary-tokens` and `--context-tokens`. Pass `--cli` to choose a different executable and `--fixtures` to select a set of fixture files. `--repeats` samples latency from fresh snapshots and checks that quality and token counts remain identical on each repetition.

```sh
python -m benchmarks.replay --summary-tokens 128 --context-tokens 256 --repeats 5
python -m benchmarks.replay --summary-tokens 512 --context-tokens 256 --repeats 5
```

The [reference JSON report](reference-results.json) includes the fixture and executable hashes, tokenizer version, budgets, per-conversation results, per-question and checkpoint outcomes, and aggregate measurements. The runner fails if the structured engine misses a retention checkpoint. The Python regression suite also checks all retrieval questions at the reference budgets.

## Fixtures

| Conversation | Turns | Messages | Checkpoints | Questions |
| --- | ---: | ---: | ---: | ---: |
| [Project rollout](fixtures/project-rollout.json) | 16 | 20 | 3 | 14 |
| [Travel coordination](fixtures/travel-coordination.json) | 17 | 20 | 3 | 13 |
| Total | 33 | 40 | 6 | 27 |

Each turn contains original messages, a pre-annotated structured proposal, and independently written sentence edits for the uniform summary. The optional checkpoint and questions declare gold claims with original source IDs, superseded claims that must be absent, ordered observations where chronology matters, and exact message IDs for evidence expansion. They also test queries with no matching memory. The fixture validator rejects references that look ahead to messages in later turns.

The [fixture compiler](fixture.py) converts human-readable symbols and text into protocol v1 identifiers and UTF-8 bytes. Only the messages seen so far are exposed to the source-history adapter. The structured arm creates a fresh client for each turn, passes a scripted Pydantic proposal to the production retention pipeline, and uses the actual Rust executable and JSON snapshot storage. The declared query selector stands in for a query planner. Record questions expand the original source messages through the same application history.

The [uniform summary](summary.py) maintains a single citation-bearing text document with a configurable token cap. Scripted edits can revise or remove a previous sentence when a correction or explicit state change arrives. The summary can retain event history and detailed-record citations. Eviction drops the oldest complete sentences when the document exceeds its budget. Each question receives as much of the summary as fits, prioritizing recent sentences while preserving the retained order. For exact evidence retrieval, a question supplies an explicit citation-search phrase to match summary sentences. Both arms can access authorized original messages, prioritize requested evidence, and obey the same retrieval-context token cap.

Both arms have intentionally favorable, human-authored extraction and retrieval planning inputs. This isolates the behavior of the memory representation and retrieval workflow. The structured store has a capacity of 128 entries per conversation and preserves its full accepted state. The baseline has a separate configurable summary storage quota. The shared retrieval budget applies to the memory context returned to the answering agent. Storage footprint is reported alongside context size.

## Metrics

- **Retention.** At each checkpoint, a required claim is correct if its text and source set match the gold entry. A checkpoint passes when every required claim is present, stale claims are absent, any specified order holds, and the structured snapshot has the expected entry count.
- **Retrieval.** The same exact claim criteria apply to the budgeted context. A question with an empty expected result requires empty returned context. Claim and relevant-source precision, recall and F1 are micro-averaged over questions, with sources deduplicated within each question. For evidence requests, exact evidence requires the original authorized message records, content and ordering to match.
- **Tokens.** `o200k_base` counts the text payloads. Write input includes the new messages for both arms and the previous summary for the baseline. Write output is the serialized Pydantic proposal (including wire byte arrays) or the revised uniform summary. Query input contains the question and returned memory context, including expanded evidence. The context budget excludes the question. Static model instructions, tool schemas, generated answers and billed model tokens are outside these measurements.
- **Latency.** Wall-clock timings cover the local write pipeline and query pipeline, including file I/O, validation, CLI calls as applicable, and context construction. The CLI round-trip breakdown includes subprocess startup, serialization, Rust processing and response decoding. It is a component of the structured pipeline time. Each latency distribution reports the median and nearest-rank 95th percentile over repeated operations. Recorded timings include the first invocation. Token accounting, gold scoring and fixture preparation run outside the timed operations; the token budget check is part of context construction and uniform-summary maintenance.
- **Storage.** The report includes actual persisted bytes and rendered memory tokens for each conversation. Aggregate final sizes are summed across conversations and peak sizes are maxima. Token and quality totals represent one complete replay; latency samples span all repetitions.

The exact-match scoring is tailored to the controlled fixtures. It measures context retrieval and retention independently of language-model extraction, interpretation and answer generation. The results are empirical and hardware-specific. Claims about core correctness are established by the Lean theorems.

## Reference results

Five repetitions on macOS arm64 with the release build, Python 3.11.14 and 256-token summary and retrieval-context budgets.

| Metric | Structured memory | Uniform summary |
| --- | ---: | ---: |
| Retention checkpoints passed | 6/6 | 5/6 |
| Retained gold claims | 73/73 | 72/73 |
| Retrieval questions passed | 27/27 | 17/27 |
| Retrieved gold claims | 59/59 | 55/59 |
| Source precision / recall | 100% / 100% | 17.7% / 98.2% |
| Exact original evidence recovered | 7/7 | 7/7 |
| Write input tokens | 1,645 | 6,353 |
| Write output tokens | 3,219 | 5,198 |
| Memory context tokens across queries | 1,546 | 5,518 |
| Total query input tokens | 1,778 | 5,750 |
| Final persisted bytes | 6,520 | 2,072 |
| Write latency p50 / p95 | 5.09 / 6.64 ms | 0.48 / 0.62 ms |
| Query latency p50 / p95 | 4.43 / 9.99 ms | 0.49 / 0.74 ms |

Structured retrieval returned 72.0% fewer memory-context tokens on these annotated questions. The uniform summary recovered all seven detailed records with its explicit citation search and had substantially lower local latency. The structured CLI accounted for a median 4.04 ms per write round trip and 3.98 ms per query round trip. The larger structured snapshot includes the full numeric keys, provenance, and chronological observations.

### Summary budget sensitivity

The following measurements hold the returned memory-context budget at 256 tokens and vary the uniform summary's storage quota. The structured arm retains 73/73 claims, passes 27/27 queries, and recovers 7/7 original records under each configuration.

| Uniform summary quota | Retention claims | Retrieval claims | Retrieval questions passed | Exact evidence cases | Context tokens |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 128 tokens | 44/73 | 39/59 | 12/27 | 3/7 | 3,320 |
| 256 tokens | 72/73 | 55/59 | 17/27 | 7/7 | 5,518 |
| 512 tokens | 73/73 | 55/59 | 17/27 | 7/7 | 5,518 |

The larger summary reaches perfect retention on these fixtures. The shared context budget and the uniform presentation of unrelated sentences still affect retrieval. The sweep uses the same fixtures and scoring rules throughout.
