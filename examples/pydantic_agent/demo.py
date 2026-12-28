"""Run a local Pydantic AI agent against the real Rust CLI, without model API calls."""
import argparse
import asyncio
import os
import tempfile
from pathlib import Path

# The deterministic example does not need package-version checks.
os.environ.setdefault("PYDANTIC_AI_NO_VERSION_CHECK", "1")

from pydantic_ai import Agent, models
from pydantic_ai.messages import ModelResponse, TextPart, ToolCallPart, ToolReturnPart
from pydantic_ai.models.function import FunctionModel

from agent_memory import (
    AsyncCliTransport, EngineError, InMemorySourceHistory, JsonFileSnapshotStorage, MemoryClient,
)
from agent_memory.history import SourceMessage
from agent_memory.models import (
    Fact, FilterQuery, IgnoreProposal, ObserveEvent, Observation, Profile,
    ProfileKey, ProfileMemoryKey, Proven, RecallFilter, Record, RememberProposal,
    Rule, SourceMetadata, Unknown, UpsertProfile, UpsertRecord, encode_text,
)
from agent_memory.pydantic_ai import MemoryDependencies, create_memory_toolset

SCOPE = 10
PREFERENCE = ProfileKey(subject=1, predicate=2)
PROJECT_LANGUAGE = ProfileKey(subject=3, predicate=4)
MATCH = Fact(key=ProfileKey(subject=3, predicate=5), value=1)


def source(id: int, content: str) -> SourceMessage:
    return SourceMessage(metadata=SourceMetadata(id=id, scope=SCOPE), role="user", content=content)


async def call_tool(deps: MemoryDependencies, name: str, arguments: dict):
    """Script a deterministic model tool call and collect the real tool result."""
    def respond(messages, info):
        for message in messages:
            for part in message.parts:
                if isinstance(part, ToolReturnPart):
                    return ModelResponse(parts=[TextPart("Completed.")])
        assert any(tool.name == name for tool in info.function_tools)
        return ModelResponse(parts=[ToolCallPart(name, arguments)])

    agent = Agent(FunctionModel(respond), deps_type=MemoryDependencies,
                  toolsets=[create_memory_toolset()])
    result = await agent.run("Use the requested memory tool.", deps=deps)
    for message in reversed(result.all_messages()):
        for part in message.parts:
            if isinstance(part, ToolReturnPart) and part.tool_name == name:
                return part.content
    raise AssertionError("tool did not return a result")


async def demo(executable: Path, directory: Path):
    models.ALLOW_MODEL_REQUESTS = False
    history = InMemorySourceHistory([
        source(1, "I prefer concise replies and Python."),
        source(2, "The project uses Python. Open task: investigate memory retention."),
        source(3, "The rollout plan is Montréal first, then Tokyo. Batch size is 17."),
        source(4, "Thanks!"),
        source(5, "I now prefer detailed replies. The retention investigation is done."),
        source(6, "Earlier note: the investigation was still open."),
        SourceMessage(metadata=SourceMetadata(id=7, scope=99), role="user",
                      content="Evidence belonging to another scope."),
    ])
    rules = [Rule(id=1, premises=[
        Fact(key=ProfileKey(subject=1, predicate=6), value=7),
        Fact(key=PROJECT_LANGUAGE, value=7),
    ], conclusion=MATCH)]

    def new_client():
        return MemoryClient(scope=SCOPE, capacity=20,
                            storage=JsonFileSnapshotStorage(directory), history=history,
                            transport=AsyncCliTransport(executable), rules=rules)

    client = new_client()
    deps = MemoryDependencies(client, frozenset({1, 2, 3, 4}), allow_remember=True)
    initial = RememberProposal(changes=[
        UpsertProfile(key=PREFERENCE, profile=Profile(value=8, sources=[1])),
        UpsertProfile(key=ProfileKey(subject=1, predicate=6), profile=Profile(value=7, sources=[1])),
        UpsertProfile(key=PROJECT_LANGUAGE, profile=Profile(value=7, sources=[2])),
        ObserveEvent(id=1, topic=9, observation=Observation(
            id=1, source_order="2", status="open", description=encode_text("Investigate retention"), sources=[2]
        )),
        UpsertRecord(id=1, record=Record(gist=encode_text("Rollout plan"), keywords=[10], sources=[3])),
    ])
    await call_tool(deps, "memory_remember", {"proposal": initial.model_dump()})
    before = await client.validate()
    await call_tool(deps, "memory_remember", {"proposal": IgnoreProposal().model_dump()})
    assert await client.validate() == before
    print("Remembered profiles, an open task and a record; ignored a low-value message.")

    # A new client and storage object restore persisted state, with one CLI process per operation.
    client = new_client()
    deps = MemoryDependencies(client, frozenset({5, 6}), allow_remember=True, allow_forget=True)
    recalled = await call_tool(deps, "memory_recall", {
        "query": FilterQuery(filter=RecallFilter(limit=20)).model_dump()
    })
    assert len(recalled) == 5
    assert {entry.payload.type for entry in (await client.validate()).state.entries} == {"profile", "event", "record"}
    print("Restored all three memory kinds after restart.")

    correction = RememberProposal(changes=[
        UpsertProfile(key=PREFERENCE, profile=Profile(value=11, sources=[5])),
        ObserveEvent(id=1, topic=9, observation=Observation(
            id=3, source_order="5", status="resolved", description=encode_text("Investigation complete"), sources=[5]
        )),
        ObserveEvent(id=1, topic=9, observation=Observation(
            id=2, source_order="3", status="open", description=encode_text("Still investigating"), sources=[6]
        )),
    ])
    await call_tool(deps, "memory_remember", {"proposal": correction.model_dump()})
    events = await client.recall(FilterQuery(filter=RecallFilter(kind="event", topic=9, limit=3)))
    assert [observation.id for observation in events[0].payload.observations] == [1, 2, 3]
    assert events[0].payload.observations[-1].status == "resolved"
    records = await call_tool(deps, "memory_record_evidence", {"id": 1})
    assert "Montréal" in str(records)
    print("Corrected a preference, retained chronological task history, and expanded record evidence.")

    before = await client.validate()
    for change, reason in [
        (UpsertProfile(key=PREFERENCE, profile=Profile(value=12, sources=[99])), "missing_source"),
        (UpsertProfile(key=PREFERENCE, profile=Profile(value=12, sources=[7])), "ineligible_source"),
        (ObserveEvent(id=1, topic=9, observation=Observation(
            id=3, source_order="5", status="open", description=encode_text("Conflict"), sources=[5]
        )), "conflicting_observation"),
    ]:
        try:
            await client.remember([change])
        except EngineError as error:
            assert error.error.cause.code == reason
        else:
            raise AssertionError("invalid change was accepted")
        assert await client.validate() == before
    print("Rejected missing evidence, cross-scope evidence and a conflicting transition.")

    outcome = await client.infer(MATCH)
    assert isinstance(outcome, Proven)
    assert await client.check_witness(MATCH, outcome.witness)
    await call_tool(deps, "memory_infer", {"query": MATCH.model_dump(), "effort_limit": 4})
    await call_tool(deps, "memory_forget", {
        "keys": [ProfileMemoryKey(subject=3, predicate=4).model_dump()]
    })
    assert not await client.check_witness(MATCH, outcome.witness)
    assert isinstance(await client.infer(MATCH), Unknown)
    print("Derived a checked conclusion, then invalidated its witness by forgetting a premise.")
    print("Pydantic AI end-to-end demonstration passed.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("executable", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        asyncio.run(demo(args.executable.resolve(), Path(directory)))
