"""Standard-library fixture of the shipped voice ASGI middleware."""
import ast
import asyncio
from pathlib import Path
import time
import unittest


def _load_supervisor():
    service = Path(__file__).resolve().parents[1] / "voice" / "python" / "aurora_voice_server.py"
    source = ast.parse(service.read_text(encoding="utf-8"))
    lifecycle = [node for node in source.body if (
        isinstance(node, ast.ClassDef) and node.name == "DesktopVoiceIdleSupervisor"
        or isinstance(node, ast.Assign) and any(
            isinstance(t, ast.Name) and t.id == "DESKTOP_IDLE_SECONDS" for t in node.targets)
    )]
    namespace = {"time": time}
    exec(compile(ast.Module(body=lifecycle, type_ignores=[]), str(service), "exec"), namespace)
    return namespace["DesktopVoiceIdleSupervisor"]


class VoiceIdleSupervisorSmoke(unittest.IsolatedAsyncioTestCase):
    async def test_real_work_protects_sidecar_health_does_not_keep_it_alive(self):
        ticks = {"now": 0.0}
        protected = {"capture_or_playback": False}
        work_seen = asyncio.Event()
        release_work = asyncio.Event()

        async def handler(scope, receive, send):
            if scope.get("path") in ("/say", "/stt_path"):
                work_seen.set()
                await release_work.wait()

        supervisor = _load_supervisor()(handler, lambda: protected["capture_or_playback"],
                                        clock=lambda: ticks["now"])
        ticks["now"] = 1199.9
        await supervisor({"type": "http", "path": "/health"}, None, None)
        ticks["now"] = 1200.0
        self.assertTrue(supervisor.expired(), "passive health cannot extend the idle deadline")
        for path in ("/say", "/stt_path"):
            work_seen.clear()
            release_work.clear()
            running = asyncio.create_task(supervisor({"type": "http", "path": path}, None, None))
            await work_seen.wait()
            ticks["now"] += 7200.0
            self.assertFalse(supervisor.expired(), path)
            release_work.set()
            await running
            ticks["now"] += 1199.9
            self.assertFalse(supervisor.expired())
            ticks["now"] += 0.2
            self.assertTrue(supervisor.expired())
        protected["capture_or_playback"] = True
        ticks["now"] += 7200.0
        self.assertFalse(supervisor.expired(), "capture/wake/playback pin defeated")
        protected["capture_or_playback"] = False
        ticks["now"] += 1200.0
        self.assertTrue(supervisor.expired(), "must release when the last voice pin goes away")


if __name__ == "__main__":
    unittest.main()
