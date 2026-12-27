#!/usr/bin/env python3
"""Persist a v1 snapshot, restart the CLI, and recover exact memories and evidence.

This example uses only Python's standard library. Each call starts a new native
process; identifiers, metadata, the snapshot, and original history belong to the caller.
"""

import argparse
import json
import subprocess
import tempfile
from pathlib import Path


class IdTable:
    """A persistent, collision-free mapping of exact strings to u32 IDs."""

    def __init__(self, labels=()):
        self.labels = list(labels)
        if len(self.labels) != len(set(self.labels)):
            raise ValueError("duplicate identifier labels")
        if len(self.labels) > 2**32:
            raise ValueError("identifier table exceeds u32 capacity")

    def intern(self, label):
        try:
            return self.labels.index(label)
        except ValueError:
            if len(self.labels) == 2**32:
                raise ValueError("identifier table is full")
            self.labels.append(label)
            return len(self.labels) - 1

    def resolve(self, identifier):
        return self.labels[identifier]


def invoke(executable, stored, operation):
    request = {
        "protocol_version": 1,
        "expected_scope": stored["expected_scope"],
        "capacity": stored["capacity"],
        "state": stored["state"],
        "evidence": stored["evidence"],
        "operation": operation,
    }
    completed = subprocess.run(
        [str(executable)],
        input=json.dumps(request, ensure_ascii=False).encode("utf-8"),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=True,
    )
    response = json.loads(completed.stdout)
    if response.get("protocol_version") != 1:
        raise RuntimeError(f"unexpected protocol response: {response!r}")
    if response.get("status") != "ok":
        raise RuntimeError(f"memory request failed: {response['error']!r}")
    return response["result"]


def bytes_of(text):
    return list(text.encode("utf-8"))


def save(path, stored):
    path.write_text(json.dumps(stored, ensure_ascii=False, indent=2), encoding="utf-8")


def demonstrate(executable, path):
    ids = IdTable()
    scope, chat = ids.intern("client:123"), ids.intern("chat:42")
    user, project = ids.intern("user"), ids.intern("project:東京")
    format_key = {"subject": user, "predicate": ids.intern("prefers_format")}
    prefer_key = {"subject": user, "predicate": ids.intern("prefers_language")}
    uses_key = {"subject": project, "predicate": ids.intern("uses_language")}
    concise, python = ids.intern("concise"), ids.intern("Python")
    topic = ids.intern("implementation")
    task = ids.intern("task:review")
    record = ids.intern("record:design")
    observation = ids.intern("observation:review-open")
    first_source = ids.intern("message:42")
    second_source = ids.intern("message:43")
    third_source = ids.intern("message:44")
    # Exact strings are supported even when empty or visually similar after normalization.
    empty_id = ids.intern("")
    unicode_id = ids.intern("café")
    assert ids.intern("cafe\N{COMBINING ACUTE ACCENT}") != unicode_id

    stored = {
        "protocol_version": 1,
        "expected_scope": scope,
        "capacity": 32,
        "state": {"scope": scope, "entries": []},
        "identifier_labels": ids.labels,
        "evidence": [
            {"id": source, "scope": chat, "eligible_scope": scope}
            for source in (first_source, second_source, third_source)
        ],
        "history": {
            str(first_source): "Please keep answers concise. I prefer Python.",
            str(second_source): "The project uses Python. Open a task to review the implementation.",
            str(third_source): "Detailed plan — café, 東京, 🚀. Retain the source for exact recovery.",
        },
    }
    result = invoke(executable, stored, {
        "type": "remember",
        "changes": [
            {"type": "upsert_profile", "key": format_key, "profile": {"value": concise, "sources": [first_source]}},
            {"type": "upsert_profile", "key": prefer_key, "profile": {"value": python, "sources": [first_source]}},
            {"type": "upsert_profile", "key": uses_key, "profile": {"value": python, "sources": [second_source]}},
            {"type": "observe_event", "id": task, "topic": topic, "observation": {
                "id": observation, "source_order": "10", "status": "open",
                "description": bytes_of("Review implementation"), "sources": [second_source],
            }},
            {"type": "upsert_record", "id": record, "record": {
                "gist": bytes_of("Detailed plan — 東京 🚀"), "keywords": [topic], "sources": [third_source],
            }},
        ],
    })
    assert result["type"] == "snapshot"
    stored["state"] = result["state"]
    save(path, stored)
    print(f"Persisted {len(stored['state']['entries'])} memory entries to a JSON file.")

    # Reload both the snapshot and the ID mapping from disk. The next invocation
    # starts a fresh CLI process and validates the reconstructed input.
    stored = json.loads(path.read_text(encoding="utf-8"))
    ids = IdTable(stored["identifier_labels"])
    assert ids.resolve(empty_id) == ""
    assert ids.intern("café") == unicode_id
    assert ids.resolve(project) == "project:東京"
    restored = invoke(executable, stored, {"type": "validate"})
    assert restored["state"] == stored["state"]

    recalled = [
        invoke(executable, stored, {"type": "recall", "query": {"type": "exact", "key": key}})["entries"][0]
        for key in (
            {"type": "profile", **format_key},
            {"type": "event", "id": task},
            {"type": "record", "id": record},
        )
    ]
    assert ids.resolve(recalled[0]["payload"]["value"]) == "concise"
    assert recalled[1]["payload"]["observations"][-1]["status"] == "open"
    details = recalled[2]["payload"]
    assert bytes(details["gist"]).decode("utf-8") == "Detailed plan — 東京 🚀"
    print("Restored profile, event and record in fresh CLI processes.")
    print("Original record evidence:", stored["history"][str(details["sources"][0])])

    correction = ids.intern("message:45")
    stored["evidence"].append({"id": correction, "scope": chat, "eligible_scope": scope})
    stored["history"][str(correction)] = "I now prefer detailed answers. Review approved."
    closed_observation = ids.intern("observation:review-resolved")
    detailed = ids.intern("detailed")
    stored["state"] = invoke(executable, stored, {
        "type": "remember",
        "changes": [
            {"type": "upsert_profile", "key": format_key, "profile": {"value": detailed, "sources": [correction]}},
            {"type": "observe_event", "id": task, "topic": topic, "observation": {
                "id": closed_observation, "source_order": "20", "status": "resolved",
                "description": bytes_of("Review approved"), "sources": [correction],
            }},
        ],
    })["state"]
    stored["identifier_labels"] = ids.labels
    save(path, stored)
    entries = invoke(executable, stored, {"type": "recall", "query": {"type": "filter", "filter": {"kind": "event", "topic": topic, "limit": 1}}})["entries"]
    assert [item["status"] for item in entries[0]["payload"]["observations"]] == ["open", "resolved"]
    print("Corrected the preference and retained the full event timeline.")

    conclusion = {"key": {"subject": project, "predicate": ids.intern("matches_preference")}, "value": user}
    rules = [{"id": ids.intern("rule:language-match"), "premises": [
        {"key": uses_key, "value": python}, {"key": prefer_key, "value": python},
    ], "conclusion": conclusion}]
    outcome = invoke(executable, stored, {"type": "infer", "query": conclusion, "rules": rules, "effort_limit": 2})["outcome"]
    assert outcome["type"] == "proven"
    check = {"type": "check_witness", "query": conclusion, "rules": rules, "witness": outcome["witness"]}
    assert invoke(executable, stored, check)["accepted"]
    stored["state"] = invoke(executable, stored, {"type": "forget", "keys": [{"type": "profile", **uses_key}]})["state"]
    stored["identifier_labels"] = ids.labels
    save(path, stored)
    assert not invoke(executable, stored, check)["accepted"]
    assert invoke(executable, stored, {"type": "infer", "query": conclusion, "rules": rules, "effort_limit": 2})["outcome"]["type"] == "unknown"
    print("Derived and checked a witness, then invalidated it by forgetting its premise.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, nargs="?", default=Path("target/debug/memory-cli"))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="agent-memory-restart-") as directory:
        demonstrate(args.executable.resolve(), Path(directory) / "snapshot.json")


if __name__ == "__main__":
    main()
