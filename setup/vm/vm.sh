#!/usr/bin/env bash
set -euo pipefail

state_dir=${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-wayland-vm
disk="$state_dir/wayland.qcow2"
firmware_code=/usr/share/edk2/x64/OVMF_CODE.4m.fd
firmware_vars="$state_dir/OVMF_VARS.4m.fd"
firmware_vars_template=/usr/share/edk2/x64/OVMF_VARS.4m.fd
iso_url=https://geo.mirror.pkgbuild.com/iso/latest/archlinux-x86_64.iso
checksum_url=https://geo.mirror.pkgbuild.com/iso/latest/sha256sums.txt
iso=

usage() {
    cat << EOF
usage: $0 [launch|multi|reset] [-b|--background]

  launch  Launch the VM, preparing its first installation if needed (default)
  multi   Launch the VM with three 1920x1080 virtual displays
  reset   Delete the VM, recreate it, and launch the Arch ISO

  -b, --background  Detach from the terminal after the VM starts
EOF
}

section() {
    printf '\033[1;34m==> %s\033[0m\n' "$1"
}

die() {
    printf '\033[1;31mError: %s\033[0m\n' "$1" >&2
    exit 1
}

check_host() {
    command -v qemu-system-x86_64 > /dev/null ||
        die 'Missing qemu-system-x86_64. Install qemu-desktop.'
    [[ -r /dev/kvm && -w /dev/kvm ]] ||
        die 'KVM is unavailable. Reboot, then check that /dev/kvm exists.'
    [[ -r $firmware_code ]] ||
        die 'Missing OVMF firmware. Install edk2-ovmf.'
}

prepare_install_media() {
    local checksum required_command

    for required_command in curl sha256sum awk; do
        command -v "$required_command" > /dev/null ||
            die "Missing $required_command."
    done

    section 'Preparing Arch ISO'
    checksum=$(curl --fail --location "$checksum_url" |
        awk '$2 == "archlinux-x86_64.iso" {print $1}') ||
        die 'Could not download the Arch ISO checksum.'
    [[ -n $checksum ]] || die 'Could not find the Arch ISO checksum.'

    iso="$state_dir/archlinux-$checksum.iso"
    if [[ ! -f $iso ]] ||
        ! printf '%s  %s\n' "$checksum" "$iso" |
        sha256sum --check --status; then
        curl --fail --location --output "$iso.part" "$iso_url" || {
            rm -f -- "$iso.part"
            die 'Could not download the Arch ISO.'
        }
        printf '%s  %s\n' "$checksum" "$iso.part" |
            sha256sum --check --status || {
                rm -f -- "$iso.part"
                die 'Downloaded ISO failed checksum verification.'
            }
        mv "$iso.part" "$iso"
    fi
    printf 'Verified %s\n' "$iso"

    shopt -s nullglob
    for old_iso in "$state_dir"/archlinux-*.iso; do
        [[ $old_iso == "$iso" ]] || rm -- "$old_iso"
    done
    shopt -u nullglob
}

initialize_state() {
    if [[ ! -f $disk ]]; then
        command -v qemu-img > /dev/null ||
            die 'Missing qemu-img. Install qemu-desktop.'
        section 'Creating disk'
        qemu-img create -f qcow2 -o nocow=on "$disk" 96G
    fi
    if [[ ! -f $firmware_vars ]]; then
        [[ -r $firmware_vars_template ]] ||
            die 'Missing OVMF firmware. Install edk2-ovmf.'
        section 'Initializing firmware'
        cp "$firmware_vars_template" "$firmware_vars"
    fi
}

reset_state() {
    # Check images opened by QEMU outside this launcher
    local image
    for image in "$disk" "$firmware_vars"; do
        if [[ -f $image ]]; then
            command -v lsof > /dev/null || die 'Install lsof before resetting the VM.'
            if lsof -t -- "$image" > /dev/null; then
                die 'VM files are in use. Shut down the VM before resetting.'
            fi
        fi
    done
    section 'Resetting VM'
    rm -f -- "$disk" "$firmware_vars"
}

launch_vm() {
    local install_mode=$1
    local display='gtk,gl=on,grab-on-hover=on,zoom-to-fit=on'
    local gpu=virtio-vga-gl
    if [[ $action == multi ]]; then
        display='gtk,gl=off,grab-on-hover=on,zoom-to-fit=on,show-tabs=on'
        gpu='{"driver":"virtio-vga","max_outputs":3,"outputs":['
        gpu+='{"name":"QEMU-1","xres":1920,"yres":1080},'
        gpu+='{"name":"QEMU-2","xres":1920,"yres":1080},'
        gpu+='{"name":"QEMU-3","xres":1920,"yres":1080}]}'
    fi
    local args=(
        -name dotfiles-wayland
        -machine "q35,accel=kvm"
        -cpu host
        -smp 8
        -m 8192
        -device "$gpu"
        -display "$display"
        -audiodev "pipewire,id=audio0"
        -device ich9-intel-hda
        -device "hda-duplex,audiodev=audio0"
        -device virtio-keyboard-pci
        -device virtio-tablet-pci
        -device virtio-rng-pci
        -drive "if=pflash,format=raw,unit=0,readonly=on,file=$firmware_code"
        -drive "if=pflash,format=raw,unit=1,file=$firmware_vars"
        -drive "if=none,id=nvme0,format=qcow2,discard=unmap,detect-zeroes=unmap,file=$disk"
        -device "nvme,drive=nvme0,serial=dotfiles-wayland"
        -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:2222-:22"
    )

    if $install_mode; then
        args+=(-drive "if=virtio,media=cdrom,format=raw,readonly=on,file=$iso")
        printf '%s\n' \
            'Run inside the Arch ISO:' \
            'pacman -Sy --needed git tmux && tmux' \
            'git clone --depth 1 https://github.com/petobens/dotfiles.git /tmp/dotfiles' \
            'cd /tmp/dotfiles && ./setup/install_arch.sh'
    fi

    section 'Launching VM'
    if $background; then
        args+=(-daemonize)
    fi
    # Disable the QEMU window's accessibility bridge to avoid host bus warnings
    exec env NO_AT_BRIDGE=1 qemu-system-x86_64 "${args[@]}"
}

action=
background=false
install_mode=false
for arg in "$@"; do
    case $arg in
        launch | multi | reset)
            [[ -z $action ]] || {
                usage >&2
                exit 2
            }
            action=$arg
            ;;
        -b | --background)
            background=true
            ;;
        -h | --help)
            usage
            exit
            ;;
        *)
            usage >&2
            exit 2
            ;;
    esac
done

action=${action:-launch}
[[ $action == reset ]] && install_mode=true

printf '\033[1;32m:: Starting Wayland VM\033[0m\n'

check_host
mkdir -p "$state_dir"
# QEMU inherits the directory lock even when it runs in the background
exec 9< "$state_dir"
flock -n 9 || die 'VM is already running or being prepared.'
# Existing disks launch normally; resets and first installs prepare the ISO
if [[ $action == reset ]]; then
    prepare_install_media
    reset_state
elif [[ ! -f $disk ]]; then
    prepare_install_media
    install_mode=true
fi
initialize_state
launch_vm "$install_mode"
