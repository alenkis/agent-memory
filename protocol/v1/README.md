# Agent Memory JSON protocol v1

The `memory-cli` executable accepts one UTF-8 JSON request on standard input until EOF and returns one newline-terminated JSON response on standard output. Each invocation is stateless. The application stores the returned snapshot, authoritative history and evidence metadata, and supplies them again on the next invocation.

The machine-readable [JSON Schema](schema.json) describes both request and response structures using the `Request` and `Response` definitions. The schema covers wire shape and primitive bounds. The verified Rust core enforces snapshot, provenance, transition, rule and witness semantics.

## Encoding

| Field | Representation |
| --- | --- |
| `protocol_version` | JSON integer `1` |
| Scope, symbol, source, event, record, observation and rule IDs | JSON integers, `0` through `4294967295` |
| Capacity, result limit and effort limit | JSON integers, `0` through `4294967295` |
| Source order and time bounds | Canonical decimal strings, `"0"` through `"18446744073709551615"` (unsigned 64-bit) |
| Zero-based witness premise references and reported batch action indices | Canonical decimal strings in the unsigned 64-bit range, also constrained by the target's native `usize` on import |
| Gists and descriptions | Arrays of bytes, each a JSON integer `0` through `255` |

Numeric fields use JSON integer literals. Decimal strings preserve values beyond the exact IEEE-754 integer range and allow only ASCII digits, with no leading zeros except `"0"` itself. The CLI runs on supported 32- and 64-bit Rust hosts. Byte arrays preserve every native byte. To encode human-readable text, use its UTF-8 bytes exactly, so Unicode and empty strings round-trip without normalization. Empty record gists remain invalid according to core policy.

Identifiers are assigned by the trusted application. Applications with string identifiers can persist a collision-free string-to-`u32` mapping with the snapshot. Reuse the same IDs across requests, scopes and catalogs where identity is shared. The included [restart demonstration](../../examples/snapshot_restart.py) persists and restores an exact mapping that also supports empty and non-ASCII labels. The core and protocol do not assign IDs based on hashes.

The version is checked before applying the v1 schema. Missing fields, unknown fields, duplicate fields and wrong primitive types produce `invalid_request` errors. Optional filter fields and `eligible_scope` may be absent or JSON `null`. Encoding and source semantics are checked by the adapter and core, respectively.

## Request envelope

All requests use this shape:

```json
{
  "protocol_version": 1,
  "expected_scope": 10,
  "capacity": 32,
  "state": {"scope": 10, "entries": []},
  "evidence": [{"id": 42, "scope": 20, "eligible_scope": 10}],
  "operation": {
    "type": "remember",
    "changes": [{
      "type": "upsert_profile",
      "key": {"subject": 1, "predicate": 2},
      "profile": {"value": 3, "sources": [42]}
    }]
  }
}
```

- `expected_scope` is the authorization scope supplied by the trusted caller. It must match the snapshot scope.
- `capacity` limits the count of memory entries and is supplied on every request.
- `state` is the raw snapshot. Start with an empty `entries` array and restore previous accepted snapshots verbatim. The executable validates the full state before the requested operation.
- `evidence` is the complete authoritative metadata catalog for existing references and proposed references in the operation. Each source ID appears once. A source may belong to the expected scope directly or have an explicitly granted `eligible_scope`. The original message contents remain with the application.
- `operation` specifies one action or a typed batch. Rules are supplied only for inference and witness checking.

### Snapshot entries

A snapshot has a scope and ordered array of entries. Each entry carries a tagged key and a tagged payload, which must have matching kinds.

```json
{
  "scope": 10,
  "entries": [
    {"key":{"type":"profile","subject":1,"predicate":2},"payload":{"type":"profile","value":3,"sources":[42]}},
    {"key":{"type":"event","id":5},"payload":{"type":"event","topic":50,"observations":[{"id":1,"source_order":"12","status":"open","description":[84,97,115,107],"sources":[43]}]}},
    {"key":{"type":"record","id":5},"payload":{"type":"record","gist":[68,101,116,97,105,108,115],"keywords":[50],"sources":[43,44]}}
  ]
}
```

The canonical profile key is the subject/predicate pair. The same event and record numeric IDs can coexist because kinds are part of identity. Timeline observations are stored in ascending `(source_order, id)` order. The last observation is the current descriptive state, while the latest explicit `open` or `resolved` observation is the current typed status. `unspecified` is a descriptive observation that preserves the prior typed status.

## Operations and results

### Validate

```json
{"type":"validate"}
```

Checks the snapshot and returns it as a `snapshot` result. Every other operation performs the same full validation first.

### Remember

```json
{"type":"remember","changes":[
  {"type":"upsert_profile","key":{"subject":1,"predicate":2},"profile":{"value":3,"sources":[42]}},
  {"type":"observe_event","id":5,"topic":50,"observation":{"id":1,"source_order":"12","status":"open","description":[84,97,115,107],"sources":[43]}},
  {"type":"upsert_record","id":5,"record":{"gist":[68,101,116,97,105,108,115],"keywords":[50],"sources":[43,44]}},
  {"type":"forget","key":{"type":"record","id":99}}
]}
```

Changes execute atomically in the supplied order. A success returns the complete updated snapshot. Profile and record upserts replace that key and its evidence. Event observations insert chronologically without discarding prior observations. Exact observation retries have no effect, while conflicting reuse of an observation ID and a changed event topic are errors. A failed action returns the zero-based action index and reason, and no new snapshot.

### Recall

```json
{"type":"recall","query":{"type":"exact","key":{"type":"profile","subject":1,"predicate":2}}}
```

Or use conjunction of optional filters:

```json
{"type":"recall","query":{"type":"filter","filter":{"kind":"event","topic":50,"time":{"start":"10","end":"30"},"limit":5}}}
```

The `filter` object requires `limit`. Other fields are optional: `kind` (`profile`, `event`, `record`), `subject`, `predicate`, `topic`, `keyword`, `time` (inclusive `start` and `end`). A constrained kind-specific field excludes other kinds. A time range matches any retained event observation. Reversed time bounds and zero limit produce empty results. Results follow snapshot order and limit is applied after matching. Exact lookup has zero or one result. Both return:

```json
{"type":"recall","entries":[]}
```

### Forget

```json
{"type":"forget","keys":[{"type":"event","id":5},{"type":"profile","subject":1,"predicate":2}]}
```

Returns the updated snapshot. A missing key is an idempotent no-op. Multiple keys execute as one ordered atomic batch. The caller authorizes the removal.

### Infer

```json
{"type":"infer","query":{"key":{"subject":1,"predicate":9},"value":3},"rules":[{"id":1,"premises":[{"key":{"subject":1,"predicate":2},"value":3}],"conclusion":{"key":{"subject":1,"predicate":9},"value":3}}],"effort_limit":2}
```

Rules have globally unique IDs within their supplied catalog. Premises can be empty. The effort limit counts scans for a novel enabled rule or a final scan certifying closure. Base lookup and witness checking are outside the round budget.

A successful inference result contains one of:

```json
{"type":"infer","outcome":{"type":"proven","witness":{"conclusion":{"key":{"subject":1,"predicate":9},"value":3},"steps":[{"fact":{"key":{"subject":1,"predicate":2},"value":3},"reason":{"type":"base","key":{"subject":1,"predicate":2}}},{"fact":{"key":{"subject":1,"predicate":9},"value":3},"reason":{"type":"by_rule","rule_id":1,"premises":["0"]}}]}}}
```

```json
{"type":"infer","outcome":{"type":"unknown"}}
```

```json
{"type":"infer","outcome":{"type":"limit_exceeded"}}
```

`unknown` certifies non-derivability at closure for the supplied state and rules. `limit_exceeded` means the round budget was consumed before either proof or closure was found. An invalid rule catalog is an inference error.

### Check witness

`{"type":"check_witness","query":... ,"rules":... ,"witness":... }` uses the same query, rules and witness representations as `infer` above. It returns `{"type":"witness_check","accepted":true}` or `false`. Each premise index is a decimal string referencing an earlier step. The engine checks the query, final fact, current profile facts, rule IDs, conclusions and premise references. Invalid but well-formed proof content yields `accepted: false`.

## Response envelope and errors

Every successful transport exchange returns exactly one response:

```json
{"protocol_version":1,"status":"ok","result":{"type":"snapshot","state":{"scope":10,"entries":[]}}}
```

or:

```json
{"protocol_version":1,"status":"error","error":{"type":"batch_action","index":"1","cause":{"code":"missing_source","id":99}}}
```

| Error `type` | Additional fields | Meaning |
| --- | --- | --- |
| `invalid_json` | `message`, `line`, `column` | Malformed JSON or invalid UTF-8 input |
| `invalid_request` | `message`, `line`, `column` | Valid JSON that cannot be decoded under the request contract |
| `unsupported_protocol_version` | `received`, `supported` | Unsupported integer version |
| `invalid_snapshot` | `cause` | Imported snapshot or complete evidence catalog failed core validation |
| `batch_evidence` | `cause` | Batch catalog validation failure returned by the core |
| `batch_action` | `index` (decimal string), `cause` | First failed batch action |
| `inference` | `cause` | Inference failed, for example duplicate rule IDs |

`cause` is a tagged object with a stable `code` and fields defined in the schema. Memory error codes cover `capacity_exceeded`, `scope_mismatch`, `duplicate_key` (key), `duplicate_source` (id), `key_payload_mismatch` (key), `empty_sources`, `missing_source` (id), `ineligible_source` (id), `empty_timeline`, `duplicate_observation` (id), `unordered_timeline`, `empty_record_gist`, `conflicting_observation` (id) and `event_topic_mismatch` (id). Inference error codes are `duplicate_rule_id`, `capacity_exceeded` and `witness_rejected`. The verified inference path checks all produced witnesses before returning a proof.

Syntax/schema diagnostic messages and positions are human-readable information. Integrations should branch on the error type and cause code. Positions use the JSON parser's native line and column values. The response always reports the executable's supported protocol version.

The process exits with code 0 whenever it successfully emits a response, including protocol or domain errors. Input/output transport failures exit nonzero and report diagnostics on standard error. Treat nonzero exit, missing/invalid response, or process timeout/cancellation as transport failures. Keep the prior stored snapshot unless the process returned a successful snapshot result. Use application revision checks for concurrent writes.

## Run

From the repository root:

```sh
cargo build -p memory-cli --locked
cargo test --workspace --locked
python3 examples/snapshot_restart.py target/debug/memory-cli
make verify
```

The restart demonstration uses separate CLI processes and a locally persisted, temporary application snapshot. It does not require any third-party Python packages.
