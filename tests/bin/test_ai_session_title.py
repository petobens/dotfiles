"""Protect session titles when transcripts grow or contain incomplete records."""

import json
import runpy
from pathlib import Path

titler = runpy.run_path(str(Path(__file__).parents[2] / "bin/ai_session_title"))


def test_long_session(tmp_path: Path) -> None:
    """Keep the final exchange even after thousands of tool and metadata records."""
    path = tmp_path / "rollout-long.jsonl"
    records = [
        None,
        {"type": "session_meta", "payload": 42},
        {"type": "session_meta", "payload": {"id": "long"}},
    ]
    records.extend({} for _ in range(2000))
    message = {
        "type": "message",
        "role": "user",
        "content": [{"type": "input_text", "text": text} for text in (1, "Ship it")],
    }
    records.append({"type": "response_item", "payload": message})
    path.write_text("\n".join(map(json.dumps, records)))
    assert titler["codex_id"](path) == "long"
    assert titler["extract_codex"](path) == [("User", "Ship it")]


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
