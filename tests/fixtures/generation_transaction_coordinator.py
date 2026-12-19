"""Inactive transaction reference. Only dependency-injected disposable CI ports.

No filesystem/network/signing/process access. Native operations must remain
separately reviewed. Facts obtained from untrusted input are not valid ports.
"""
from dataclasses import dataclass
from enum import Enum, auto
from typing import ContextManager, Protocol

MANAGED = frozenset({"AuroraFox.exe", "api/install_api.ps1", "computer/install_computer.ps1"})


@dataclass(frozen=True)
class Artifact:
    path: str
    length: int
    sha256: str


@dataclass(frozen=True)
class Generation:
    key: str
    version: tuple[int, int, int, int]
    files: tuple[Artifact, ...]


@dataclass(frozen=True)
class ExactWorker:
    pid: int
    birth: int
    exe_file_id: str


class Phase(Enum):
    PREPARED = auto()
    READY = auto()


@dataclass(frozen=True)
class Transaction:
    identity: str
    previous: Generation
    target: Generation
    phase: Phase = Phase.PREPARED


class Mode(Enum):
    HOLD = auto()
    NORMAL = auto()


@dataclass(frozen=True)
class Decision:
    mode: Mode
    generation: Generation | None = None


HOLD = Decision(Mode.HOLD)


class Ports(Protocol):
    def lease(self) -> ContextManager[bool]: ...
    def current(self) -> Generation | None: ...
    def journal(self) -> tuple[bool, Transaction | None]: ...
    def authorize(self, previous: Generation, target: Generation) -> Transaction | None: ...
    def verify_complete(self, generation: Generation) -> bool: ...
    def save_prepared(self, record: Transaction) -> None: ...
    def stage(self, record: Transaction) -> None: ...
    def start_trial(self, record: Transaction) -> ExactWorker | None: ...
    def attest_ready(self, record: Transaction, worker: ExactWorker) -> Transaction | None: ...
    def reverify_for_publish(self, ready: Transaction, worker: ExactWorker) -> bool: ...
    def compare_and_swap(self, expected: Generation, ready: Transaction) -> bool: ...
    def fence_trial(self, record: Transaction) -> bool: ...
    def clear_journal(self, expected: Transaction) -> None: ...


def _closed(g: Generation) -> bool:
    names = {f.path for f in g.files}
    return (
        names == MANAGED
        and len(g.files) == len(MANAGED)
        and len(g.version) == 4
        and all(type(part) is int and part >= 0 for part in g.version)
        and all(
            0 < f.length <= 64 * 1024 * 1024
            and len(f.sha256) == 64
            and all(c in "0123456789abcdef" for c in f.sha256)
            for f in g.files
        )
    )


def _normal(generation: Generation | None) -> Decision:
    return HOLD if generation is None else Decision(Mode.NORMAL, generation)


def _abort_precommit(ports: Ports, planned: Transaction) -> Decision:
    # Never clear questionable ownership or a journal for a committed pointer.
    trusted, stored = ports.journal()
    if trusted and stored in (planned, Transaction(planned.identity, planned.previous, planned.target, Phase.READY)):
        if ports.current() == planned.previous and ports.fence_trial(stored):
            ports.clear_journal(stored)
    return HOLD


def install(ports: Ports, target: Generation) -> Decision:
    """A target is only an untrusted request until authorized under lease."""
    with ports.lease() as owner:
        if not owner:
            return HOLD
        trusted, journal = ports.journal()
        old = ports.current()
        if not trusted or journal is not None or old is None:
            return HOLD
        if not _closed(target) or target.key == old.key or target.version <= old.version:
            return HOLD
        if not ports.verify_complete(old):
            return HOLD
        planned = ports.authorize(old, target)
        if planned is None or planned.phase is not Phase.PREPARED or not planned.identity:
            return HOLD
        if planned.previous != old or planned.target != target:
            return HOLD

        # Persist an owned transaction before any stage or child can exist.
        ports.save_prepared(planned)
        ports.stage(planned)
        if not ports.verify_complete(target):
            return _abort_precommit(ports, planned)
        worker = ports.start_trial(planned)
        if worker is None:
            return _abort_precommit(ports, planned)
        # The port authenticates the receipt, binds exact process/image/epoch
        # and durably persists READY as one operation. Raw claims aren't accepted.
        ready = ports.attest_ready(planned, worker)
        if ready is None or ready != Transaction(planned.identity, old, target, Phase.READY):
            return _abort_precommit(ports, planned)
        if ports.journal() != (True, ready) or ports.current() != old:
            return HOLD
        if not ports.verify_complete(target) or not ports.reverify_for_publish(ready, worker):
            return _abort_precommit(ports, planned)
        # Atomic pointer switch is the only commitment boundary. The port
        # revalidates readiness authority and holds image/worker pins across CAS.
        if not ports.compare_and_swap(old, ready):
            return _abort_precommit(ports, planned)
        if ports.current() != target or not ports.verify_complete(target):
            return HOLD
        # No normal runtime while the probation owner remains live.
        if not ports.fence_trial(ready):
            return HOLD
        ports.clear_journal(ready)
        return _normal(target)


def recover(ports: Ports) -> Decision:
    """Resolve crashes without promoting an uncommitted candidate on restart."""
    with ports.lease() as owner:
        if not owner:
            return HOLD
        trusted, journal = ports.journal()
        current = ports.current()
        if not trusted or current is None or not ports.verify_complete(current):
            return HOLD
        if journal is None:
            # Port must authenticate a present committed pointer independently.
            return _normal(current)
        if journal.previous == journal.target or not journal.identity or not _closed(journal.target):
            return HOLD
        if current == journal.previous:
            # Pre-CAS crash: candidate remains uncommitted even with READY.
            # The fence handles a child issued before a crash-before-return.
            if not ports.fence_trial(journal):
                return HOLD
            ports.clear_journal(journal)
            return _normal(current)
        if current == journal.target and journal.phase is Phase.READY:
            # CAS already committed. Do not execute again or synthesize a receipt.
            if not ports.fence_trial(journal):
                return HOLD
            ports.clear_journal(journal)
            return _normal(current)
        return HOLD
