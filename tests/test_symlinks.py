"""Check installation and reinstallation in a disposable home directory."""

import os
import subprocess
from pathlib import Path


def test_symlinks(tmp_path: Path) -> None:
    """Preserve existing files once and leave working links after a second run."""
    repo = Path(__file__).resolve().parents[1]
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
