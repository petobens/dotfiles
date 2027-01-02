#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
backup_root=${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-backup/$(date +%Y%m%d-%H%M%S-%N)

declare netrc="" personal_config ssh_config ssh_public

# shellcheck disable=SC1091
source "$repo/setup/load_personal.sh"

section() {
    printf '\033[1;34m==> %s...\033[0m\n' "$1"
}

symlink() {
    local source=$1 target=$2
    mkdir -p "$(dirname "$target")"
    # Preserve real files but replace existing symlinks
    if [[ -e $target && ! -L $target ]]; then
        local backup="$backup_root/${target#"$HOME"/}"
        mkdir -p "$(dirname "$backup")"
        mv "$target" "$backup"
        printf 'Backed up %s to %s\n' "$target" "$backup"
    fi
    if ! ln -sfn "$source" "$target"; then
        printf 'Failed to link %s -> %s\n' "$target" "$source" >&2
        return 1
    fi
    printf 'Linked %s -> %s\n' "$target" "$source"
}

symlink_if_exists() {
    local source=$1 target=$2
    if [[ -e $source ]]; then
        symlink "$source" "$target"
    else
        printf 'Skipped missing source: %s\n' "$source"
    fi
}

printf '\033[1;32m:: Starting dotfile symlinking\033[0m\n'

# Check optional credentials before moving any existing dotfiles
if [[ -r $personal_config ]]; then
    load_personal
    for file in "$netrc" "$ssh_config" "$ssh_public"; do
        if [[ -d $file ]]; then
            printf 'Expected a credential file, got a directory: %s\n' "$file" >&2
            exit 1
        fi
    done
fi

section 'Home-directory configuration'
symlink "$repo/bin" "$HOME/bin"
symlink "$repo/config/home/arararc.yaml" "$HOME/.arararc.yaml"
symlink "$repo/config/home/fdignore" "$HOME/.fdignore"
symlink "$repo/config/home/gitconfig" "$HOME/.gitconfig"
symlink "$repo/config/home/gitignore" "$HOME/.gitignore"
symlink "$repo/config/home/inputrc" "$HOME/.inputrc"
symlink "$repo/config/home/lesskey" "$HOME/.lesskey"
symlink "$repo/config/home/surfingkeysrc.js" "$HOME/.surfingkeysrc"

section 'Application configuration'
symlink "$repo/config/act/actrc" "$HOME/.config/act/actrc"
symlink "$repo/config/bat" "$HOME/.config/bat"
symlink "$repo/config/brave-flags.conf" "$HOME/.config/brave-flags.conf"
symlink "$repo/config/fish" "$HOME/.config/fish"
symlink "$repo/config/ghostty" "$HOME/.config/ghostty"
symlink "$repo/hypr" "$HOME/.config/hypr"
symlink "$repo/config/imv" "$HOME/.config/imv"
symlink "$repo/config/kitty" "$HOME/.config/kitty"
symlink "$repo/config/mako" "$HOME/.config/mako"
symlink "$repo/config/microsoft-edge-dev-flags.conf" "$HOME/.config/microsoft-edge-dev-flags.conf"
symlink "$repo/config/mpv" "$HOME/.config/mpv"
symlink "$repo/nvim" "$HOME/.config/nvim"
symlink "$repo/config/onedrive" "$HOME/.config/onedrive"
symlink "$repo/config/pgcli/config" "$HOME/.config/pgcli/config"
symlink "$repo/config/pipewire" "$HOME/.config/pipewire"
symlink "$repo/config/quickshell" "$HOME/.config/quickshell"
symlink "$repo/config/ripgrep" "$HOME/.config/ripgrep"
symlink "$repo/config/rofi" "$HOME/.config/rofi"
symlink "$repo/config/themes" "$HOME/.config/themes"
symlink "$repo/config/tmux" "$HOME/.config/tmux"
symlink "$repo/typst/packages/local" "$HOME/.local/share/typst/packages/local"
symlink "$repo/config/voxtype" "$HOME/.config/voxtype"
symlink "$repo/config/waybar" "$HOME/.config/waybar"
symlink "$repo/config/wireplumber" "$HOME/.config/wireplumber"
symlink "$repo/config/xkb" "$HOME/.config/xkb"
symlink "$repo/config/yazi" "$HOME/.config/yazi"
symlink "$repo/config/zathura" "$HOME/.config/zathura"

section 'Formatter and linter configuration'
symlink "$repo/config/linters/hadolint.yaml" "$HOME/.config/hadolint.yaml"
symlink "$repo/config/linters/luacheckrc" "$HOME/.config/.luacheckrc"
symlink "$repo/config/linters/oxfmtrc.json" "$HOME/.oxfmtrc.json"
symlink "$repo/config/linters/rumdl.toml" "$HOME/.config/rumdl/rumdl.toml"
symlink "$repo/config/linters/sqlfluff" "$HOME/.sqlfluff"
symlink "$repo/config/linters/stylua.toml" "$HOME/.config/stylua.toml"
symlink "$repo/config/linters/tombi.toml" "$HOME/.config/tombi/config.toml"
symlink "$repo/config/linters/yamllint.yaml" "$HOME/.config/yamllint/config"

section 'Python tooling'
symlink "$repo/config/python/ipython_config.py" "$HOME/.ipython/profile_default/ipython_config.py"
symlink "$repo/config/python/ipython_startup.py" "$HOME/.ipython/profile_default/startup/ipython_startup.py"
symlink "$repo/config/python/jupyterlab/jupyter-ruff/plugin.jupyterlab-settings" "$HOME/.jupyter/lab/user-settings/jupyter-ruff/plugin.jupyterlab-settings"
symlink "$repo/config/python/jupyterlab/@jupyterlab/apputils-extension/themes.jupyterlab-settings" "$HOME/.jupyter/lab/user-settings/@jupyterlab/apputils-extension/themes.jupyterlab-settings"
symlink "$repo/config/python/marimo" "$HOME/.config/marimo"
symlink "$repo/config/python/matplotlib" "$HOME/.config/matplotlib"
symlink "$repo/config/python/pdbrc" "$HOME/.pdbrc"
symlink "$repo/config/python/pdbrc.py" "$HOME/.pdbrc.py"
symlink "$repo/config/pip" "$HOME/.config/pip"
symlink "$repo/config/python/ruff" "$HOME/.config/ruff"

section 'Agent configuration'
# Ignore Claude's JSON key reordering while preserving setting changes in Git
git -C "$repo" config --local filter.claude-settings.clean 'jq --sort-keys --indent 2 .'
symlink "$repo/config/claude/settings.json" "$HOME/.claude/settings.json"
symlink "$repo/config/claude/statusline.sh" "$HOME/.claude/statusline.sh"
symlink "$repo/config/claude/themes" "$HOME/.claude/themes"
symlink "$repo/config/codex/config.toml" "$HOME/.codex/config.toml"
symlink "$repo/config/themes" "$HOME/.codex/themes"
symlink "$repo/config/playwright/cli.config.json" "$HOME/.playwright/cli.config.json"

user_units="$HOME/.config/systemd/user"
symlink "$repo/config/codex/codex-remote.service" "$user_units/codex-remote.service"
symlink "$user_units/codex-remote.service" "$user_units/graphical-session.target.wants/codex-remote.service"

user_rules="$repo/../ai-harness/rules/USER.md"
symlink_if_exists "$user_rules" "$HOME/.claude/CLAUDE.md"
symlink_if_exists "$user_rules" "$HOME/.codex/AGENTS.md"
skills_dir="$repo/../ai-harness/skills"
symlink_if_exists "$skills_dir" "$HOME/.agents/skills"
symlink_if_exists "$skills_dir" "$HOME/.claude/skills"

section 'Credential configuration'
install -d -m700 "$HOME/.gnupg"
symlink "$repo/config/gnupg/gpg-agent.conf" "$HOME/.gnupg/gpg-agent.conf"
symlink /usr/bin/gopass "$HOME/.local/bin/pass"
if [[ -n $netrc ]]; then
    symlink_if_exists "$netrc" "$HOME/.netrc.gpg"
    symlink_if_exists "$ssh_config" "$HOME/.ssh/config"
    symlink_if_exists "$ssh_public" "$HOME/.ssh/id_rsa.pub"
else
    printf 'Skipped missing personal configuration: %s\n' "$personal_config"
fi

printf 'Symlinked Wayland dotfiles from %s\n' "$repo"
[[ ! -d $backup_root ]] || printf 'Previous files: %s\n' "$backup_root"
