"""Run directly with Python 3.11+: deterministic isolated tests, not Windows proof."""
from contextlib import contextmanager
from dataclasses import replace
from hashlib import sha256
import unittest

from fixtures.generation_transaction_coordinator import (
    Artifact, Decision, ExactWorker, Generation, HOLD, MANAGED, Mode, Phase,
    Transaction, install, recover,
)

MODEL = "core_runtime/engine/aurorafox-core.gguf"
PROFILE = "profile/chat.sqlite"
UNINSTALLER = "unins000.exe"


def payload(version):
    return {path: f"{version}:{path}".encode() for path in sorted(MANAGED)}


def manifest(version):
    return Generation(
        f"fixture-generation-{version}",
        (1, 5, 0, version),
        tuple(Artifact(k, len(v), sha256(v).hexdigest()) for k, v in payload(version).items()),
    )


OLD, NEW = manifest(5), manifest(9)  # Verify direct-to-latest, not 5 → 6 → 7 → 8.
NORMAL_OLD, NORMAL_NEW = Decision(Mode.NORMAL, OLD), Decision(Mode.NORMAL, NEW)


class PowerCut(Exception):
    pass


class FakePorts:
    """Models durable/atomic outcomes, not NTFS/runtime. No product file writes."""

    def __init__(self):
        self.pointer = OLD
        self.record = None
        self.record_trusted = True
        self.pointer_trusted = True
        self.fixture_catalog = {NEW: payload(9)}
        self.generations = {OLD: payload(5)}
        self.protected = {MODEL: b"original-model", PROFILE: b"original-profile", UNINSTALLER: b"unaltered"}
        self.original = self.protected.copy()
        self.process = None
        self.verified_worker = None
        self.active_receipt = None
        self.held = False
        self.after = None
        self.failure = None
        self.events = []
        self.eager_reentry = None

    @contextmanager
    def lease(self):
        if self.held:
            yield False
            return
        self.held = True
        try:
            yield True
        finally:
            self.held = False

    def _owned(self):
        assert self.held, "no read or mutation outside transaction lease"

    def _step(self, name):
        self._owned()
        self.events.append(name)
        if self.after == name:
            raise PowerCut(name)

    def current(self):
        self._owned()
        return self.pointer if self.pointer_trusted else None

    def journal(self):
        self._owned()
        return self.record_trusted, self.record

    def authorize(self, previous, target):
        self._owned()
        if target not in self.fixture_catalog or self.failure == "unsigned-target":
            return None
        return Transaction("test-fixture-epoch-1", previous, target)

    def verify_complete(self, generation):
        self._owned()
        files = self.generations.get(generation)
        return (
            files is not None
            and set(files) == {f.path for f in generation.files}
            and all(len(files[f.path]) == f.length and sha256(files[f.path]).hexdigest() == f.sha256
                    for f in generation.files)
        )

    def save_prepared(self, record):
        self._owned()
        assert self.record is None and self.pointer == record.previous
        self.record = record
        self._step("prepared")

    def stage(self, record):
        self._owned()
        assert self.record == record and self.pointer == record.previous
        assert record.target not in self.generations
        stage = {}
        self.generations[record.target] = stage
        for i, (path, data) in enumerate(self.fixture_catalog[record.target].items()):
            assert path in MANAGED
            if self.failure != "incomplete" or i == 0:
                stage[path] = data
            self._step(f"stage-{i}")
        self._step("stage-sealed")

    def start_trial(self, record):
        self._owned()
        assert self.record == record and self.pointer == record.previous
        assert self.verify_complete(record.target)
        if self.failure == "no-worker":
            return None
        self.process = ExactWorker(100, 200, "fixture-volume:42")
        self.verified_worker = self.process
        self.active_receipt = (record.identity, record.target, self.verified_worker)
        self._step("trial-issued")
        if self.eager_reentry is not None:
            self.eager_reentry.append(recover(self))
        return self.process

    def attest_ready(self, record, worker):
        self._owned()
        assert self.record == record and self.pointer == record.previous
        if self.failure == "fake-receipt":
            self.active_receipt = (record.identity, record.target, replace(worker, birth=worker.birth + 1))
        if self.failure == "replayed-receipt":
            self.active_receipt = ("expired-epoch", record.target, worker)
        if self.active_receipt != (record.identity, record.target, worker) or worker != self.verified_worker:
            return None
        self.record = replace(record, phase=Phase.READY)
        if self.failure == "tamper-before-final-verify":
            self.generations[record.target]["AuroraFox.exe"] = b"changed"
        self._step("receipt-verified-ready")
        return self.record

    def reverify_for_publish(self, ready, worker):
        self._owned()
        if self.failure == "identity-changed":
            self.process = replace(worker, birth=worker.birth + 1)
        self._step("final-reverify")
        return (
            self.record == ready and self.pointer == ready.previous
            and worker == self.process == self.verified_worker
            and self.active_receipt == (ready.identity, ready.target, worker)
        )

    def compare_and_swap(self, expected, ready):
        self._owned()
        assert self.record == ready and self.pointer == expected
        if self.failure == "cas-denied":
            return False
        assert self.verify_complete(ready.target) and self.process == self.verified_worker
        self.pointer = ready.target
        self._step("pointer-committed")
        return True

    def fence_trial(self, record):
        self._owned()
        assert self.record == record
        if self.failure == "can't-fence":
            return False
        # Fencing is by durable transaction identity and exact retained worker
        # handle in a real adapter. The mock models that authority, not OS APIs.
        self.process = None
        self._step("fenced")
        return True

    def clear_journal(self, expected):
        self._owned()
        assert expected == self.record and self.process is None
        self.record = None
        self._step("journal-cleared")


class Tests(unittest.TestCase):
    def protected(self, ports):
        self.assertEqual(ports.protected, ports.original)

    def test_complete_ordered_commit_and_competitor(self):
        p = FakePorts()
        p.eager_reentry = []
        self.assertEqual(recover(p), NORMAL_OLD)
        self.assertEqual(install(p, NEW), NORMAL_NEW)
        self.assertEqual(
            p.events, ["prepared", "stage-0", "stage-1", "stage-2", "stage-sealed", "trial-issued",
                       "receipt-verified-ready", "final-reverify", "pointer-committed", "fenced", "journal-cleared"]
        )
        self.assertEqual(p.eager_reentry, [HOLD])
        self.assertEqual(recover(p), NORMAL_NEW)
        self.assertIsNone(p.process)
        self.protected(p)

    def test_crash_after_each_write_or_worker_boundary(self):
        before = ["prepared", "stage-0", "stage-1", "stage-2", "stage-sealed", "trial-issued",
                  "receipt-verified-ready", "final-reverify"]
        after = ["pointer-committed", "fenced", "journal-cleared"]
        for moment in before + after:
            with self.subTest(moment=moment):
                p = FakePorts()
                p.after = moment
                with self.assertRaises(PowerCut):
                    install(p, NEW)
                self.assertEqual(p.pointer, OLD if moment in before else NEW)
                p.after = None
                settled = NORMAL_OLD if moment in before else NORMAL_NEW
                self.assertEqual(recover(p), settled)
                self.assertEqual(recover(p), settled)
                self.assertIsNone(p.process)
                self.assertIsNone(p.record)
                self.assertEqual(p.events.count("pointer-committed"), int(moment in after))
                self.protected(p)

    def test_recovery_itself_can_lose_power(self):
        for first in ("trial-issued", "pointer-committed"):
            for second in ("fenced", "journal-cleared"):
                with self.subTest(first=first, second=second):
                    p = FakePorts()
                    p.after = first
                    with self.assertRaises(PowerCut):
                        install(p, NEW)
                    p.after = second
                    with self.assertRaises(PowerCut):
                        recover(p)
                    p.after = None
                    self.assertEqual(recover(p), NORMAL_OLD if first == "trial-issued" else NORMAL_NEW)
                    self.assertIsNone(p.process)
                    self.protected(p)

    def test_denials_are_never_candidate_normal(self):
        for fault in ("unsigned-target", "incomplete", "no-worker", "fake-receipt", "replayed-receipt",
                      "tamper-before-final-verify", "identity-changed", "cas-denied"):
            with self.subTest(fault=fault):
                p = FakePorts()
                p.failure = fault
                self.assertEqual(install(p, NEW), HOLD)
                self.assertEqual(p.pointer, OLD)
                self.assertIsNone(p.process)
                self.assertEqual(recover(p), NORMAL_OLD)
                self.assertNotIn("pointer-committed", p.events)
                self.protected(p)

    def test_failed_fence_blocks_normal_on_both_sides_of_cas(self):
        for status in ("trial-issued", "pointer-committed"):
            p = FakePorts()
            p.after = status
            with self.assertRaises(PowerCut):
                install(p, NEW)
            p.after = None
            p.failure = "can't-fence"
            self.assertEqual(recover(p), HOLD)
            self.assertIsNotNone(p.record)
            p.failure = None
            self.assertEqual(recover(p), NORMAL_OLD if status == "trial-issued" else NORMAL_NEW)
            self.protected(p)

    def test_corrupt_or_unexpected_recovery_not_promoted_or_rolled_back(self):
        for fault in ("unsigned-journal", "unsigned-pointer", "unexpected-pointer", "corrupt-active"):
            p = FakePorts()
            p.after = "pointer-committed"
            with self.assertRaises(PowerCut):
                install(p, NEW)
            p.after = None
            if fault == "unsigned-journal":
                p.record_trusted = False
            elif fault == "unsigned-pointer":
                p.pointer_trusted = False
            elif fault == "unexpected-pointer":
                p.pointer = manifest(6)
                p.generations[p.pointer] = payload(6)
            else:
                p.generations[NEW]["AuroraFox.exe"] = b"corrupt"
            self.assertEqual(recover(p), HOLD)
            self.assertIsNotNone(p.record)
            self.protected(p)

    def test_scope_and_lock_rejection(self):
        for target in [OLD, replace(NEW, files=NEW.files[:-1]),
                       replace(NEW, files=NEW.files + (Artifact(MODEL, 1, "b" * 64),)),
                       replace(NEW, files=(NEW.files[0], NEW.files[0], NEW.files[2]))]:
            p = FakePorts()
            self.assertEqual(install(p, target), HOLD)
            self.assertEqual(p.events, [])
            self.protected(p)
        p = FakePorts()
        with p.lease() as owned:
            self.assertTrue(owned)
            self.assertEqual(install(p, NEW), HOLD)
            self.assertEqual(recover(p), HOLD)
        self.assertEqual(p.events, [])


if __name__ == "__main__":
    result = unittest.TextTestRunner(verbosity=2).run(unittest.defaultTestLoader.loadTestsFromTestCase(Tests))
    if result.wasSuccessful():
        print("TRENVOQ_WINDOWS_GENERATION_TRANSACTION_FIXTURE_OK crash_points=11 recovery_interruptions=4 native=false app=false")
    raise SystemExit(0 if result.wasSuccessful() else 1)
