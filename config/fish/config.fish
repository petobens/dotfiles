# Environment
set -gx BROWSER "$HOME/.config/hypr/scripts/system_open"
set -gx EDITOR nvim
set -gx MANPAGER 'nvim +Man!'
set -gx PAGER less
set -gx RIPGREP_CONFIG_PATH "$HOME/.config/ripgrep/ripgreprc"
set -gx SHELLCHECK_OPTS '-e SC1090'
set -gx TERMINAL ghostty
set -gx VISUAL nvim
set -gx EZA_COLORS (string join : reset 'di=38;2;97;175;239' \
    'ex=38;2;224;108;117' 'ln=38;2;198;120;221' 'lp=38;2;198;120;221' \
    'or=38;2;36;39;46;48;2;198;120;221' 'pi=38;2;86;182;194' \
    'so=38;2;229;192;123' 'st=38;2;152;195;121')

# Keep aliases and interactive setup out of scripts and editor commands
status is-interactive; or return

# Shell behavior
function fish_should_add_to_history --description 'Filter low-value shell history entries'
    string match -qr '^\s' -- "$argv[1]"; and return 1
    set -l commandline (string trim -- "$argv[1]")
    test (string length -- "$commandline") -le 2; and return 1
    string match -qr '^(cd|fm|nvim|v|yazi)(\s|$)' -- "$commandline"; and return 1
    return 0
end

set -g fish_greeting
set -g fish_history main
set -g fish_transient_prompt 1
fish_config theme choose onedarkish
isatty stdin; and stty -ixon

# GPG passphrase prompts
isatty stdin; and set -gx GPG_TTY (tty)
if set -q TMUX TMUX_PANE
    # Let pinentry check the latest attachment even for long-running commands
    set -gx PINENTRY_USER_DATA "tmux:$TMUX_PANE:$TMUX"
else if set -q SSH_CONNECTION
    set -gx PINENTRY_USER_DATA curses
end

# Key bindings
set -g fish_vi_force_cursor 1
set -g fish_cursor_default block
set -g fish_cursor_insert line
set -g fish_cursor_replace_one underscore

function __set_vi_key_bindings
    set -g fish_key_bindings fish_vi_key_bindings
    bind -M default \ce edit_command_buffer
    bind -M default H beginning-of-line
    bind -M default j true
    bind -M default k true
    bind -M default L end-of-line
    bind -M default v true
end

function __toggle_key_bindings
    if test "$fish_key_bindings" = fish_vi_key_bindings
        set -g fish_key_bindings fish_default_key_bindings
        bind --erase -M default \ce H j k L v
        bind -M default \cw __toggle_key_bindings
    else
        __set_vi_key_bindings
    end
end

function __complete_or_accept_suggestion
    if not commandline --paging-mode; and commandline --showing-suggestion
        commandline -f accept-autosuggestion
    else
        commandline -f complete
    end
end

__set_vi_key_bindings
bind -M default tab __complete_or_accept_suggestion
bind -M insert tab __complete_or_accept_suggestion
bind -M default \cw __toggle_key_bindings
bind -M insert \ca beginning-of-line
bind -M insert \ce end-of-line
bind -M insert \cn history-search-forward
bind -M insert \cp history-search-backward
bind -M insert \cw __toggle_key_bindings
bind -M insert \cx backward-kill-line
bind -M insert \ex backward-kill-word
bind -M insert -m default jj repaint-mode

# Interactive tools
if type -q fzf
    fzf --fish | source
    source "$__fish_config_dir/fzf_workflows.fish"
end
if type -q zoxide
    zoxide init fish | source
end

# Completions
complete -c pass -w gopass

# Aliases
alias 2u 'cd ../..'
alias 3u 'cd ../../..'
alias 4u 'cd ../../../..'
alias c clear
alias cp 'cp -i'
alias df 'df -h'
alias diff 'diff -u --color'
alias dog bat
alias dq 'duckdb -c'
alias ds dust
alias ff fastfetch
alias fm yazi
alias h 'cd ~'
alias ht htop
if type -q unimatrix
    alias iamneo 'unimatrix -s 90'
end
if type -q eza
    alias ls 'eza -F --color=auto --icons=auto'
end
alias md 'mkdir -p'
alias mm multimon
alias mv 'mv -i'
alias o open
alias open "$HOME/.config/hypr/scripts/system_open"
alias pgm 'mutt_pg_tunnel pgcli'
alias ping gping
alias py python
alias q exit
alias rm 'rm -v'
alias rsync 'rsync -auP'
alias ss 'sudo -i'
alias ti hyperfine
alias u 'cd ..'
alias up 'ouch decompress'
alias v nvim
alias yay 'yay --diffmenu=false --answerclean N --removemake'

# Git abbreviations
abbr -a ga 'git-forgit add'
abbr -a gap 'git apply'
abbr -a gb 'git branch'
abbr -a gbd 'git branch -D'
abbr -a gbdr 'git push origin --delete'
abbr -a gcb 'git-forgit checkout_branch'
abbr -a gcl 'git clone'
abbr -a gco 'git switch'
abbr -a gcob 'git switch -c'
abbr -a gcp 'git cherry-pick'
abbr -a gd 'git-forgit diff'
abbr -a gdb 'git-forgit branch_delete'
abbr -a gF 'git push --force-with-lease'
abbr -a gf 'git fetch'
abbr -a gl 'git-forgit log'
abbr -a glg 'env FORGIT_LOG_GRAPH_ENABLE=false git-forgit log'
abbr -a gp 'git push'
abbr -a gP 'git pull'
abbr -a gPr 'git pull --rebase'
abbr -a gr 'git rebase'
abbr -a gra 'git remote add'
abbr -a grc 'git rebase --continue'
abbr -a grl 'git reset --soft HEAD^'
abbr -a gs 'git status'
abbr -a gsp 'git stash pop'
abbr -a gst 'git stash'
abbr -a gsv 'git-forgit stash_show'

# GitHub abbreviations
abbr -a ghcp 'gh pr checkout'
abbr -a ghi 'gh issue'
abbr -a ghp 'gh pr'
abbr -a ghr 'gh repo'

# AI abbreviations
abbr -a aisp ai_session_prune
abbr -a aisr ai_session_resume
abbr -a aisu ai_session_usage

# Python abbreviations
abbr -a nbd 'nbdiff-web HEAD'
abbr -a uva 'uv add'
abbr -a uvad 'uv add --dev'
abbr -a uvd 'uv run python -m pdb -cc'
abbr -a uvh 'uv run --no-sync prek run --all-files'
abbr -a uvi 'uv sync --locked'
abbr -a uvj 'uv run jupyter lab'
abbr -a uvl 'uv pip list'
abbr -a uvp 'uv run python'
abbr -a uvr 'uv run'
abbr -a uvrm 'uv remove'
abbr -a uvrmd 'uv remove --dev'
abbr -a uvs 'uv sync'
abbr -a uvt 'uv run pytest -n auto --cov'

# Network storage abbreviations
abbr -a mfnfs 'sudo mount synology-flor.local:/volume1/Shared-DS220 /mnt/nfs'
abbr -a mpnfs 'sudo mount synology-ds.local:/volume1/Shared-DS220 /mnt/nfs'
abbr -a unfs 'sudo umount /mnt/nfs'

# System abbreviations
abbr -a ua sys_update_all

function nightlight --description 'Toggle warm display colors at 4000 K'
    pkill -x hyprsunset; and return
    hyprsunset --temperature 4000 >/dev/null 2>&1 &
    disown
end

function suf --description 'Open a root Fish shell with my prompt'
    set -l prompt_file (string escape "$HOME/.config/fish/functions/fish_prompt.fish")
    sudo -H fish --init-command "set -g fish_greeting; source $prompt_file"
end

# Network helpers
function kvpn --description 'Disconnect active VPN connections'
    for uuid in (nmcli -t -f UUID,TYPE connection show --active |
            string replace -rf ':vpn$' '')
        nmcli connection down uuid $uuid
    end
end

# Terminal and file helpers
if not functions --query __fish_stock_cd
    status get-file functions/cd.fish | source
    functions --copy cd __fish_stock_cd
end
function cd --description 'Change directory and list its contents'
    __fish_stock_cd $argv; or return
    ls
end

function tm --description 'Attach to the main tmux session'
    set -l session (test "$USER" = pedro; and echo petobens; or echo "$USER")
    command tmux -f "$HOME/.config/tmux/tmux.conf" new -A -s "$session" $argv
end

function sfm --description 'Run Yazi as root with my configuration'
    set -l config_home "$HOME/.config"
    set -q XDG_CONFIG_HOME; and set config_home "$XDG_CONFIG_HOME"
    set -l yazi_config "$config_home/yazi"
    set -q YAZI_CONFIG_HOME; and set yazi_config "$YAZI_CONFIG_HOME"
    test (count $argv) -gt 0; or set argv "$HOME"
    sudo -H --preserve-env=WAYLAND_DISPLAY,XDG_RUNTIME_DIR \
        env YAZI_CONFIG_HOME="$yazi_config" yazi $argv
end

function yazi --description 'Run Yazi and change to its final directory'
    set -l config_home "$HOME/.config"
    set -q XDG_CONFIG_HOME; and set config_home "$XDG_CONFIG_HOME"
    set -l package_file "$config_home/yazi/package.toml"
    set -l packages \
        yazi-rs/plugins:full-border \
        yazi-rs/plugins:git \
        terrakok/split-tabs \
        yazi-rs/plugins:toggle-pane
    for package in $packages
        set -l plugin (string replace -r '^.*[/:]' '' -- "$package")
        if not test -d "$config_home/yazi/plugins/$plugin.yazi"
            set -l state_home "$HOME/.local/state"
            set -q XDG_STATE_HOME; and set state_home "$XDG_STATE_HOME"
            command mkdir -p "$state_home/yazi"; or return
            if test -f "$package_file"; and string match -q "use = \"$package\"" <"$package_file"
                command ya pkg upgrade "$package"; or return
            else
                command ya pkg add "$package"; or return
            end
        end
    end

    set -l tmp (mktemp -t yazi-cwd.XXXXXX); or return
    command yazi $argv --cwd-file="$tmp"
    set -l yazi_status $status
    if read -z cwd <"$tmp"; and test -n "$cwd"; and test "$cwd" != "$PWD"
        builtin cd -- "$cwd"
    end
    command rm -f -- "$tmp"
    return $yazi_status
end

# Python helpers
function uvsh --description 'Activate the nearest uv virtual environment'
    set -l dir "$PWD"
    while test "$dir" != /
        if test -f "$dir/pyproject.toml"
            if test -f "$dir/.venv/bin/activate.fish"
                set -lx VIRTUAL_ENV_DISABLE_PROMPT 1
                source "$dir/.venv/bin/activate.fish"
                return
            end
            echo "Python venv not found: $dir/.venv" >&2
            return 1
        end
        set dir (path dirname "$dir")
    end
    echo 'pyproject.toml not found in a parent directory' >&2
    return 1
end

# Remote access helpers
function nfssh --description 'SSH into the Flor Synology'
    set -lx SSHPASS (pass show -o synology/synology-flor/flor); or return
    sshpass -e ssh synology-flor -t 'cd /volume1/Shared-DS220; bash --login'
end

function npssh --description 'SSH into the DS220 Synology'
    set -lx SSHPASS (pass show -o synology/synology-ds/petobens); or return
    sshpass -e ssh synology -t 'cd /volume1/Shared-DS220; bash --login'
end

# AI helpers
function claude --description 'Run Claude with the GitHub MCP token'
    set -l github_token (pass show -o git/github/petobens/api-key)
    or return
    set -lx GITHUB_TOKEN "$github_token"
    command claude $argv
end

function codex --description 'Run Codex with the GitHub MCP token'
    set -l github_token (pass show -o git/github/petobens/api-key)
    or return
    set -lx GITHUB_TOKEN "$github_token"
    command codex $argv
end

# System maintenance
function sys_update_all --description 'Update system and language tooling'
    sudo true; or return
    set -l section (set_color --bold blue)'\n-> %s...'(set_color normal)'\n'

    printf $section 'System packages'
    if type -q yay
        command yay -Syu --devel --diffmenu=false --answerclean N \
            --removemake --cleanafter; or return
        sudo find /var/cache/pacman/pkg -maxdepth 1 -type d \
            -name 'download-*' -empty -delete; or return
        command yay -Sc --noconfirm; or return
    else
        sudo pacman -Syu; or return
    end
    if type -q fwupdmgr
        printf $section 'Firmware (check only)'
        fwupdmgr get-updates --json |
            jq -r 'if .Devices == [] then "No updates available" else
                (.Devices[] | "\(.Name): \(.Version) -> \(.Releases[0].Version)"),
                "Run `fwupdmgr update` to install available firmware updates." end'
        or true
    end
    if type -q python
        printf $section 'Python user packages'
        set -l outdated (python -m pip list --user --outdated --format=json | jq -r '.[].name')
        if test (count $outdated) -gt 0
            printf '%s\n' $outdated
            python -m pip install --user --break-system-packages --upgrade $outdated
        end
    end
    if type -q uv
        printf $section 'Python tools'
        uv tool upgrade --all
    end
    if type -q tlmgr
        printf $section 'LaTeX packages'
        sudo -E env "PATH=$PATH" tlmgr update --self --all
    end
    if type -q npm
        printf $section 'Node packages'
        npm update --global --no-fund
    end
    if type -q rustup
        printf $section 'Rust toolchains'
        rustup update --no-self-update
    end
end

# Start Hyprland after exporting the environment for graphical apps
if status is-login; and test (tty) = /dev/tty1; and not set -q WAYLAND_DISPLAY
    exec start-hyprland
end
