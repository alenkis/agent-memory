import importlib.util
import json
import os
import unittest
from pathlib import Path

from pydantic import ValidationError

from agent_memory.history import SourceMessage
from agent_memory.models import SourceMetadata
from benchmarks.fixture import Conversation, Gold, Line, SummaryEdit
from benchmarks.metrics import aggregate, fit_context, render_lines, score
from benchmarks.replay import FIXTURES, load_conversations, run_benchmark
from benchmarks.summary import parse_summary, revise_summary

ROOT = Path(__file__).resolve().parents[2]
CLI = Path(os.environ.get("MEMORY_CLI", ROOT / "target/debug/memory-cli"))


class BenchmarkUnitTests(unittest.TestCase):
    def test_uniform_summary_corrections_eviction_and_citations(self):
        old = Line(text="Mira prefers concise replies.", sources=[1])
        detail = Line(text="Montréal rollout.", sources=[2, 3])
        corrected = Line(text="Mira prefers detailed replies.", sources=[4])
        first = render_lines([old, detail])
        edit = SummaryEdit(drop=[old.text], append=[corrected])
        revised = revise_summary(first, edit, len, 1000)
        self.assertEqual(parse_summary(revised), [detail, corrected])
        self.assertEqual(revise_summary(revised, edit, len, 1000), revised)
        limited = revise_summary(first, edit, len, len(corrected.render()))
        self.assertEqual(parse_summary(limited), [corrected])
        self.assertEqual(revise_summary(first, SummaryEdit(), len, 1), "")

    def test_budget_applies_to_complete_context_and_preserves_chronology(self):
        lines = [Line(text=f"Observation {i}", sources=[i]) for i in range(1, 4)]
        budget = len(render_lines(lines[1:]))
        context = fit_context(lines, [], len, budget, prefer_recent=True)
        self.assertEqual(context.lines, lines[1:])
        self.assertLessEqual(len(context.text), budget)
        context = fit_context(lines, [], len, budget)
        self.assertEqual(context.lines, lines[:2])
        evidence = SourceMessage(metadata=SourceMetadata(id=4, scope=1), role="user",
                                 content="Exact original evidence")
        context = fit_context(lines, [evidence], len, 100)
        self.assertEqual(context.evidence, [evidence])
        self.assertLessEqual(len(context.text), 100)
        self.assertTrue(context.text.startswith("[source:4]"))

    def test_scoring_checks_sources_stale_claims_order_and_exact_evidence(self):
        first = Line(text="First observation.", sources=[1])
        second = Line(text="Second observation.", sources=[2])
        gold = Gold(required=[first, second], forbidden=["Stale status."],
                    ordered=[first.text, second.text])
        wrong_source = Line(text=first.text, sources=[3])
        stale = Line(text="Stale status.", sources=[4])
        result = score(gold, [second, wrong_source, stale])
        self.assertFalse(result["pass"])
        self.assertEqual(result["claims_matched"], 1)
        self.assertEqual(result["forbidden_found"], [stale.text])
        self.assertFalse(result["ordered_pass"])
        self.assertFalse(score(gold, [second, first])["pass"])
        self.assertTrue(score(gold, [first, second])["pass"])
        source = SourceMessage(metadata=SourceMetadata(id=1, scope=1), role="user", content="Original")
        changed = source.model_copy(update={"content": "Different"})
        self.assertFalse(score(Gold(), [], [changed], [source])["exact_evidence"])
        self.assertTrue(score(Gold(), [], [source], [source])["pass"])
        self.assertFalse(score(Gold(empty=True), [first])["pass"])
        aggregate_result = aggregate([result, score(gold, [first, second])])
        self.assertEqual(aggregate_result["claims_matched"], 3)
        self.assertEqual(aggregate_result["sources"]["matched"], 3)

    def test_fixture_references_cannot_see_future_sources(self):
        raw = json.loads((FIXTURES / "project-rollout.json").read_text())
        raw["turns"][0]["changes"][0]["sources"] = [20]
        with self.assertRaisesRegex(ValidationError, "outside the current turn"):
            Conversation.model_validate(raw)


@unittest.skipUnless(importlib.util.find_spec("tiktoken"), "install the eval extra")
class ReplayTests(unittest.IsolatedAsyncioTestCase):
    async def test_all_gold_checkpoints_and_queries_through_real_cli(self):
        import tiktoken

        encoding = tiktoken.get_encoding("o200k_base")

        def tokens(text):
            return len(encoding.encode_ordinary(text))

        fixtures = load_conversations(sorted(FIXTURES.glob("*.json")))
        report = await run_benchmark(fixtures, CLI, tokens, summary_budget=256, context_budget=256, repeats=2)
        structured = report["arms"]["structured"]
        baseline = report["arms"]["uniform_summary"]
        self.assertEqual(sum(f["turns"] for f in report["fixtures"]), 33)
        self.assertEqual(sum(f["messages"] for f in report["fixtures"]), 40)
        self.assertEqual(structured["retention"]["passed"], 6)
        self.assertEqual(structured["retention"]["claims_matched"], 73)
        self.assertEqual(structured["retrieval"]["passed"], 27)
        self.assertEqual(structured["retrieval"]["claims_matched"], 59)
        self.assertEqual(structured["retrieval"]["sources"]["f1"], 1.0)
        self.assertEqual(structured["retrieval"]["exact_evidence_cases"], 7)
        self.assertEqual(baseline["retrieval"]["exact_evidence_cases"], 7)
        self.assertEqual(baseline["retention"]["claims_matched"], 72)
        self.assertEqual(baseline["retrieval"]["passed"], 17)
        self.assertEqual(structured["latency"]["write"]["count"], 66)
        self.assertEqual(structured["latency"]["query"]["count"], 54)
        self.assertEqual(structured["latency"]["cli_write"]["count"], 58)
        self.assertEqual(structured["latency"]["cli_query"]["count"], 68)
        self.assertLess(structured["tokens_and_storage"]["context_tokens"],
                        baseline["tokens_and_storage"]["context_tokens"])
        for fixture in report["fixtures"]:
            for case in fixture["queries"]:
                for arm in ("structured", "uniform_summary"):
                    self.assertLessEqual(case[arm]["context_tokens"], 256)

        smaller = await run_benchmark(fixtures, CLI, tokens, summary_budget=128, context_budget=256, repeats=1)
        self.assertEqual(smaller["arms"]["structured"]["retention"]["passed"], 6)
        self.assertLess(smaller["arms"]["uniform_summary"]["retention"]["claims_matched"],
                        baseline["retention"]["claims_matched"])
