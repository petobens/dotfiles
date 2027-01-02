# Dotfiles

Arch Linux desktop configuration for Hyprland on Wayland.

## Repository layout

- `bin/` contains personal command-line scripts.
- `config/` holds application settings, with dotfiles in `config/home/`,
  Python tools in `config/python/` and lint rules in `config/linters/`.
- `docs/` covers installation, verification and recovery.
- `hypr/` contains Hyprland settings and desktop helpers.
- `nvim/` contains the Neovim configuration.
- `setup/` contains package lists, installation and recovery scripts, udev
  rules and the disposable QEMU environment in `setup/vm/`. Update
  `setup/symlinks.sh` when moving files it links into the home directory.
- `tests/` mirrors the top-level directories under test. Put script tests in
  `tests/bin/`, Neovim tests in `tests/nvim/` and setup tests in `tests/setup/`.
- `typst/packages/local/` contains local Typst packages and templates.

## General rules

- Work directly on `master` unless explicitly asked to create a branch.
- Commit or push only with explicit permission for that change and action.
- Prefer editing existing files over creating new ones.

### Testing

- Add or update persistent tests in `tests/` only for recurring workflows,
  nontrivial behavior or regressions worth guarding against.
- For bugs, reproduce the failure and verify the fix. Use temporary checks
  when a permanent test would offer little value.
- Skip tests for cosmetic changes, simple settings and straightforward mappings.
- Run the relevant tests from the repository root after changes.
  - For session titles, pruning, clipboard history or symlink installation,
    run `uvx pytest tests`.
    If the sandbox makes uv's directories read-only, run:

    ```bash
    tmp=$(mktemp -d) &&
        UV_CACHE_DIR="$tmp/uv" UV_TOOL_DIR="$tmp/uvtools" uvx pytest tests
    ```

  - For focus-loss autosave, run `nvim --clean -l tests/nvim/autosave.lua`.
  - For selections, Telescope actions, Typst forward search or runner output, run
    `nvim --clean -l tests/nvim/actions.lua`.
  - Run `nvim --clean -l tests/nvim/codecompanion.lua` for review loops, ACP
    session restoration and the session, open chat and worktree pickers.
    The suite uses installed plugins and Markdown parsers with simulated agent
    replies.

### Linting and formatting

- For Python, use `ruff format <file>`, `ruff check --fix <file>` and
  `ty check`.
  The local `ty.toml` allows missing application imports in selected configs.
  No repository virtual environment is needed. To check against installed
  dependencies, use the application's environment, for example
  `ty check --python ~/.local/share/uv/tools/ipython config/python/ipython*.py`.
- For Bash, run `shfmt -w -i 4 -ci -sr <file>` and `shellcheck <file>`.
- For Fish, run `fish_indent -w <file>` and `fish --no-execute <file>`.

Run StyLua and Luacheck on every changed Lua file, including tests.

```bash
stylua --config-path config/linters/stylua.toml <file>
luacheck --config config/linters/luacheckrc -- <file>
```

Luacheck already recognizes `vim`. Omit `--globals vim` to avoid treating
file paths as global names.

## Neovim (`nvim/`)

Ignore `nvim/cache/` entirely unless explicitly asked to inspect it.

### References

Consult the installed docs and sources for API and plugin questions.

- Neovim Lua API: `/usr/share/nvim/runtime/doc/lua.txt`
- Neovim C API: `/usr/share/nvim/runtime/doc/api.txt`
- Plugin sources (vim.pack): `~/.local/share/nvim/site/pack/core/opt/`

### Headless validation

For isolated Neovim API probes, use `nvim --clean --headless`. When loading the
real configuration, run from a temporary directory and redirect writable state
and cache paths:

```bash
test_dir=$(mktemp -d)
(
    cd "$test_dir"
    XDG_STATE_HOME="$test_dir/state" \
    XDG_CACHE_HOME="$test_dir/cache" \
        timeout 120 nvim --headless -c 'set shadafile=NONE' <commands>
)
```

For ordinary integration checks, keep `XDG_DATA_HOME` unchanged so Neovim finds
installed plugins. Disable ShaDa because it writes to `~/.config/nvim/cache`.
Do not request broader permissions just to write logs or caches.

### Code conventions

- Prefer Neovim's Lua APIs. Use `vim.fn` only when a Lua equivalent is
  unavailable or significantly more complex.
- Use function-style Ex commands such as `vim.cmd.sleep('3m')`.
- Give keymaps and autocommands a short, meaningful `desc`. For `<Leader>`
  mappings and LuaSnip descriptions, bracket mnemonic letters and preserve
  Vim or plugin terminology when it explains the mapping. Skip brackets for
  symbol-only snippet triggers.
- Pass command functions directly for single-command mappings.

  ```lua
  vim.keymap.set('n', '<Leader>sp', vim.cmd.split, {
      desc = '[Sp]lit horizontally',
  })
  ```
