#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
current_step=0
full_sync=false
dry_run=false

declare gpg_private gpg_public netrc onedrive pass_repo personal_config
declare personal_directory required_directory ssh_config ssh_private ssh_public
declare -A synchronized_directories
declare -a repos

# shellcheck disable=SC1091
source "$script_dir/load_personal.sh"

section() {
    ((current_step += 1))
    printf '\033[1;34m==> [%d/%d] %s...\033[0m\n' \
        "$current_step" "$total_steps" "$1"
}

die() {
    printf '\033[1;31mError: %s\033[0m\n' "$1" >&2
    exit 1
}

run_component() {
    printf '\n'
    "$@"
}

usage() {
    cat << EOF
usage: $0 [--full-sync] [--dry-run]

  --full-sync  Complete a full sync in this terminal, then enable continuous monitoring
  --dry-run    Preview the personal directory download and exit; overrides --full-sync
               Authorizes OneDrive first if needed, saving login data locally
EOF
}

for arg in "$@"; do
    case $arg in
        --full-sync) full_sync=true ;;
        --dry-run) dry_run=true ;;
        -h | --help)
            usage
            exit
            ;;
        *)
            printf 'unknown option: %s\n' "$arg" >&2
            usage >&2
            exit 2
            ;;
    esac
done

personal_directory=$(dirname "${personal_config#"$onedrive"/}")
if $dry_run; then
    # OneDrive cannot save first-time authorization during a dry-run
    if [[ ! -s ${XDG_CONFIG_HOME:-$HOME/.config}/onedrive/refresh_token ]]; then
        printf 'Authorizing OneDrive before the download preview...\n'
        onedrive
    fi
    exec onedrive --sync --download-only \
        --single-directory "$personal_directory" --dry-run
fi

if $full_sync; then
    printf '\033[1;32m:: Starting full OneDrive synchronization\033[0m\n'
    systemctl --user stop onedrive
    onedrive --sync
    printf '\033[1;32m:: Sync complete; enabling continuous OneDrive monitoring\033[0m\n'
    exec systemctl --user enable --now onedrive
fi

total_steps=$(grep -Ec "^[[:space:]]*section '" "${BASH_SOURCE[0]}")

printf '\033[1;32m:: Starting personal setup\033[0m\n'

# Authenticate and fetch the personal configuration without a full sync
# Download-only mode prevents an incomplete local tree from changing OneDrive
section 'Loading personal configuration'
onedrive --sync --download-only --single-directory "$personal_directory"
load_personal
synchronized_directories[$personal_directory]=1

# Download each directory needed to restore credentials once
section 'Downloading required personal files'
for required_file in \
    "$netrc" \
    "$gpg_private" \
    "$gpg_public" \
    "$ssh_config" \
    "$ssh_private" \
    "$ssh_public"; do
    required_directory=$(dirname "${required_file#"$onedrive"/}")
    covered=false
    for synchronized_directory in "${!synchronized_directories[@]}"; do
        if [[ $synchronized_directory == . ||
            $required_directory == "$synchronized_directory" ||
            $required_directory == "$synchronized_directory/"* ]]; then
            covered=true
            break
        fi
    done
    if ! $covered; then
        onedrive --sync --download-only \
            --single-directory "$required_directory"
        synchronized_directories[$required_directory]=1
    fi
    [[ -f $required_file ]] ||
        die "Missing personal file: $required_file"
done

section 'Linking synchronized files'
run_component "$script_dir/symlinks.sh"

section 'Importing GPG keys'
fingerprint=$(gpg --show-keys --with-colons "$gpg_public" |
    awk -F: '$1 == "fpr" && !found { print $10; found=1 }')
[[ -n $fingerprint ]] || die "No GPG key found in $gpg_public"
gpg --import "$gpg_public"
if ! gpg --list-secret-keys "$fingerprint" > /dev/null 2>&1; then
    gpg --decrypt "$gpg_private" | gpg --import
fi

section 'Restoring SSH credentials'
install -d -m700 "$HOME/.ssh"
if [[ ! -e $HOME/.ssh/id_rsa ]]; then
    (
        umask 077
        temporary_key=$(mktemp "$HOME/.ssh/id_rsa.XXXXXX")
        trap 'rm -f -- "$temporary_key"' EXIT
        gpg --yes --output "$temporary_key" --decrypt "$ssh_private"
        mv -- "$temporary_key" "$HOME/.ssh/id_rsa"
        trap - EXIT
    )
fi

section 'Restoring password store'
password_store_dir="$HOME/.password-store"
if [[ ! -d $password_store_dir/.git ]]; then
    if [[ -e $password_store_dir ]]; then
        rmdir -- "$password_store_dir" ||
            die "$password_store_dir exists but is not an empty directory or Git repository"
    fi
    gopass clone --path "$password_store_dir" "$pass_repo"
fi

section 'Restoring Google Workspace credentials (gws)'
gws_config_dir=${XDG_CONFIG_HOME:-$HOME/.config}/gws
if [[ ! -e $gws_config_dir/client_secret.json ]]; then
    install -d -m700 "$gws_config_dir"
    (
        umask 077
        temporary_client=$(mktemp "$gws_config_dir/client_secret.XXXXXX")
        trap 'rm -f -- "$temporary_client"' EXIT
        gopass --nosync show --noparsing gcloud/gws-cli/client-secret-json > "$temporary_client"
        jq -e '.installed | .client_id and .client_secret' "$temporary_client" > /dev/null
        mv -- "$temporary_client" "$gws_config_dir/client_secret.json"
        trap - EXIT
    )
fi

section 'Registering official Google Workspace credentials (gwscli)'
gwscli_client=${XDG_CONFIG_HOME:-$HOME/.config}/gwscli/client_credentials.json
# Re-registering clears saved tokens
if [[ ! -e $gwscli_client ]]; then
    (
        temporary_client=$(mktemp --suffix=.json) || exit 1
        trap 'rm -f -- "$temporary_client"' EXIT
        gopass --nosync show --nofuzzysearch --noparsing \
            gcloud/gwscli-official/client-secret-json > "$temporary_client" &&
            jq -e '.installed | .client_id and .client_secret' "$temporary_client" > /dev/null &&
            gwscli auth setup --oauth_client_file="$temporary_client" &&
            [[ -s $gwscli_client ]]
    ) || printf 'Warning: gwscli registration incomplete. See the Workspace setup notes.\n'
fi

section 'Cloning private repositories'
repos_dir="$HOME/git-repos/private"
mkdir -p "$repos_dir"
for repository in "${repos[@]}"; do
    name=${repository##*/}
    name=${name%.git}
    [[ $name =~ ^[a-zA-Z0-9._-]+$ ]] ||
        die "Invalid repository name: $repository"
    target="$repos_dir/$name"
    if [[ ! -d $target/.git ]]; then
        [[ ! -e $target ]] ||
            die "$target exists but is not a Git repository"
        git clone "$repository" "$target"
    fi
done

section 'Refreshing configuration symlinks'
run_component "$script_dir/symlinks.sh"

section 'Checking application logins'
timeout 30 gh auth status --active --hostname github.com > /dev/null 2>&1 ||
    printf '\033[93mWarning: GitHub check failed. Run gh auth login.\033[0m\n'
timeout 30 gws drive files list --params '{"pageSize":1,"fields":"files(id)"}' > /dev/null 2>&1 ||
    printf '\033[93mWarning: Workspace check failed. Run gws auth login.\033[0m\n'
if [[ -s $gwscli_client ]]; then
    timeout 30 gwscli drive search_files --query "owner = 'me'" --pageSize 1 --excludeContentSnippets > /dev/null 2>&1 ||
        printf 'gwscli Drive check failed. To sign in, run: %s\n' \
            'gwscli auth login drive docs sheets slides gmail calendar --bundle=readonly'
fi
