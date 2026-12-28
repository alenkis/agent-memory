"""Application snapshot persistence with optimistic revision checks."""
import asyncio
import os
import tempfile
import threading
from pathlib import Path
from typing import Protocol

from pydantic import TypeAdapter

from .models import NonNegative, Snapshot, UInt32, WireModel
from .transport import strict_json


class VersionedSnapshot(WireModel):
    revision: NonNegative
    state: Snapshot


class StorageError(RuntimeError):
    pass


class StaleSnapshotError(StorageError):
    def __init__(self, expected: int, actual: int):
        self.expected = expected
        self.actual = actual
        super().__init__(f"stale snapshot revision {expected}; current revision is {actual}")


class SnapshotStorage(Protocol):
    async def load(self, scope: int) -> VersionedSnapshot: ...

    async def commit(self, scope: int, expected_revision: int,
                     state: Snapshot) -> VersionedSnapshot: ...


# Shared by all instances in this process, including separate asyncio loops.
_FILE_LOCK = threading.RLock()
_SCOPE = TypeAdapter(UInt32)
_REVISION = TypeAdapter(NonNegative)


class JsonFileSnapshotStorage:
    """Single-process demo storage. Database adapters should provide transactional CAS."""

    def __init__(self, directory: str | Path):
        self.directory = Path(directory)

    def _path(self, scope: int) -> Path:
        _SCOPE.validate_python(scope, strict=True)
        return self.directory / f"scope-{scope}.json"

    def _load(self, scope: int) -> VersionedSnapshot:
        path = self._path(scope)
        try:
            raw = path.read_bytes()
        except FileNotFoundError:
            return VersionedSnapshot(revision=0, state=Snapshot(scope=scope, entries=[]))
        except OSError as exc:
            raise StorageError(f"could not read {path}") from exc
        try:
            snapshot = VersionedSnapshot.model_validate(strict_json(raw))
        except ValueError as exc:
            raise StorageError(f"invalid stored snapshot at {path}") from exc
        if snapshot.state.scope != scope:
            raise StorageError("stored snapshot scope mismatch")
        return snapshot

    def _commit(self, scope: int, expected_revision: int, state: Snapshot) -> VersionedSnapshot:
        path = self._path(scope)
        _REVISION.validate_python(expected_revision, strict=True)
        if state.scope != scope:
            raise StorageError("commit scope mismatch")
        with _FILE_LOCK:
            current = self._load(scope)
            if current.revision != expected_revision:
                raise StaleSnapshotError(expected_revision, current.revision)
            result = VersionedSnapshot(revision=current.revision + 1, state=state)
            temporary = None
            try:
                self.directory.mkdir(parents=True, exist_ok=True)
                with tempfile.NamedTemporaryFile(dir=self.directory, delete=False) as stream:
                    temporary = Path(stream.name)
                    stream.write(result.model_dump_json().encode("utf-8"))
                    stream.flush()
                    os.fsync(stream.fileno())
                os.replace(temporary, path)
            except OSError as exc:
                raise StorageError(f"could not commit snapshot at {path}") from exc
            finally:
                if temporary is not None:
                    temporary.unlink(missing_ok=True)
            return result

    async def load(self, scope: int) -> VersionedSnapshot:
        return await asyncio.to_thread(self._load, scope)

    async def commit(self, scope: int, expected_revision: int,
                     state: Snapshot) -> VersionedSnapshot:
        # Once a commit starts, let the atomic replacement complete before
        # propagating cancellation. A cancelled caller can reload the revision.
        operation = asyncio.create_task(asyncio.to_thread(
            self._commit, scope, expected_revision, state.model_copy(deep=True)
        ))
        try:
            return await asyncio.shield(operation)
        except asyncio.CancelledError:
            await operation
            raise
