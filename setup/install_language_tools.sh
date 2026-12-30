#!/usr/bin/env bash
set -euo pipefail

section() {
    printf '\033[1;34m==> %s...\033[0m\n' "$1"
}

printf '\033[1;32m:: Starting language tool installation\033[0m\n'

section 'Installing Python user packages'
python -m pip install --user --break-system-packages --upgrade pdbpp

section 'Installing Python language tools'
for tool in \
    nbdime \
    prek \
    ruff \
    'sqlfluff[rs]' \
    ty \
    git+https://github.com/will8211/unimatrix \
    uv-upx \
    yamllint; do
    uv tool install --force "$tool"
done
# Use Python 3.14 while marimo's native dependencies lack Python 3.15 wheels
uv tool install --force --python 3.14 --with ruff --with ty 'marimo[lsp]'
uv tool install --force --with 'psycopg[binary]' pgcli
# postgres-mcp breaks with mcp 2.x, and on Python 3.14 pglast builds from source
uv tool install --force --python 3.13 --with 'mcp<2' postgres-mcp
uv tool install --force --with-executables-from jupyter-core --with jupyter,numpy,pandas,matplotlib,jupyter-ruff jupyterlab
uv tool install --force --with numpy,pandas,matplotlib,kitcat --with git+https://github.com/petobens/ipython-ctrlr-fzf@ui ipython

section 'Installing Node language tools'
npm config set prefix "$HOME/.npm-global"
npm_packages=(
    @agentclientprotocol/claude-agent-acp
    @agentclientprotocol/codex-acp
    @googleworkspace/gwscli
    @playwright/cli
    oxfmt
    oxlint
)
npm install --global "${npm_packages[@]}"
npm list --global --depth=0 "${npm_packages[@]}"
"$HOME/.npm-global/bin/playwright-cli" install-browser chromium

section 'Configuring Rust toolchain'
rustup default stable
