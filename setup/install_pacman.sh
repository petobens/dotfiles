#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

section() {
    printf '\033[1;34m==> %s...\033[0m\n' "$1"
}

printf '\033[1;32m:: Starting Pacman package installation\033[0m\n'

list=$("$script_dir/load_packages.sh" pacman)
mapfile -t packages <<< "$list"

section 'Installing Pacman packages'
sudo pacman -Syu --needed --noconfirm "${packages[@]}"
