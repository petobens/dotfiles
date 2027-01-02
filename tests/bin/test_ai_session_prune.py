"""Protect conversation history when a client changes its transcript format."""

import json
import runpy
from pathlib import Path
from unittest.mock import patch

pruner = runpy.run_path(str(Path(__file__).parents[2] / "bin/ai_session_prune"))


def test_linked_project(tmp_path: Path) -> None:
    """Skip transcripts and artifacts outside the Claude project tree."""
    projects = tmp_path / "projects"
    projects.mkdir()
    external = tmp_path / "external"
    external.mkdir()
    (projects / "linked").symlink_to(external)
    (external / "session.jsonl").touch()
    (external / "00000000-0000-0000-0000-000000000000").mkdir()
    assert not list(pruner["claude_paths"](projects, "*.jsonl"))
    assert pruner["remove_session_dirs"](projects, True) == 0


def test_partial_session(tmp_path: Path) -> None:
    """Keep incomplete exchanges, including interrupted work after a reply."""
    path = tmp_path / "session.jsonl"
    check = pruner["small_single_exchange"]
    for provider in ("claude", "codex"):
        if provider == "claude":
            prompt = {"type": "user", "message": {"content": "hello"}}
            progress = {
                "type": "assistant",
                "message": {"content": "Checking", "stop_reason": "tool_use"},
            }
            interrupted = {
                "type": "user",
                "message": {"content": [{"type": "tool_result", "content": "ok"}]},
            }
            reply = {
                "type": "assistant",
                "message": {"content": "done", "stop_reason": "end_turn"},
            }
            unknown = {"type": "user", "message": {"content": [{"type": "new"}]}}
        else:
            prompt = {
                "type": "response_item",
                "payload": {
                    "type": "message",
                    "role": "user",
                    "content": [{"type": "input_text", "text": "hello"}],
                },
            }
            answer = {
                "type": "message",
                "role": "assistant",
                "content": [{"type": "output_text", "text": "ok"}],
            }
            progress = {
                "type": "response_item",
                "payload": dict(answer, phase="commentary"),
            }
            interrupted = {"type": "event_msg", "payload": {"type": "turn_aborted"}}
            reply = {
                "type": "response_item",
                "payload": dict(answer, phase="final_answer"),
            }
            unknown = {"type": "event_msg", "payload": {"type": "user_message"}}

        start, update, stop, end, other = (
            json.dumps(record).encode() + b"\n"
            for record in (prompt, progress, interrupted, reply, unknown)
        )
        assert not check(tmp_path, provider)
        for transcript in (start, start + update, start + update + stop):
            path.write_bytes(transcript)
            assert not check(path, provider)
        for transcript in (start + end, start + update + stop + end):
            path.write_bytes(transcript)
            assert check(path, provider)

        # A single review can be resumed by its implementer after a restart
        request = "Use `review-loop` as reviewer. Round 1.\nSession: `session-123`"
        for text in (request, request.replace("reviewer", "implementer")):
            path.write_bytes(start.replace(b'"hello"', json.dumps(text).encode()) + end)
            assert check(path, provider) == (text != request)

        for extra in (
            start,
            update,
            stop,
            other,
            b'{"type":"unknown"}\n',
            b'{"type":',
            b"\xff",
        ):
            path.write_bytes(start + end + extra)
            assert not check(path, provider)


def test_claude_attachments(tmp_path: Path) -> None:
    """Only known context attachments can be ignored between prompt and reply."""
    path = tmp_path / "session.jsonl"
    for attachment in (
        {"type": "environment"},
        {"type": "queued_command", "commandMode": "prompt", "prompt": "second"},
        {"type": "unknown"},
        {},
    ):
        records = [
            {"type": "user", "message": {"content": "first"}},
            {"type": "attachment", "attachment": attachment},
            {
                "type": "assistant",
                "message": {"content": "done", "stop_reason": "end_turn"},
            },
        ]
        path.write_text("\n".join(map(json.dumps, records)))
        assert pruner["small_single_exchange"](path, "claude") == (
            attachment.get("type") == "environment"
        )


def test_retention(tmp_path: Path) -> None:
    """Unknown sessions still expire under the independent age policy."""
    path = tmp_path / "session.jsonl"
    path.write_text('{"type":"unknown"}\n')
    modified = path.stat().st_mtime
    prune = pruner["prune"]
    for cutoff, count in ((modified - 1, 0), (modified + 1, 1)):
        assert prune("codex", [path], cutoff, modified + 2, True, False) == count
        assert path.exists()


def test_resumed_session(tmp_path: Path) -> None:
    """Keep a transcript replaced after the initial age check."""
    path = tmp_path / "session.jsonl"
    path.touch()
    modified = path.stat().st_mtime

    def resume(path: Path, _provider: str) -> bool:
        replacement = path.with_suffix(".new")
        replacement.write_text("new session data")
        replacement.replace(path)
        return True

    prune = pruner["prune"]
    with patch.dict(prune.__globals__, small_single_exchange=resume):
        assert prune("codex", [path], modified - 1, modified + 2, False, False) == 0
    assert path.read_text() == "new session data"
