"""Readable benchmark tables and per-question diagnostics."""
from .metrics import aggregate_support

LABELS = {
    "no_memory": "No memory",
    "structured": "Verified memory",
    "uniform_summary": "Uniform summary",
}


def table(headers, rows):
    values = [[str(cell).replace("|", r"\|").replace("\n", " ") for cell in row] for row in [headers, *rows]]
    widths = [max(len(row[index]) for row in values) for index in range(len(headers))]

    def format_row(row):
        return "| " + " | ".join(cell.ljust(width) for cell, width in zip(row, widths)) + " |"

    return "\n".join([format_row(values[0]), format_row(["-" * width for width in widths]),
                       *(format_row(row) for row in values[1:])])


def fraction(result):
    return f"{result['passed']}/{result['cases']}"


def latency(arm, phase):
    stats = arm["latency"].get(phase)
    return f"{stats['p50_ms']:.2f} / {stats['p95_ms']:.2f} ms" if stats else "—"


def render_report(report, *, detailed=False):
    arms = report["arms"]
    model_used = report["configuration"].get("answer_model") is not None
    sections = [
        "# Memory benchmark",
        "Same questions and current interaction in every arm. The no-memory baseline has no access to previous turns.",
        ("Live answers scored using predefined factual rubrics." if model_used else
         "Offline replay — scores measure availability of supporting information, with no model-generated answers."),
    ]
    specifications = [
        ("Questions with full support", lambda a: fraction(a["context_support"])),
        ("History-dependent questions", lambda a: fraction(a["support_by_category"]["history-dependent"])),
        ("Current-turn controls", lambda a: fraction(a["support_by_category"]["current-turn"])),
        ("Absence controls", lambda a: fraction(a["support_by_category"]["absence"])),
        ("Gold claims supported", lambda a: f"{a['context_support']['claims_supported']}/{a['context_support']['claims_expected']}"),
        ("Exact evidence available", lambda a: f"{a['context_support']['evidence_cases_complete']}/{a['context_support']['evidence_cases']}"),
        ("Retained checkpoints", lambda a: fraction(a["retention"])),
        ("Current-context tokens", lambda a: f"{a['tokens_and_storage']['current_context_tokens']:,}"),
        ("Extra memory-context tokens", lambda a: f"{a['tokens_and_storage']['context_tokens']:,}"),
        ("Total question input tokens", lambda a: f"{a['tokens_and_storage']['query_input_tokens']:,}"),
        ("Query preparation p50 / p95", lambda a: latency(a, "query")),
        ("Memory write p50 / p95", lambda a: latency(a, "write")),
        ("Final persisted bytes", lambda a: f"{a['tokens_and_storage']['final_storage_bytes']:,}"),
    ]
    if model_used:
        specifications = [
            ("Correct model answers", lambda a: fraction(a["model_answers"])),
            ("Correct history-dependent answers", lambda a: fraction(a["model_answers_by_category"]["history-dependent"])),
            ("Correct current-turn answers", lambda a: fraction(a["model_answers_by_category"]["current-turn"])),
            ("Correct absence answers", lambda a: fraction(a["model_answers_by_category"]["absence"])),
            ("Grounded model citations", lambda a: f"{a['model_answers']['grounded_citations']}/{a['model_answers']['cases']}"),
            ("Model input tokens", lambda a: f"{a['model_answers']['model_input_tokens']:,}"),
            ("Model output tokens", lambda a: f"{a['model_answers']['model_output_tokens']:,}"),
            ("Total model latency", lambda a: f"{a['model_answers']['total_model_latency_ms'] / 1000:.2f} s"),
            *specifications,
        ]
    sections.append(table(["Metric", *(LABELS[arm] for arm in arms)],
                          [[label, *(get(arm) for arm in arms.values())] for label, get in specifications]))
    rows = []
    for fixture in report["fixtures"]:
        rows.append([fixture["name"], *(fraction(aggregate_support([case[arm]["support"]
                      for case in fixture["queries"]])) for arm in arms)])
    sections.append("## Support by conversation")
    sections.append(table(["Conversation", *(LABELS[arm] for arm in arms)], rows))

    if detailed:
        sections.append("## Question-by-question results")
        for fixture in report["fixtures"]:
            sections.append(f"### {fixture['name']}")
            rows = []
            for case in fixture["queries"]:
                row = [case["question"], case["category"], case["expected_answer"]]
                row.extend("PASS" if case[arm]["support"]["pass"] else "MISS" for arm in arms)
                if model_used:
                    row.extend(("PASS — " if case[arm]["model_answer"]["pass"] else "MISS — ")
                               + case[arm]["model_answer"]["answer"]["text"] for arm in arms)
                rows.append(row)
            sections.append(table(
                ["Question", "Category", "Expected", *(LABELS[arm] + " support" for arm in arms),
                 *([LABELS[arm] + " answer" for arm in arms] if model_used else [])],
                rows,
            ))
        sections.append("## Example retrieved evidence")
        for fixture in report["fixtures"]:
            for case in fixture["queries"]:
                if not case["id"].startswith("practical-"):
                    continue
                sections.append(f"### {case['question']}")
                sections.append("Current interaction in both arms\n\n"
                                + "\n".join("> " + line for line in case["current_context"].splitlines()))
                sections.append("Additional context returned by verified memory\n\n"
                                + "\n".join("> " + line for line in case["structured"]["context"].splitlines()))
    else:
        wins = [
            case for fixture in report["fixtures"] for case in fixture["queries"]
            if case["category"] == "history-dependent" and case["structured"]["support"]["pass"]
            and not case["no_memory"]["support"]["pass"]
        ]
        # Show practical cross-topic examples, then an exact historical detail.
        wins.sort(key=lambda case: (not case["id"].startswith("practical-"),
                                    not case["structured"]["support"]["evidence_expected"]))
        if wins:
            sections.append("## Examples made answerable by memory")
            for case in wins[:3]:
                sections.append(f"- {case['question']}\n  Expected: {case['expected_answer']}\n"
                                "  No memory: MISS | Verified memory: PASS")
    return "\n\n".join(sections) + "\n"
