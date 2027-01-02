#!/usr/bin/env bash

# personal.json uses OneDrive-relative paths for gpg_private, gpg_public, netrc,
# ssh_config, ssh_private, and ssh_public. pass_repo is a URL and repos is an
# array of URLs.
# shellcheck disable=SC2034
onedrive=${ONEDRIVE_DIR:-"$HOME/OneDrive"}
personal_config=${PERSONAL_CONFIG:-"$onedrive/programming/arch/personal.json"}

load_personal() {
    [[ -r $personal_config ]] || {
        printf 'Missing personal configuration: %s\n' "$personal_config" >&2
        return 1
    }

    # An empty credential path would link the entire OneDrive directory
    local settings
    settings=$(jq -ers --arg root "$onedrive" '
        def nonempty: type == "string" and test("\\S") and (test("[\\r\\n\\x00]") | not);
        def relative: nonempty and (split("/") | all(. != "" and . != "." and . != ".."));
        select(length == 1) | .[0]
        | [.gpg_private, .gpg_public, .netrc, .ssh_config, .ssh_private, .ssh_public] as $paths
        | select(($paths | all(relative)) and (.pass_repo | nonempty)
            and (.repos | type == "array" and length > 0 and all(nonempty)))
        | ($paths[] | $root + "/" + .), .pass_repo, .repos[]
    ' "$personal_config") || {
        printf 'Invalid credential paths or repositories in %s\n' "$personal_config" >&2
        return 1
    }

    {
        IFS= read -r gpg_private
        IFS= read -r gpg_public
        IFS= read -r netrc
        IFS= read -r ssh_config
        IFS= read -r ssh_private
        IFS= read -r ssh_public
        IFS= read -r pass_repo
        mapfile -t repos
    } <<< "$settings"
}
