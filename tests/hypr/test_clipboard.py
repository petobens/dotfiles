"""Exercise the clipboard watcher without accessing the desktop."""

import hashlib
import os
import subprocess
from pathlib import Path


def test_password_history(tmp_path: Path) -> None:
    """An older clipboard event can arrive after the password marker is set."""
    watcher = Path(__file__).resolve().parents[2] / "hypr/scripts/clipboard_store"
    cliphist = tmp_path / "cliphist"
    cliphist.write_text('#!/bin/sh\ncat >> "$XDG_RUNTIME_DIR/history"\n')
    cliphist.chmod(0o700)
    env = {"XDG_RUNTIME_DIR": tmp_path, "PATH": f"{tmp_path}:{os.environ['PATH']}"}
    marker = tmp_path / "cliphist-ignore"
    secret = b"sample"
    marker.write_text(f"1 {hashlib.sha256(secret).hexdigest()}\n")
    for state, data in (
        ("data", b"ordinary"),
        ("data", secret),
        ("sensitive", b"another secret"),
        ("clear", b""),
    ):
        subprocess.run(
            [watcher], input=data, env={**env, "CLIPBOARD_STATE": state}, check=True
        )
    assert (tmp_path / "history").read_bytes() == b"ordinary"
    assert marker.exists()
