"""Offline regression: these fixtures never connect to a real bridge."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from api.learning_sync import LearningSynchronizer


class FakeBridge:
    def __init__(self):
        self.items = []

    def learn(self, payload):
        self.items.append(payload)
        return {"ok": True}


class LearningConsentTest(unittest.TestCase):
    def test_strict_true_and_replayed_old_rows(self):
        with TemporaryDirectory() as root:
            bridge = FakeBridge()
            sync = LearningSynchronizer(Path(root), bridge)
            for old_count, value in enumerate((False, None, "false", "true", 1, ["yes"], {"yes": True})):
                payload = {"metadata": {"share_for_learning": value}, "content": "PRIVATE FIXTURE"}
                denied = sync.record("api_interaction", payload)
                self.assertTrue(denied["skipped_private"])
                self.assertEqual(old_count, sync.status()["pending"])
                # Emulate an event persisted by the older permissive client.
                sync.store.append("api_interaction", payload)
            result = sync.flush()
            self.assertTrue(result["ok"])
            self.assertEqual(7, result["skipped_private"])
            self.assertEqual(0, result["synced"])
            self.assertEqual([], bridge.items)
            self.assertEqual(0, sync.status()["pending"])
            approved = {"metadata": {"share_for_learning": True}, "content": "PUBLIC FIXTURE"}
            self.assertTrue(sync.record("api_interaction", approved)["synced"])
            self.assertEqual([approved], bridge.items)


if __name__ == "__main__":
    unittest.main()
