"""Replay annotated conversations against the production Rust CLI and a uniform summary."""
import argparse
import asyncio
import json
import hashlib
import math
import platform
import statistics
import tempfile
from collections import defaultdict
from importlib.metadata import version
from pathlib import Path
from time import perf_counter_ns

from agent_memory import AsyncCliTransport, InMemorySourceHistory, JsonFileSnapshotStorage, MemoryClient, retain
from agent_memory.models import IgnoreProposal, RememberProposal

from .fixture import Catalog, Conversation
from .metrics import aggregate, fit_context, render_entries, render_lines, score
from .summary import UniformSummary, parse_summary

FIXTURES = Path(__file__).parent / "fixtures"
ENCODING = "o200k_base"
ARMS = ("structured", "uniform_summary")


class TimedTransport(AsyncCliTransport):
    def __init__(self, executable, latency):
        super().__init__(executable)
        self.latency = latency
        self.phase = "write"

    async def execute(self, request):
        started = perf_counter_ns()
        try:
            return await super().execute(request)
        finally:
            self.latency[f"cli_{self.phase}"].append(elapsed_ms(started))


class ScriptedExtractor:
    def __init__(self, proposal):
        self.proposal = proposal

    async def propose(self, messages):
        return self.proposal


def elapsed_ms(started):
    return (perf_counter_ns() - started) / 1_000_000


def distribution(samples):
    if not samples:
        return {"count": 0, "total_ms": 0.0, "p50_ms": None, "p95_ms": None}
    ordered = sorted(samples)
    return {
        "count": len(samples), "total_ms": round(sum(samples), 3),
        "p50_ms": round(statistics.median(samples), 3),
        "p95_ms": round(ordered[math.ceil(0.95 * len(ordered)) - 1], 3),
    }


def load_conversations(paths):
    conversations = [Conversation.model_validate_json(path.read_bytes()) for path in paths]
    if not conversations or len({fixture.name for fixture in conversations}) != len(conversations):
        raise ValueError("fixtures must have distinct names")
    return conversations


def write_payload(messages):
    return json.dumps([{"id": message.metadata.id, "role": message.role, "content": message.content}
                       for message in messages], ensure_ascii=False)


def account_query(counts, question, context, tokens):
    counts["context_tokens"] += tokens(context.text)
    counts["query_input_tokens"] += tokens(question.question + "\n" + context.text)


async def replay(conversation, executable, directory, tokens, summary_budget, context_budget, latency):
    catalog = Catalog()
    storage = JsonFileSnapshotStorage(directory / "memory")
    baseline = UniformSummary(directory / "summary.txt", tokens, summary_budget)
    transport = TimedTransport(executable, latency["structured"])
    history_rows = []
    quality = {arm: {"retention": [], "retrieval": []} for arm in ARMS}
    counts = {arm: defaultdict(int) for arm in ARMS}
    checkpoint_cases = []
    query_cases = []
    memory_lines = []
    summary_text = ""

    for turn_number, turn in enumerate(conversation.turns, 1):
        messages = [message.to_source(conversation.scope) for message in turn.messages]
        history_rows.extend(messages)
        history = InMemorySourceHistory(history_rows)
        client = MemoryClient(scope=conversation.scope, capacity=128,
                              storage=storage, history=history, transport=transport)
        changes = [catalog.change(change) for change in turn.changes]
        proposal = RememberProposal(changes=changes) if changes else IgnoreProposal()
        payload = write_payload(messages)

        transport.phase = "write"
        started = perf_counter_ns()
        result = await retain(client, ScriptedExtractor(proposal), messages)
        latency["structured"]["write"].append(elapsed_ms(started))
        snapshot = result if result is not None else await storage.load(conversation.scope)
        memory_lines = render_entries(snapshot.state.entries, catalog)
        counts["structured"]["write_input_tokens"] += tokens(payload)
        counts["structured"]["write_output_tokens"] += tokens(proposal.model_dump_json())
        counts["structured"]["commits"] += int(result is not None)
        if result is not None:
            counts["structured"]["peak_storage_bytes"] = max(
                counts["structured"]["peak_storage_bytes"],
                (storage.directory / f"scope-{conversation.scope}.json").stat().st_size,
            )
        counts["structured"]["peak_memory_text_tokens"] = max(
            counts["structured"]["peak_memory_text_tokens"], tokens(render_lines(memory_lines))
        )

        started = perf_counter_ns()
        previous, summary_text = await baseline.update(turn.summary)
        latency["uniform_summary"]["write"].append(elapsed_ms(started))
        summary_lines = parse_summary(summary_text)
        counts["uniform_summary"]["write_input_tokens"] += tokens(previous + "\n" + payload)
        counts["uniform_summary"]["write_output_tokens"] += tokens(summary_text)
        counts["uniform_summary"]["commits"] += int(previous != summary_text)
        counts["uniform_summary"]["peak_storage_bytes"] = max(
            counts["uniform_summary"]["peak_storage_bytes"], len(summary_text.encode("utf-8"))
        )
        counts["uniform_summary"]["peak_memory_text_tokens"] = max(
            counts["uniform_summary"]["peak_memory_text_tokens"], tokens(summary_text)
        )

        if turn.checkpoint is not None:
            checkpoint = turn.checkpoint
            checks = {
                "structured": score(checkpoint, memory_lines),
                "uniform_summary": score(checkpoint, summary_lines),
            }
            checks["structured"]["entry_count"] = len(snapshot.state.entries)
            checks["structured"]["expected_entry_count"] = checkpoint.entry_count
            checks["structured"]["pass"] &= len(snapshot.state.entries) == checkpoint.entry_count
            for arm in ARMS:
                quality[arm]["retention"].append(checks[arm])
            checkpoint_cases.append({"turn": turn_number, **checks})

        for question in turn.questions:
            expected_evidence = await history.messages(conversation.scope, question.expected_evidence)
            if [m.metadata.id for m in expected_evidence] != question.expected_evidence:
                raise ValueError(f"ineligible gold evidence for {question.id}")

            transport.phase = "query"
            query = catalog.query(question.selector)
            record_id = catalog.id(question.record) if question.record is not None else None
            started = perf_counter_ns()
            entries = await client.recall(query)
            evidence = await client.record_evidence(record_id) if record_id is not None else []
            structured = fit_context(render_entries(entries, catalog), evidence, tokens, context_budget)
            latency["structured"]["query"].append(elapsed_ms(started))

            started = perf_counter_ns()
            lines = parse_summary(await baseline.load())
            evidence = []
            if question.evidence_hint is not None:
                source_ids = list(dict.fromkeys(
                    id_ for line in lines if question.evidence_hint.casefold() in line.text.casefold()
                    for id_ in line.sources
                ))
                evidence = await history.messages(conversation.scope, source_ids)
            uniform = fit_context(lines, evidence, tokens, context_budget, prefer_recent=True)
            latency["uniform_summary"]["query"].append(elapsed_ms(started))

            checks = {}
            for arm, context in (("structured", structured), ("uniform_summary", uniform)):
                checks[arm] = score(question, context.lines, context.evidence, expected_evidence)
                checks[arm]["context_tokens"] = tokens(context.text)
                quality[arm]["retrieval"].append(checks[arm])
                account_query(counts[arm], question, context, tokens)
            query_cases.append({"turn": turn_number, "id": question.id, "question": question.question, **checks})

    for arm, text in (("structured", render_lines(memory_lines)), ("uniform_summary", summary_text)):
        counts[arm]["final_memory_text_tokens"] = tokens(text)
    snapshot_path = storage.directory / f"scope-{conversation.scope}.json"
    counts["structured"]["final_storage_bytes"] = snapshot_path.stat().st_size if snapshot_path.exists() else 0
    counts["uniform_summary"]["final_storage_bytes"] = len(summary_text.encode("utf-8"))
    return {
        "name": conversation.name, "turns": len(conversation.turns),
        "messages": len(history_rows), "questions": len(query_cases),
        "quality": {arm: {kind: aggregate(cases) for kind, cases in groups.items()}
                    for arm, groups in quality.items()},
        "tokens_and_storage": {arm: dict(values) for arm, values in counts.items()},
        "checkpoints": checkpoint_cases, "queries": query_cases,
    }


async def run_benchmark(conversations, executable, tokens, *, summary_budget, context_budget, repeats):
    if min(summary_budget, context_budget, repeats) <= 0:
        raise ValueError("budgets and repetitions must be positive")
    latency = {arm: defaultdict(list) for arm in ARMS}
    reference = None
    for _ in range(repeats):
        current = []
        with tempfile.TemporaryDirectory(prefix="agent-memory-replay-") as root:
            for index, conversation in enumerate(conversations):
                directory = Path(root) / str(index)
                directory.mkdir()
                current.append(await replay(conversation, executable, directory, tokens,
                                            summary_budget, context_budget, latency))
        if reference is None:
            reference = current
        elif current != reference:
            raise RuntimeError("repeated replay changed deterministic scores or token counts")

    arms = {}
    for arm in ARMS:
        totals = defaultdict(int)
        for fixture in reference:
            for key, value in fixture["tokens_and_storage"][arm].items():
                if key.startswith("peak_"):
                    totals[key] = max(totals[key], value)
                else:
                    totals[key] += value
        arms[arm] = {
            "retention": aggregate([case[arm] for fixture in reference for case in fixture["checkpoints"]]),
            "retrieval": aggregate([case[arm] for fixture in reference for case in fixture["queries"]]),
            "tokens_and_storage": dict(totals),
            "latency": {phase: distribution(samples) for phase, samples in latency[arm].items()},
        }
    return {"arms": arms, "fixtures": reference}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=Path("target/release/memory-cli"))
    parser.add_argument("--fixtures", type=Path, nargs="+", default=sorted(FIXTURES.glob("*.json")))
    parser.add_argument("--summary-tokens", type=int, default=256)
    parser.add_argument("--context-tokens", type=int, default=256)
    parser.add_argument("--repeats", type=int, default=5)
    parser.add_argument("--output", type=Path, help="Write the full JSON report to this path.")
    args = parser.parse_args()
    if not args.cli.is_file():
        parser.error("build the memory CLI with cargo build -p memory-cli --release --locked")
    if min(args.summary_tokens, args.context_tokens, args.repeats) <= 0:
        parser.error("budgets and repetitions must be positive")
    try:
        import tiktoken
    except ImportError:
        parser.error("install the eval extra: python -m pip install -e '.[eval]'")
    encoding = tiktoken.get_encoding(ENCODING)

    def tokens(text):
        return len(encoding.encode_ordinary(text))

    report = asyncio.run(run_benchmark(
        load_conversations(args.fixtures), args.cli.resolve(), tokens,
        summary_budget=args.summary_tokens, context_budget=args.context_tokens, repeats=args.repeats,
    ))
    report["configuration"] = {
        "tokenizer": ENCODING, "tiktoken_version": version("tiktoken"),
        "summary_tokens": args.summary_tokens, "context_tokens": args.context_tokens,
        "repeats": args.repeats, "executable": args.cli.name,
        "build_directory": args.cli.parent.name,
        "executable_sha256": hashlib.sha256(args.cli.read_bytes()).hexdigest(),
        "fixtures_sha256": {path.name: hashlib.sha256(path.read_bytes()).hexdigest() for path in args.fixtures},
        "platform": f"{platform.system()} {platform.machine()}", "python": platform.python_version(),
        "mode": "scripted annotations; no model API calls",
    }
    if args.output:
        args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps({"configuration": report["configuration"], "arms": report["arms"]},
                     indent=2, ensure_ascii=False))
    if report["arms"]["structured"]["retention"]["passed"] != report["arms"]["structured"]["retention"]["cases"]:
        raise SystemExit("structured retention failed a gold checkpoint")


if __name__ == "__main__":
    main()
