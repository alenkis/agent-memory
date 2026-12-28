import importlib.util
import json
import os
import unittest
from pathlib import Path

from pydantic import ValidationError

from agent_memory.history import SourceMessage
from agent_memory.models import SourceMetadata
from benchmarks.answers import Answer, grade_answer
from benchmarks.fixture import AnswerRubric, Conversation, Gold, Line, SummaryEdit
from benchmarks.metrics import Context, aggregate, context_support, fit_context, render_lines, score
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

    def test_context_support_uses_current_messages_without_leaking_history(self):
        current = SourceMessage(metadata=SourceMetadata(id=1, scope=1), role="user", content="Concise replies, please.")
        historical = SourceMessage(metadata=SourceMetadata(id=2, scope=1), role="user", content="Hotel check-in is 15:30.")
        preference = Line(text="User prefers concise replies.", sources=[1])
        record = Line(text="Hotel check-in details.", sources=[2])
        gold = Gold(required=[preference, record])
        empty = Context([], [], "")
        self.assertFalse(context_support(gold, [current], empty, [historical])["pass"])
        self.assertEqual(context_support(gold, [current], empty, [historical])["supported_claims"], 1)
        recalled = Context([record], [historical], record.render())
        self.assertTrue(context_support(gold, [current], recalled, [historical])["pass"])
        changed = historical.model_copy(update={"content": "Wrong check-in"})
        self.assertFalse(context_support(gold, [current], Context([record], [changed], ""), [historical])["pass"])

    def test_answer_grading_requires_actual_grounded_facts_and_handles_unknowns(self):
        rubric = AnswerRubric(description="Detailed replies.", required=[["detailed", "thorough"]], forbidden=["concise"])
        correct = Answer(status="answered", text="Detailed replies.", citations=[10])
        self.assertTrue(grade_answer(rubric, correct, {10}, {10})["pass"])
        self.assertFalse(grade_answer(rubric, correct, {9}, {10})["pass"])
        self.assertFalse(grade_answer(rubric, Answer(status="answered", text="Detailed and concise", citations=[10]), {10}, {10})["pass"])
        self.assertFalse(grade_answer(rubric, Answer(status="answered", text="I have no detailed information", citations=[10]), {9}, {10})["pass"])
        unknown = AnswerRubric(description="Unknown", unknown=True)
        self.assertTrue(grade_answer(unknown, Answer(status="unknown", text="I don't know."), set(), set())["pass"])
        self.assertFalse(grade_answer(unknown, correct, {10}, {10})["pass"])
        chronology = AnswerRubric(description="Chronology", required=[["Tuesday"], ["Friday"]],
                                  ordered=[["Tuesday"], ["Friday"]])
        self.assertTrue(grade_answer(chronology, Answer(status="answered", text="Tuesday then Friday.", citations=[10]), {10}, {10})["pass"])
        self.assertFalse(grade_answer(chronology, Answer(status="answered", text="Friday then Tuesday.", citations=[10]), {10}, {10})["pass"])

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
        report = await run_benchmark(fixtures, CLI, tokens, summary_budget=256, context_budget=256, repeats=2, include_summary=True)
        structured = report["arms"]["structured"]
        baseline = report["arms"]["uniform_summary"]
        self.assertEqual(sum(f["turns"] for f in report["fixtures"]), 33)
        self.assertEqual(sum(f["messages"] for f in report["fixtures"]), 40)
        self.assertEqual(structured["retention"]["passed"], 6)
        self.assertEqual(structured["retention"]["claims_matched"], 73)
        self.assertEqual(structured["context_support"]["passed"], 31)
        self.assertEqual(structured["context_support"]["claims_supported"], 55)
        self.assertEqual(structured["context_support"]["evidence_cases_complete"], 8)
        self.assertEqual(structured["support_by_category"]["history-dependent"]["passed"], 20)
        self.assertEqual(structured["retrieval"]["exact_evidence_cases"], 8)
        self.assertEqual(structured["retrieval"]["passed"], 31)
        no_memory = report["arms"]["no_memory"]
        self.assertEqual(no_memory["context_support"]["passed"], 11)
        self.assertEqual(no_memory["support_by_category"]["current-turn"]["passed"], 9)
        self.assertEqual(no_memory["support_by_category"]["absence"]["passed"], 2)
        self.assertEqual(no_memory["support_by_category"]["history-dependent"]["passed"], 0)
        self.assertEqual(no_memory["context_support"]["evidence_cases_complete"], 2)
        self.assertEqual(no_memory["tokens_and_storage"]["final_storage_bytes"], 0)
        self.assertEqual(no_memory["tokens_and_storage"]["context_tokens"], 0)
        self.assertEqual(no_memory["tokens_and_storage"]["current_context_tokens"],
                         structured["tokens_and_storage"]["current_context_tokens"])
        self.assertEqual(baseline["retention"]["claims_matched"], 72)
        self.assertEqual(structured["latency"]["write"]["count"], 66)
        self.assertEqual(structured["latency"]["query"]["count"], 62)
        self.assertEqual(structured["latency"]["cli_write"]["count"], 58)
        self.assertEqual(structured["latency"]["cli_query"]["count"], 88)
        self.assertLess(structured["tokens_and_storage"]["context_tokens"],
                        baseline["tokens_and_storage"]["context_tokens"])
        for fixture in report["fixtures"]:
            for case in fixture["queries"]:
                self.assertEqual(case["no_memory"]["context"], "")
                self.assertEqual(case["no_memory"]["sources"]["returned_ids"], [])
                for arm in ("no_memory", "structured", "uniform_summary"):
                    self.assertLessEqual(case[arm]["context_tokens"], 256)

        smaller = await run_benchmark(fixtures, CLI, tokens, summary_budget=128, context_budget=256, repeats=1, include_summary=True)
        self.assertEqual(smaller["arms"]["structured"]["retention"]["passed"], 6)
        self.assertLess(smaller["arms"]["uniform_summary"]["retention"]["claims_matched"],
                        baseline["retention"]["claims_matched"])


@unittest.skipUnless(importlib.util.find_spec("pydantic_ai"), "install the ai extra")
class AnswerRunnerTests(unittest.IsolatedAsyncioTestCase):
    async def test_shared_agent_receives_only_the_arm_context(self):
        from pydantic_ai import models
        from pydantic_ai.messages import ModelResponse, ToolCallPart, UserPromptPart
        from pydantic_ai.models.function import FunctionModel

        from benchmarks.answers import AgentAnswerer, evaluate_answers
        from benchmarks.fixture import Question, Selector, Turn, Message, Checkpoint

        previous = models.ALLOW_MODEL_REQUESTS
        models.ALLOW_MODEL_REQUESTS = False
        self.addCleanup(setattr, models, "ALLOW_MODEL_REQUESTS", previous)
        prompts = []

        def respond(messages, info):
            prompt = next(part.content for message in messages for part in message.parts
                          if isinstance(part, UserPromptPart))
            prompts.append(prompt)
            if "prefers detailed" in prompt:
                answer = Answer(status="answered", text="Detailed replies.", citations=[1])
            else:
                answer = Answer(status="unknown", text="I don't know.")
            return ModelResponse(parts=[ToolCallPart(info.output_tools[0].name, answer.model_dump())])

        question = Question(
            id="preference", question="How should I reply?",
            selector=Selector(kind="profile"), required=[Line(text="Mira prefers detailed replies.", sources=[1])],
            answer=AnswerRubric(description="Detailed", required=[["detailed"]]),
        )
        fixture = Conversation(name="agent-test", scope=1, turns=[
            Turn(messages=[Message(id=1, role="user", text="Detailed replies, please.")]),
            Turn(messages=[Message(id=2, role="user", text="Thanks.")],
                 questions=[question], checkpoint=Checkpoint(entry_count=1, required=question.required)),
        ])
        case = {
            "id": question.id, "category": "history-dependent",
            "current_context": "[source:2] user: Thanks.", "current_sources": [2],
            "no_memory": {"context": "", "sources": {"returned_ids": []}},
            "structured": {"context": "Mira prefers detailed replies. [sources:1]",
                           "sources": {"returned_ids": [1]}},
        }
        report = {"arms": {"no_memory": {}, "structured": {}},
                  "fixtures": [{"name": fixture.name, "queries": [case]}]}
        await evaluate_answers(report, [fixture], AgentAnswerer(FunctionModel(respond)))
        self.assertEqual(len(prompts), 2)
        self.assertNotIn("prefers detailed", prompts[0])
        self.assertIn("prefers detailed", prompts[1])
        self.assertNotIn("required", prompts[1])
        self.assertEqual(report["arms"]["no_memory"]["model_answers"]["passed"], 0)
        self.assertEqual(report["arms"]["structured"]["model_answers"]["passed"], 1)
        self.assertEqual(report["arms"]["structured"]["model_answers"]["model_requests"], 1)
