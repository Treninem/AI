"""Standard-library fixture of the exact shipped ASGI lifecycle code."""
import ast
import asyncio
from pathlib import Path
import time
import unittest


def _load_supervisor():
    service = Path(__file__).resolve().parents[1] / "file_intelligence" / "file_service.py"
    source = ast.parse(service.read_text(encoding="utf-8"))
    lifecycle = [node for node in source.body if isinstance(node, ast.ClassDef)
                 and node.name == "FileServiceIdleSupervisor"]
    namespace = {"time": time}
    exec(compile(ast.Module(body=lifecycle, type_ignores=[]), str(service), "exec"), namespace)
    return namespace["FileServiceIdleSupervisor"]


class FileRuntimeIdleSupervisorSmoke(unittest.IsolatedAsyncioTestCase):
    async def test_twenty_minutes_without_work_health_ignored_active_analysis_protected(self):
        ticks = {"now": 0.0}
        work_seen = asyncio.Event()
        release_work = asyncio.Event()

        async def handler(scope, receive, send):
            if scope["path"] == "/analyze":
                work_seen.set()
                await release_work.wait()

        supervisor = _load_supervisor()(handler, 1200, lambda: ticks["now"])
        ticks["now"] = 1199.9
        await supervisor({"type": "http", "path": "/health"}, None, None)
        self.assertFalse(supervisor.expired())
        ticks["now"] = 1200.0
        self.assertTrue(supervisor.expired())
        running = asyncio.create_task(supervisor({"type": "http", "path": "/analyze"}, None, None))
        await work_seen.wait()
        ticks["now"] += 7200.0
        self.assertFalse(supervisor.expired(), "analyzer must remain alive while work is running")
        release_work.set()
        await running
        ticks["now"] += 1199.9
        self.assertFalse(supervisor.expired())
        ticks["now"] += 0.2
        self.assertTrue(supervisor.expired())


if __name__ == "__main__":
    unittest.main()
