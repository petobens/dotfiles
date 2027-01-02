"""Check installation and reinstallation in a disposable home directory."""

import json
import os
import subprocess
from pathlib import Path


def test_symlinks(tmp_path: Path) -> None:
    """Preserve existing files once and leave working links after a second run."""
    repo = Path(__file__).resolve().parents[2]
    home = tmp_path / "home"
    state = tmp_path / "state"
    nvim = home / ".config/nvim"
    nvim.mkdir(parents=True)
    (nvim / "init.lua").write_text("original")
    (home / ".gitconfig").write_text("# original")

    # The installer sets a local Git filter. Keep it out of the real checkout.
    git_dir = tmp_path / "git"
    env = {"HOME": home, "XDG_STATE_HOME": state, "PATH": os.environ["PATH"]}
    subprocess.run(["git", "init", "--bare", git_dir], env=env, check=True)
    for _ in range(2):
        subprocess.run(
            [repo / "setup/symlinks.sh"], env={**env, "GIT_DIR": git_dir}, check=True
        )
        assert nvim.resolve() == repo / "nvim"
        assert (home / ".gitconfig").resolve() == repo / "config/home/gitconfig"
        for link in home.rglob("*"):
            if link.is_symlink():
                assert link.exists(), link

    (backup,) = (state / "dotfiles-backup").iterdir()
    assert (backup / ".config/nvim/init.lua").read_text() == "original"
    assert (backup / ".gitconfig").read_text() == "# original"


def test_invalid_credentials(tmp_path: Path) -> None:
    """Reject invalid paths before replacing any existing configuration."""
    installer = Path(__file__).resolve().parents[2] / "setup/symlinks.sh"
    config = tmp_path / "personal.json"
    settings = {
        "gpg_private": "private",
        "gpg_public": "public",
        "ssh_config": "config",
        "ssh_private": "id_rsa",
        "ssh_public": "id_rsa.pub",
        "pass_repo": "remote",
        "repos": ["repo"],
    }
    (tmp_path / "OneDrive/keys").mkdir(parents=True)
    env = {
        "HOME": tmp_path,
        "PERSONAL_CONFIG": config,
        "PATH": os.environ["PATH"],
        "GIT_DIR": tmp_path / "git",
    }
    for path in ("", "../outside", "keys"):
        config.write_text(json.dumps({**settings, "netrc": path}))
        result = subprocess.run([installer], env=env, capture_output=True, check=False)
        assert result.returncode != 0
        assert not (tmp_path / "bin").is_symlink()
