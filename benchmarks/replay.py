"""Compare a stateless agent with the verified memory engine on conversation replay."""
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
from .metrics import (Context, aggregate, aggregate_support, context_support, fit_context,
                      render_entries, render_lines, score)
from .summary import UniformSummary, parse_summary

FIXTURES = Path(__file__).parent / "fixtures"
ENCODING = "o200k_base"
DEFAULT_ARMS = ("no_memory", "structured")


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


def account_query(counts, question, current, context, tokens):
    counts["context_tokens"] += tokens(context.text)
    counts["current_context_tokens"] += tokens(current.text)
    counts["query_input_tokens"] += tokens("\n".join((question.question, current.text, context.text)))


async def replay(conversation, executable, directory, tokens, summary_budget, context_budget, latency, arms):
    catalog = Catalog()
    storage = JsonFileSnapshotStorage(directory / "memory")
    baseline = UniformSummary(directory / "summary.txt", tokens, summary_budget) if "uniform_summary" in arms else None
    transport = TimedTransport(executable, latency["structured"])
    history_rows = []
    quality = {arm: {"retention": [], "retrieval": []} for arm in arms}
    count_fields = ("write_input_tokens", "write_output_tokens", "commits", "peak_storage_bytes",
                    "peak_memory_text_tokens", "context_tokens", "current_context_tokens",
                    "query_input_tokens", "final_memory_text_tokens", "final_storage_bytes")
    counts = {arm: dict.fromkeys(count_fields, 0) for arm in arms}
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

        summary_lines = []
        if baseline is not None:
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
                "no_memory": score(checkpoint, []),
                "structured": score(checkpoint, memory_lines),
            }
            if baseline is not None:
                checks["uniform_summary"] = score(checkpoint, summary_lines)
            checks["structured"]["entry_count"] = len(snapshot.state.entries)
            checks["structured"]["expected_entry_count"] = checkpoint.entry_count
            checks["structured"]["pass"] &= len(snapshot.state.entries) == checkpoint.entry_count
            for arm in arms:
                quality[arm]["retention"].append(checks[arm])
            checkpoint_cases.append({"turn": turn_number, **checks})

        for question in turn.questions:
            expected_evidence = await history.messages(conversation.scope, question.expected_evidence)
            if [m.metadata.id for m in expected_evidence] != question.expected_evidence:
                raise ValueError(f"ineligible gold evidence for {question.id}")

            started = perf_counter_ns()
            current = fit_context([], messages, tokens, context_budget)
            shared_ms = elapsed_ms(started)
            contexts = {"no_memory": Context([], [], "")}
            latency["no_memory"]["query"].append(shared_ms)

            transport.phase = "query"
            queries = [catalog.query(selector) for selector in [question.selector, *question.additional_selectors]]
            record_id = catalog.id(question.record) if question.record is not None else None
            started = perf_counter_ns()
            entries = []
            for query in queries:
                for entry in await client.recall(query):
                    if entry not in entries:
                        entries.append(entry)
            evidence = await client.record_evidence(record_id) if record_id is not None else []
            contexts["structured"] = fit_context(
                render_entries(entries, catalog, prioritize_current=len(queries) > 1),
                evidence, tokens, context_budget,
            )
            latency["structured"]["query"].append(shared_ms + elapsed_ms(started))

            if baseline is not None:
                started = perf_counter_ns()
                lines = parse_summary(await baseline.load())
                evidence = []
                if question.evidence_hint is not None:
                    source_ids = list(dict.fromkeys(
                        id_ for line in lines if question.evidence_hint.casefold() in line.text.casefold()
                        for id_ in line.sources
                    ))
                    evidence = await history.messages(conversation.scope, source_ids)
                contexts["uniform_summary"] = fit_context(lines, evidence, tokens, context_budget, prefer_recent=True)
                latency["uniform_summary"]["query"].append(shared_ms + elapsed_ms(started))

            checks = {}
            for arm, context in contexts.items():
                checks[arm] = score(question, context.lines, context.evidence, expected_evidence)
                checks[arm]["context_tokens"] = tokens(context.text)
                checks[arm]["context"] = context.text
                checks[arm]["support"] = context_support(question, current.evidence, context, expected_evidence)
                quality[arm]["retrieval"].append(checks[arm])
                account_query(counts[arm], question, current, context, tokens)
            current_ids = {message.metadata.id for message in current.evidence}
            needs_history = any(
                not any(set(ids) <= current_ids for ids in [line.sources, *question.alternate_support.get(line.text, [])])
                for line in question.answer_claims()
            ) or not set(question.expected_evidence) <= current_ids
            category = "absence" if question.empty else "history-dependent" if needs_history else "current-turn"
            query_cases.append({
                "turn": turn_number, "id": question.id, "question": question.question,
                "expected_answer": question.answer.description if question.answer else "",
                "category": category, "current_context": current.text,
                "current_sources": [row.metadata.id for row in current.evidence],
                **checks,
            })

    counts["structured"]["final_memory_text_tokens"] = tokens(render_lines(memory_lines))
    snapshot_path = storage.directory / f"scope-{conversation.scope}.json"
    counts["structured"]["final_storage_bytes"] = snapshot_path.stat().st_size if snapshot_path.exists() else 0
    if baseline is not None:
        counts["uniform_summary"]["final_memory_text_tokens"] = tokens(summary_text)
        counts["uniform_summary"]["final_storage_bytes"] = len(summary_text.encode("utf-8"))
    return {
        "name": conversation.name, "turns": len(conversation.turns),
        "messages": len(history_rows), "questions": len(query_cases),
        "quality": {arm: {kind: aggregate(cases) for kind, cases in groups.items()}
                    for arm, groups in quality.items()},
        "tokens_and_storage": {arm: dict(values) for arm, values in counts.items()},
        "checkpoints": checkpoint_cases, "queries": query_cases,
    }


async def run_benchmark(conversations, executable, tokens, *, summary_budget, context_budget, repeats, include_summary=False):
    if min(summary_budget, context_budget, repeats) <= 0:
        raise ValueError("budgets and repetitions must be positive")
    arms = (*DEFAULT_ARMS, "uniform_summary") if include_summary else DEFAULT_ARMS
    latency = {arm: defaultdict(list) for arm in arms}
    reference = None
    for _ in range(repeats):
        current = []
        with tempfile.TemporaryDirectory(prefix="agent-memory-replay-") as root:
            for index, conversation in enumerate(conversations):
                directory = Path(root) / str(index)
                directory.mkdir()
                current.append(await replay(conversation, executable, directory, tokens,
                                            summary_budget, context_budget, latency, arms))
        if reference is None:
            reference = current
        elif current != reference:
            raise RuntimeError("repeated replay changed deterministic scores or token counts")

    results = {}
    for arm in arms:
        totals = defaultdict(int)
        for fixture in reference:
            for key, value in fixture["tokens_and_storage"][arm].items():
                if key.startswith("peak_"):
                    totals[key] = max(totals[key], value)
                else:
                    totals[key] += value
        queries = [case for fixture in reference for case in fixture["queries"]]
        results[arm] = {
            "context_support": aggregate_support([case[arm]["support"] for case in queries]),
            "support_by_category": {
                category: aggregate_support([case[arm]["support"] for case in queries if case["category"] == category])
                for category in ("history-dependent", "current-turn", "absence")
            },
            "retention": aggregate([case[arm] for fixture in reference for case in fixture["checkpoints"]]),
            "retrieval": aggregate([case[arm] for fixture in reference for case in fixture["queries"]]),
            "tokens_and_storage": dict(totals),
            "latency": {phase: distribution(samples) for phase, samples in latency[arm].items()},
        }
    return {"arms": results, "fixtures": reference}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=Path("target/release/memory-cli"))
    parser.add_argument("--fixtures", type=Path, nargs="+", default=sorted(FIXTURES.glob("*.json")))
    parser.add_argument("--summary-tokens", type=int, default=256)
    parser.add_argument("--context-tokens", type=int, default=256)
    parser.add_argument("--repeats", type=int, default=5)
    parser.add_argument("--include-summary", action="store_true", help="Also run the uniform-summary benchmark.")
    parser.add_argument("--model", help="Optional Pydantic AI model identifier for live answer scoring.")
    parser.add_argument("--output", type=Path, help="Write the full JSON report to this path.")
    parser.add_argument("--markdown", type=Path, help="Write a readable Markdown report.")
    parser.add_argument("--json", action="store_true", help="Print aggregate JSON instead of the table.")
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

    conversations = load_conversations(args.fixtures)

    async def run():
        result = await run_benchmark(
            conversations, args.cli.resolve(), tokens, summary_budget=args.summary_tokens,
            context_budget=args.context_tokens, repeats=args.repeats, include_summary=args.include_summary,
        )
        if args.model:
            from .answers import AgentAnswerer, evaluate_answers
            await evaluate_answers(result, conversations, AgentAnswerer(args.model))
        return result

    report = asyncio.run(run())
    report["configuration"] = {
        "tokenizer": ENCODING, "tiktoken_version": version("tiktoken"),
        "summary_tokens": args.summary_tokens, "context_tokens": args.context_tokens,
        "repeats": args.repeats, "executable": args.cli.name,
        "build_directory": args.cli.parent.name,
        "executable_sha256": hashlib.sha256(args.cli.read_bytes()).hexdigest(),
        "fixtures_sha256": {path.name: hashlib.sha256(path.read_bytes()).hexdigest() for path in args.fixtures},
        "platform": f"{platform.system()} {platform.machine()}", "python": platform.python_version(),
        "mode": "scripted memory extraction and query planning",
        "answer_model": args.model,
        "arms": list(report["arms"]),
    }
    from .report import render_report
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    if args.markdown:
        args.markdown.parent.mkdir(parents=True, exist_ok=True)
        args.markdown.write_text(render_report(report, detailed=True), encoding="utf-8")
    if args.json:
        print(json.dumps({"configuration": report["configuration"], "arms": report["arms"]},
                         indent=2, ensure_ascii=False))
    else:
        print(render_report(report), end="")
        if args.output:
            print(f"Full JSON report: {args.output}")
        if args.markdown:
            print(f"Readable report: {args.markdown}")
    if report["arms"]["structured"]["retention"]["passed"] != report["arms"]["structured"]["retention"]["cases"]:
        raise SystemExit("structured retention failed a gold checkpoint")


if __name__ == "__main__":
    main()
