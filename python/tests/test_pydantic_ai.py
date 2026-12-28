import importlib.util
import json
import unittest

from test_client import ClientFixture, message, profile

from agent_memory.models import IgnoreProposal, RememberProposal
from agent_memory.pipeline import retain


@unittest.skipUnless(importlib.util.find_spec("pydantic_ai"), "install the ai extra")
class IntegrationTests(ClientFixture):
    async def asyncSetUp(self):
        from pydantic_ai import models

        self.previous = models.ALLOW_MODEL_REQUESTS
        models.ALLOW_MODEL_REQUESTS = False
        self.addCleanup(setattr, models, "ALLOW_MODEL_REQUESTS", self.previous)
        await super().asyncSetUp()

    async def test_extractor_uses_bounded_source_window_and_ignores(self):
        from pydantic_ai.messages import ModelResponse, ToolCallPart, UserPromptPart
        from pydantic_ai.models.function import FunctionModel
        from agent_memory.pydantic_ai import PydanticAIExtractor

        seen = []

        def respond(messages, info):
            prompts = [
                part.content for message in messages for part in message.parts
                if isinstance(part, UserPromptPart)
            ]
            seen.extend(json.loads(prompts[-1]))
            proposal = RememberProposal(changes=[profile(sources=[2])])
            return ModelResponse(parts=[ToolCallPart(
                info.output_tools[0].name, {"proposal": proposal.model_dump()}
            )])

        extractor = PydanticAIExtractor(FunctionModel(respond))
        result = await retain(self.client, extractor, [message(1), message(2)], max_messages=1)
        self.assertEqual([row["id"] for row in seen], [2])
        self.assertEqual(result.state.entries[0].payload.sources, [2])

        def ignore(messages, info):
            return ModelResponse(parts=[ToolCallPart(
                info.output_tools[0].name, {"proposal": IgnoreProposal().model_dump()}
            )])

        ignored = await retain(self.client, PydanticAIExtractor(FunctionModel(ignore)), [message(1)])
        self.assertIsNone(ignored)
        self.assertEqual(await self.client.validate(), result)

    async def test_agent_tool_authority_and_source_window(self):
        from pydantic_ai import Agent
        from pydantic_ai.messages import ModelResponse, RetryPromptPart, TextPart, ToolCallPart, ToolReturnPart
        from pydantic_ai.models.function import FunctionModel
        from agent_memory.pydantic_ai import MemoryDependencies, create_memory_toolset

        for tool, args, deps in [
            ("memory_remember", {"proposal": RememberProposal(changes=[profile()]).model_dump()},
             MemoryDependencies(self.client)),
            ("memory_remember", {"proposal": RememberProposal(changes=[profile(sources=[2])]).model_dump()},
             MemoryDependencies(self.client, frozenset({1}), allow_remember=True)),
            ("memory_forget", {"keys": [{"type": "profile", "subject": 1, "predicate": 2}]},
             MemoryDependencies(self.client)),
        ]:
            with self.subTest(tool=tool, deps=deps):
                retries = []

                def respond(messages, info):
                    for message in messages:
                        for part in message.parts:
                            if isinstance(part, (RetryPromptPart, ToolReturnPart)):
                                retries.append(part.content)
                                return ModelResponse(parts=[TextPart("Rejected.")])
                    return ModelResponse(parts=[ToolCallPart(tool, args)])

                agent = Agent(FunctionModel(respond), deps_type=MemoryDependencies,
                              toolsets=[create_memory_toolset()])
                result = await agent.run("Try the memory tool.", deps=deps)
                self.assertEqual(result.output, "Rejected.")
                self.assertEqual(len(retries), 1)
                self.assertEqual((await self.client.validate()).revision, 0)
