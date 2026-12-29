#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
policies_dir="$script_dir/../config/browser-policies"

current_step=0
total_steps=$(grep -c "^section '" "${BASH_SOURCE[0]}")

section() {
    ((current_step += 1))
    printf '\033[1;34m==> [%d/%d] %s...\033[0m\n' \
        "$current_step" "$total_steps" "$1"
}

ensure_pam_rule() {
    local file=$1 anchor=$2 rule=$3
    local rule_pattern=${rule// /[[:space:]]+}
    grep -Eq "^$rule_pattern$" "$file" && return
    grep -Eq "$anchor" "$file" || {
        printf 'PAM anchor not found in %s: %s\n' "$file" "$anchor" >&2
        return 1
    }
    sudo sed -i -E "/$anchor/a $rule" "$file"
}

printf '\033[1;32m:: Starting post-install configuration\033[0m\n'

section 'Configuring CPU scheduler'
sudo install -Dm644 /dev/stdin /etc/scx_loader/config.toml << 'EOF'
default_sched = "scx_lavd"
default_mode = "Auto"
EOF

section 'Configuring CPU power management'
# TLP otherwise selects the performance profile on AC, which keeps the fans loud
sudo install -Dm644 /dev/stdin /etc/tlp.d/10-performance.conf << 'EOF'
PLATFORM_PROFILE_ON_PRF=balanced
CPU_HWP_DYN_BOOST_ON_PRF=1
CPU_HWP_DYN_BOOST_ON_BAL=0
CPU_HWP_DYN_BOOST_ON_SAV=0
# TLP applies this only to xe GPUs that expose power_profile
INTEL_GPU_POWER_PROFILE_ON_BAL=base
WIFI_PWR_ON_BAL=off
EOF
# TLP does not need /boot; avoid triggering its automount during shutdown
sudo install -Dm644 /dev/stdin /etc/systemd/system/tlp.service.d/boot.conf << 'EOF'
[Service]
InaccessiblePaths=-/boot
EOF
sudo systemctl daemon-reload

section 'Configuring lid behavior on AC'
# Keep running if sleeping external displays stop being detected as a dock
sudo install -Dm644 /dev/stdin /etc/systemd/logind.conf.d/60-lid-on-ac.conf << 'EOF'
[Login]
HandleLidSwitchExternalPower=ignore
EOF
sudo systemctl kill --kill-whom=main --signal=HUP systemd-logind.service

section 'Configuring emergency battery shutdown'
# Use shutdown because zram cannot preserve a hibernation image
sudo sed -i \
    -e 's/^UsePercentageForPolicy=.*/UsePercentageForPolicy=true/' \
    -e 's/^PercentageAction=.*/PercentageAction=2.0/' \
    -e 's/^CriticalPowerAction=.*/CriticalPowerAction=PowerOff/' \
    /etc/UPower/UPower.conf
sudo systemctl restart upower.service

section 'Configuring compressed swap'
sudo install -Dm644 /dev/stdin /etc/systemd/zram-generator.conf << 'EOF'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
EOF
sudo install -Dm644 /dev/stdin /etc/sysctl.d/99-zram.conf << 'EOF'
vm.page-cluster = 0
vm.swappiness = 180
EOF

section 'Configuring root snapshots'
sudo install -Dm600 \
    /usr/share/snapper/config-templates/default \
    /etc/snapper/configs/root
sudo sed -i -E \
    -e 's/^NUMBER_CLEANUP=.*/NUMBER_CLEANUP="yes"/' \
    -e 's/^NUMBER_LIMIT=.*/NUMBER_LIMIT="10"/' \
    -e 's/^NUMBER_LIMIT_IMPORTANT=.*/NUMBER_LIMIT_IMPORTANT="0"/' \
    -e 's/^EMPTY_PRE_POST_CLEANUP=.*/EMPTY_PRE_POST_CLEANUP="yes"/' \
    -e 's/^TIMELINE_CREATE=.*/TIMELINE_CREATE="no"/' \
    -e 's/^TIMELINE_CLEANUP=.*/TIMELINE_CLEANUP="no"/' \
    /etc/snapper/configs/root
sudo install -Dm644 /dev/stdin /etc/conf.d/snapper << 'EOF'
SNAPPER_CONFIGS="root"
EOF
sudo chmod 750 /.snapshots

section 'Limiting persistent logs'
sudo install -Dm644 /dev/stdin /etc/systemd/journald.conf.d/size.conf << 'EOF'
[Journal]
SystemMaxUse=250M
EOF

section 'Creating NFS mount point'
sudo install -d /mnt/nfs

section 'Installing udev rules'
# Reset the zoom level of the external Logitech webcam when it is plugged in
sudo install -Dm644 \
    "$script_dir/udev/99-webcam.rules" \
    /etc/udev/rules.d/99-webcam.rules
sudo udevadm control --reload

section 'Configuring recovery SSH'
sudo install -Dm644 /dev/stdin /etc/ssh/sshd_config.d/10-recovery.conf << EOF
AllowUsers $USER
DisableForwarding yes
KbdInteractiveAuthentication no
LoginGraceTime 30
MaxAuthTries 3
PasswordAuthentication yes
PermitEmptyPasswords no
PermitRootLogin no
PubkeyAuthentication yes
EOF
sudo ssh-keygen -A
sudo /usr/bin/sshd -t

section 'Configuring firewall'
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw limit 22/tcp comment 'recovery SSH'
sudo ufw allow 5353/udp comment 'mDNS'
sudo ufw allow 53317/tcp comment 'LocalSend'
sudo ufw allow 53317/udp comment 'LocalSend'
sudo ufw --force enable
sudo systemctl enable --now ufw.service

section 'Configuring wireless regulatory domain'
sudo sed -i -E \
    -e 's/^WIRELESS_REGDOM=/#&/' \
    -e 's/^#WIRELESS_REGDOM="00"$/WIRELESS_REGDOM="00"/' \
    /etc/conf.d/wireless-regdom

section 'Configuring Pacman'
sudo sed -i 's/^#Color$/Color/' /etc/pacman.conf
sudo install -Dm644 /dev/stdin /etc/xdg/reflector/reflector.conf << 'EOF'
--save /etc/pacman.d/mirrorlist
--protocol https
--latest 10
--sort rate
--number 5
EOF

section 'Configuring local hostname discovery'
sudo sed -i \
    -e '/^deny-interfaces=docker0,virbr0$/d' \
    -e '/^\[server\]$/a deny-interfaces=docker0,virbr0' \
    /etc/avahi/avahi-daemon.conf
if ! grep -q '^hosts:.*mdns_minimal' /etc/nsswitch.conf; then
    sudo sed -i \
        '/^hosts:/ s/mymachines/mymachines mdns_minimal [NOTFOUND=return]/' \
        /etc/nsswitch.conf
fi

section 'Configuring Docker'
sudo usermod -aG docker "$USER"
if [[ ! -e $HOME/.cache/docker ]]; then
    mkdir -p "$HOME/.cache/docker"
    if [[ $(findmnt -no FSTYPE --target "$HOME/.cache/docker") == btrfs ]]; then
        # No_COW cannot be combined with inherited Btrfs compression
        chattr -c "$HOME/.cache/docker"
        chattr +C "$HOME/.cache/docker"
    fi
fi
if [[ $(findmnt -no FSTYPE --target "$HOME/.cache/docker") == btrfs ]]; then
    # Volumes must accept compression attributes copied from containerd images
    sudo mkdir -p "$HOME/.cache/docker/volumes"
    sudo chattr -C "$HOME/.cache/docker/volumes"
fi
sudo install -Dm644 /dev/stdin /etc/docker/daemon.json << EOF
{
    "data-root": "$HOME/.cache/docker",
    "ip": "127.0.0.1",
    "default-network-opts": {
        "bridge": {
            "com.docker.network.bridge.host_binding_ipv4": "127.0.0.1"
        }
    }
}
EOF
sudo systemctl enable --now docker.socket

section 'Enabling system services'
sudo systemctl enable \
    bluetooth \
    btrfs-scrub.timer \
    NetworkManager \
    paccache.timer \
    reflector.timer \
    scx_loader.service \
    snapper-cleanup.timer \
    tlp
sudo systemctl enable --now \
    avahi-daemon.service \
    cups.service \
    sshd.service \
    systemd-timesyncd \
    tailscaled.service
if ! systemd-detect-virt --vm --quiet; then
    sudo systemctl enable fwupd-refresh.timer
    sudo systemctl enable --now intel_lpmd.service
    # Lenovo DYTC provides the thermal policy on supported ThinkPads
    if [[ ! -e /sys/devices/platform/thinkpad_acpi/dytc_lapmode ]]; then
        sudo systemctl enable --now thermald.service
    fi
fi

section 'Configuring login and keyring'
# Fish login sessions start Hyprland after tty1 authentication
sudo chsh -s "$(command -v fish)" "$USER"
# Keep screen-unlock retries independent from the system login lockout policy
sudo install -Dm644 /dev/stdin /etc/pam.d/hyprlock << 'EOF'
auth required pam_unix.so
auth optional pam_gnome_keyring.so
EOF
ensure_pam_rule \
    /etc/pam.d/login \
    '^auth[[:space:]]+include[[:space:]]+system-local-login$' \
    'auth optional pam_gnome_keyring.so'
ensure_pam_rule \
    /etc/pam.d/login \
    '^session[[:space:]]+include[[:space:]]+system-local-login$' \
    'session optional pam_gnome_keyring.so auto_start'
ensure_pam_rule \
    /etc/pam.d/passwd \
    '^password[[:space:]]+include[[:space:]]+system-auth$' \
    'password optional pam_gnome_keyring.so'

section 'Enabling user services'
systemctl --user enable \
    gnome-keyring-daemon.socket \
    pipewire \
    pipewire-pulse \
    wireplumber

section 'Setting desktop defaults'
# The video group grants write access to the backlight brightness files
sudo usermod -aG video "$USER"
gsettings set org.gnome.desktop.interface color-scheme prefer-dark
gsettings set org.gnome.desktop.interface cursor-size 24
gsettings set org.gnome.desktop.interface cursor-theme macOS
gsettings set org.gnome.desktop.interface font-name 'Noto Sans 11'
gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark
gsettings set org.gnome.desktop.interface icon-theme Papirus-Dark
xdg-user-dirs-update
xdg-mime default org.pwmt.zathura-pdf-poppler.desktop application/pdf
for mime in image/gif image/heic image/heif image/jpeg image/png image/svg+xml image/webp; do
    xdg-mime default imv-dir.desktop "$mime"
done

section 'Setting Brave HTTP/HTTPS handler'
mkdir -p "$HOME/.local/share/applications"
cat > "$HOME/.local/share/applications/brave-links.desktop" << EOF
[Desktop Entry]
Type=Application
Name=Brave Links
Exec=$HOME/.config/hypr/scripts/brave_open %U
Icon=brave-desktop
NoDisplay=true
MimeType=x-scheme-handler/http;x-scheme-handler/https;
EOF
xdg-mime default brave-links.desktop x-scheme-handler/http x-scheme-handler/https

section 'Installing DM fonts'
dm_fonts_commit=9c5708e735fc805514913d46d259945a3b6ba67a
dm_fonts_url="https://raw.githubusercontent.com/google/fonts/$dm_fonts_commit/ofl"
dm_sans_url="$dm_fonts_url/dmsans"
dm_sans_dir="$HOME/.local/share/fonts/DM Sans"
mkdir -p "$dm_sans_dir"
curl -fsSL --remove-on-error -o "$dm_sans_dir/DMSans.ttf" \
    "$dm_sans_url/DMSans%5Bopsz%2Cwght%5D.ttf"
curl -fsSL --remove-on-error -o "$dm_sans_dir/DMSans-Italic.ttf" \
    "$dm_sans_url/DMSans-Italic%5Bopsz%2Cwght%5D.ttf"
dm_mono_url="$dm_fonts_url/dmmono"
dm_mono_dir="$HOME/.local/share/fonts/DM Mono"
mkdir -p "$dm_mono_dir"
for dm_mono_file in \
    DMMono-Light.ttf DMMono-LightItalic.ttf \
    DMMono-Regular.ttf DMMono-Italic.ttf; do
    curl -fsSL --remove-on-error -o "$dm_mono_dir/$dm_mono_file" \
        "$dm_mono_url/$dm_mono_file"
done
fc-cache "$dm_sans_dir" "$dm_mono_dir"

section 'Installing browser policies'
sudo install -Dm644 \
    "$policies_dir/brave.json" \
    /etc/brave/policies/managed/dotfiles.json
sudo install -Dm644 \
    "$policies_dir/chromium-recommended.json" \
    /etc/brave/policies/recommended/dotfiles.json
sudo install -Dm644 \
    "$policies_dir/brave-recommended.json" \
    /etc/brave/policies/recommended/brave.json
sudo install -Dm644 \
    "$policies_dir/edge.json" \
    /etc/opt/edge/policies/managed/dotfiles.json
sudo install -Dm644 \
    "$policies_dir/chromium-recommended.json" \
    /etc/opt/edge/policies/recommended/dotfiles.json
sudo install -Dm644 \
    "$policies_dir/firefox.json" \
    /etc/firefox/policies/policies.json

section 'Setting Zoom and Spotify defaults'
if command -v zoom > /dev/null && [[ ! -e $HOME/.config/zoomus.conf ]]; then
    mkdir -p "$HOME/.config"
    printf '%s\n' \
        '[General]' \
        'autoScale=false' \
        'captureHDCamera=true' \
        'scaleFactor=1' \
        > "$HOME/.config/zoomus.conf"
fi
if command -v spotify > /dev/null &&
    [[ ! -e $HOME/.config/spotify/prefs ]]; then
    mkdir -p "$HOME/.config/spotify"
    printf 'app.autostart-mode="off"\n' > "$HOME/.config/spotify/prefs"
fi

section 'Installing Voxtype model'
# This runs before config symlinks, so keep the model in sync with
# config/voxtype/config.toml
if command -v voxtype > /dev/null; then
    voxtype setup --download --model base
fi

section 'Configuring gopass'
gopass config generate.autoclip false
gopass config core.notifications false
gopass config mounts.path "$HOME/.password-store"

section 'Configuring Codex remote control and Slack plugin'
if command -v codex > /dev/null; then
    codex app-server daemon enable-remote-control
    if codex login status > /dev/null 2>&1; then
        codex plugin add slack@openai-curated-remote
    else
        printf 'After codex login, run: codex plugin add slack@openai-curated-remote\n'
    fi
fi

section 'Configuring Claude plugins and MCP servers'
if command -v claude > /dev/null; then
    claude plugin install --scope user slack \
        --marketplace anthropics/claude-plugins-official
    # Ask Claude so config location changes do not hide missing registrations
    if ! claude mcp get clickup > /dev/null 2>&1; then
        # Authenticate on each new computer through /mcp in Claude Code
        claude mcp add --scope user --transport http clickup https://mcp.clickup.com/mcp
    fi
    if ! claude mcp get github > /dev/null 2>&1; then
        # Store the variable reference; launchers supply the token at runtime
        # shellcheck disable=SC2016
        claude mcp add --scope user --transport http github \
            https://api.githubcopilot.com/mcp/ \
            --header 'Authorization: Bearer ${GITHUB_TOKEN}'
    fi
    if ! claude mcp get postgres > /dev/null 2>&1; then
        # The launcher path resolves once symlinks.sh links ~/bin
        claude mcp add --scope user postgres -- "$HOME/bin/mutt_pg_mcp"
    fi
fi

section 'Building bat syntax theme cache'
# Read from the repository because configuration symlinks are created afterward
if command -v bat > /dev/null; then
    BAT_CONFIG_DIR="$script_dir/../config/bat" bat cache --build
fi
