#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

section() {
    printf '\033[1;34m==> %s...\033[0m\n' "$1"
}

printf '\033[1;32m:: Starting AUR package installation\033[0m\n'

list=$("$script_dir/load_packages.sh" aur)
mapfile -t packages <<< "$list"

section 'Configuring AUR builds'
sudo install -Dm644 /dev/stdin /etc/makepkg.conf.d/dotfiles.conf << 'EOF'
BUILDDIR=/tmp/makepkg
MAKEFLAGS="-j$(nproc)"
OPTIONS+=(!debug)
EOF

if ! command -v yay > /dev/null; then
    section 'Installing Yay'
    build_dir=$(mktemp -d /tmp/yay-build.XXXXXX)
    trap 'rm -rf -- "$build_dir"' EXIT
    git clone --depth 1 https://aur.archlinux.org/yay-bin.git "$build_dir"
    (
        cd "$build_dir"
        makepkg -si --needed --noconfirm --rmdeps
    )
fi

section 'Installing AUR packages'
yay -S --needed --noconfirm --answerdiff=None --removemake --cleanafter "${packages[@]}"

section 'Cleaning package caches'
yay -Yc --noconfirm
yay -Sc --noconfirm
