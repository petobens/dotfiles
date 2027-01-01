"""Protect prompts sent while Claude is working."""

import json
import runpy
from pathlib import Path

titler = runpy.run_path(str(Path(__file__).parents[2] / "bin/ai_session_title"))


def test_queued_prompts(tmp_path: Path) -> None:
    """Read the user's queued prompts but skip subagent reports."""
    queued = {
        "type": "queued_command",
        "commandMode": "prompt",
        "prompt": [{"type": "text", "text": "Use tabs instead"}],
    }
    report = queued | {"prompt": "Subagent report", "isMeta": True}
    records = [
        {"type": "user", "message": {"content": "Format the file"}},
        {"type": "attachment", "attachment": queued},
        {"type": "attachment", "attachment": report},
    ]
    path = tmp_path / "session.jsonl"
    path.write_text("\n".join(map(json.dumps, records)))
    assert titler["extract_claude"](path) == [
        ("User", "Format the file"),
        ("User", "Use tabs instead"),
    ]
