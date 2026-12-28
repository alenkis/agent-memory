"""Common context rendering, budget enforcement and exact gold scoring."""
from collections.abc import Callable, Sequence
from dataclasses import dataclass

from agent_memory.history import SourceMessage
from agent_memory.models import Entry, EventPayload, ProfileMemoryKey, ProfilePayload, RecordPayload, decode_text

from .fixture import Catalog, Gold, Line, Question

TokenCount = Callable[[str], int]


def render_entries(entries: Sequence[Entry], catalog: Catalog, *, prioritize_current: bool = False) -> list[Line]:
    lines = []
    history = []
    for entry in entries:
        payload = entry.payload
        if isinstance(payload, ProfilePayload) and isinstance(entry.key, ProfileMemoryKey):
            text = f"{catalog.label(entry.key.subject)} {catalog.label(entry.key.predicate)} {catalog.label(payload.value)}."
            lines.append(Line(text=text, sources=payload.sources))
        elif isinstance(payload, EventPayload):
            name = catalog.label(entry.key.id)
            latest_status = next((obs for obs in reversed(payload.observations)
                                  if obs.status != "unspecified"), None)
            if latest_status is not None:
                lines.append(Line(text=f"{name} is {latest_status.status}.", sources=latest_status.sources))
            for obs in payload.observations:
                description = decode_text(obs.description)
                target = history if prioritize_current else lines
                target.append(Line(text=f"{name}, observation {obs.id}: {description}", sources=obs.sources))
        elif isinstance(payload, RecordPayload):
            lines.append(Line(text=decode_text(payload.gist), sources=payload.sources))
        else:
            raise ValueError("inconsistent entry")
    return lines + history


def render_message(message: SourceMessage) -> str:
    return f"[source:{message.metadata.id}] {message.role}: {message.content}"


def render_lines(lines: Sequence[Line]) -> str:
    return "\n".join(line.render() for line in lines)


@dataclass
class Context:
    lines: list[Line]
    evidence: list[SourceMessage]
    text: str


def fit_context(lines: Sequence[Line], evidence: Sequence[SourceMessage],
                tokens: TokenCount, budget: int, *, prefer_recent: bool = False) -> Context:
    """Prioritize requested full evidence, then retain whole memory sentences that fit."""
    chunks: list[str] = []
    selected_evidence = []
    selected_lines = []
    for message in evidence:
        chunk = render_message(message)
        if tokens("\n".join([*chunks, chunk])) > budget:
            break
        selected_evidence.append(message)
        chunks.append(chunk)
    candidates = reversed(lines) if prefer_recent else iter(lines)
    for line in candidates:
        proposed = [line, *selected_lines] if prefer_recent else [*selected_lines, line]
        text = "\n".join([*chunks, *(item.render() for item in proposed)])
        if tokens(text) <= budget:
            selected_lines = proposed
    return Context(selected_lines, selected_evidence,
                   "\n".join([*chunks, *(line.render() for line in selected_lines)]))


def overlap(expected: set[int], actual: set[int]) -> dict:
    return {"matched": len(expected & actual), "expected": len(expected), "returned": len(actual)}


def score(gold: Gold, lines: Sequence[Line], evidence: Sequence[SourceMessage] = (),
          expected_evidence: Sequence[SourceMessage] = ()) -> dict:
    # Gold requires exact text plus its independently annotated source set.
    present = {(line.text, frozenset(line.sources)) for line in lines}
    missing = [line.render() for line in gold.required if (line.text, frozenset(line.sources)) not in present]
    expected_by_text = {line.text: frozenset(line.sources) for line in gold.required}
    positions = {}
    for index, line in enumerate(lines):
        if line.text in gold.ordered and frozenset(line.sources) == expected_by_text[line.text]:
            positions.setdefault(line.text, index)
    gold_positions = [positions[text] for text in gold.ordered if text in positions]
    ordered_pass = len(gold_positions) == len(gold.ordered) and gold_positions == sorted(gold_positions)
    forbidden = sorted({line.text for line in lines} & set(gold.forbidden))
    expected_sources = {source for line in gold.required for source in line.sources}
    expected_sources.update(message.metadata.id for message in expected_evidence)
    actual_sources = {source for line in lines for source in line.sources}
    actual_sources.update(message.metadata.id for message in evidence)
    exact_evidence = list(evidence) == list(expected_evidence)
    return {
        "claims_matched": len(gold.required) - len(missing),
        "claims_expected": len(gold.required),
        "claims_returned": len(present),
        "missing_claims": missing,
        "forbidden_found": forbidden,
        "empty_pass": not gold.empty or not (lines or evidence),
        "ordered_pass": ordered_pass,
        "sources": {**overlap(expected_sources, actual_sources),
                    "expected_ids": sorted(expected_sources), "returned_ids": sorted(actual_sources)},
        "evidence": {**overlap({m.metadata.id for m in expected_evidence}, {m.metadata.id for m in evidence}),
                     "expected_ids": [m.metadata.id for m in expected_evidence],
                     "returned_ids": [m.metadata.id for m in evidence]},
        "exact_evidence": exact_evidence,
        "pass": not missing and not forbidden and ordered_pass
                and (not gold.empty or not (lines or evidence)) and exact_evidence,
    }


def ratios(matched: int, expected: int, returned: int) -> dict:
    precision = matched / returned if returned else (1.0 if not expected else 0.0)
    recall = matched / expected if expected else 1.0
    return {"precision": precision, "recall": recall,
            "f1": 2 * precision * recall / (precision + recall) if precision + recall else 0.0}


def aggregate(cases: Sequence[dict]) -> dict:
    matched = sum(case["claims_matched"] for case in cases)
    expected = sum(case["claims_expected"] for case in cases)
    returned = sum(case["claims_returned"] for case in cases)
    claims = ratios(matched, expected, returned)
    result = {
        "cases": len(cases), "passed": sum(case["pass"] for case in cases),
        "claims_matched": matched, "claims_expected": expected, "claims_returned": returned,
        "claim_precision": claims["precision"], "claim_recall": claims["recall"], "claim_f1": claims["f1"],
        "stale_claim_cases": sum(bool(case["forbidden_found"]) for case in cases),
        "order_failure_cases": sum(not case["ordered_pass"] for case in cases),
    }
    for name in ("sources", "evidence"):
        n, e, r = (sum(case[name][key] for case in cases) for key in ("matched", "expected", "returned"))
        result[name] = {"matched": n, "expected": e, "returned": r, **ratios(n, e, r)}
    detailed = [case for case in cases if case["evidence"]["expected"]]
    result["exact_evidence_cases"] = sum(case["exact_evidence"] for case in detailed)
    result["evidence_cases"] = len(detailed)
    return result


def context_support(gold: Gold, current: Sequence[SourceMessage], context: Context,
                    expected_evidence: Sequence[SourceMessage]) -> dict:
    """Measure gold answer information available from memory claims or raw messages."""
    claims = gold.answer_claims() if isinstance(gold, Question) else gold.required
    alternatives = gold.alternate_support if isinstance(gold, Question) else {}
    present = {(line.text, frozenset(line.sources)) for line in context.lines}
    raw = {message.metadata.id: message for message in [*current, *context.evidence]}
    supported = [
        line for line in claims
        if (line.text, frozenset(line.sources)) in present
        or any(set(ids) <= raw.keys() for ids in [line.sources, *alternatives.get(line.text, [])])
    ]
    missing = [line.render() for line in claims if line not in supported]
    unavailable_evidence = [message.metadata.id for message in expected_evidence
                            if raw.get(message.metadata.id) != message]
    stale = sorted({line.text for line in context.lines} & set(gold.forbidden))
    return {
        "supported_claims": len(supported),
        "expected_claims": len(claims),
        "missing_claims": missing,
        "missing_evidence_ids": unavailable_evidence,
        "evidence_expected": len(expected_evidence),
        "evidence_available": len(expected_evidence) - len(unavailable_evidence),
        "stale_claims": stale,
        "pass": not missing and not unavailable_evidence and not stale
                and (not gold.empty or not (context.lines or context.evidence)),
    }


def aggregate_support(cases: Sequence[dict]) -> dict:
    claims = sum(case["expected_claims"] for case in cases)
    supported = sum(case["supported_claims"] for case in cases)
    evidence = [case for case in cases if case["evidence_expected"]]
    return {
        "cases": len(cases),
        "passed": sum(case["pass"] for case in cases),
        "claims_supported": supported,
        "claims_expected": claims,
        "claim_coverage": supported / claims if claims else 1.0,
        "evidence_cases": len(evidence),
        "evidence_cases_complete": sum(not case["missing_evidence_ids"] for case in evidence),
    }
