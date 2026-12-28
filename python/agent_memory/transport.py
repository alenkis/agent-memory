"""One asynchronous subprocess per request."""
import asyncio
import json
import os
from collections.abc import Sequence

from pydantic import ValidationError

from .models import Error, ErrorResponse, Request, RESPONSE_ADAPTER, Result


class TransportError(RuntimeError):
    pass


class EngineError(RuntimeError):
    def __init__(self, error: Error):
        self.error = error
        super().__init__(error.model_dump_json())


def strict_json(data: bytes) -> object:
    def unique_pairs(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"duplicate JSON field: {key}")
            result[key] = value
        return result

    def invalid_constant(value):
        raise ValueError(f"invalid JSON constant: {value}")

    return json.loads(data.decode("utf-8"), object_pairs_hook=unique_pairs,
                      parse_constant=invalid_constant)


class AsyncCliTransport:
    def __init__(self, executable: str | os.PathLike | Sequence[str] = "memory-cli",
                 *, timeout: float = 30):
        if timeout <= 0:
            raise ValueError("timeout must be positive")
        self.command = ((os.fspath(executable),) if isinstance(executable, (str, os.PathLike))
                        else tuple(executable))
        if not self.command:
            raise ValueError("CLI command must not be empty")
        self.timeout = timeout

    async def execute(self, request: Request) -> Result:
        data = request.model_dump_json().encode("utf-8")
        try:
            process = await asyncio.create_subprocess_exec(
                *self.command, stdin=asyncio.subprocess.PIPE,
                stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
            )
        except OSError as exc:
            raise TransportError(f"could not start memory CLI: {exc}") from exc

        communication = asyncio.create_task(process.communicate(data))
        try:
            stdout, stderr = await asyncio.wait_for(asyncio.shield(communication), self.timeout)
        except (TimeoutError, asyncio.CancelledError) as exc:
            if process.returncode is None:
                try:
                    process.kill()
                except ProcessLookupError:
                    pass
            await communication
            if isinstance(exc, asyncio.CancelledError):
                raise
            raise TransportError("memory CLI timed out") from exc

        if process.returncode != 0:
            raise TransportError(
                f"memory CLI exited with status {process.returncode}: "
                f"{stderr.decode('utf-8', errors='replace').strip()}"
            )
        try:
            response = RESPONSE_ADAPTER.validate_python(strict_json(stdout))
        except (ValueError, ValidationError) as exc:
            raise TransportError("invalid memory CLI response") from exc
        if isinstance(response, ErrorResponse):
            raise EngineError(response.error)
        return response.result
