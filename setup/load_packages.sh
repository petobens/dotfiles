#!/usr/bin/env bash
set -euo pipefail

packages_dir=$(dirname "${BASH_SOURCE[0]}")/packages
list=$(grep -Ev '^[[:space:]]*(#|$)' "$packages_dir/$1.txt")
if systemd-detect-virt --vm --quiet; then
    grep -Fvx -f "$packages_dir/vm_skip.txt" <<< "$list"
else
    printf '%s\n' "$list"
fi
