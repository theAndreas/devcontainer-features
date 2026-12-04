#!/usr/bin/env bash
#
# ai-tools, when the container is made: the directories of each tool in the shared volume, and
# OpenCode's links into it. A volume that another container made under another user ID is taken
# over first.

set -euo pipefail

STATE="${AI_TOOLS_STATE:-/var/lib/ai-tools}"
USER_NAME="@REMOTE_USER@"

as_root() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo -n "$@"; fi; }

if [ ! -O "${STATE}" ]; then
    as_root chown -R "${USER_NAME}:$(id -gn "${USER_NAME}")" "${STATE}"
fi
chmod 0700 "${STATE}"

# 0700 each: they hold credentials, and gh refuses a config directory others can enter.
for dir in claude codex gh grimoire opencode/config opencode/share; do
    mkdir -p "${STATE}/${dir}"
    chmod 0700 "${STATE}/${dir}"
done

# OpenCode reads no variable for its directories, so they become links. A directory that is
# already there and holds something, such as a volume of the project's own, is left alone.
link() {
    local path="$1" target="$2"
    if [ -L "${path}" ]; then
        ln -sfn "${target}" "${path}"
    elif [ -d "${path}" ] && [ -n "$(ls -A "${path}")" ]; then
        echo "ai-tools: ${path} is not empty, left as it is" >&2
    else
        rmdir "${path}" 2>/dev/null || true
        mkdir -p "$(dirname "${path}")"
        ln -s "${target}" "${path}"
    fi
}
link "${HOME}/.config/opencode" "${STATE}/opencode/config"
link "${HOME}/.local/share/opencode" "${STATE}/opencode/share"


# Grimoire's global skills, rules and agents, for every client whose directory is there. The
# volume holds the config and the lock, so a package added in one container comes to the next
# one too; the first container declares the default packages. Offline, the container is made
# all the same, and `grim install --global` catches up later.
if command -v grim >/dev/null; then
    export GRIM_HOME="${GRIM_HOME:-${STATE}/grimoire}"
    if [ ! -s "${GRIM_HOME}/grimoire.toml" ]; then
        # Named, not detected: grim does not take OpenCode's linked config directory for an
        # installed client.
        grim config set --global options.clients claude,codex,opencode >/dev/null
        while read -r ref; do
            grim add --global --no-install "${ref}" ||
                echo "ai-tools: grim could not add ${ref}" >&2
        done </usr/local/share/ai-tools/grim-packages
    fi
    grim install --global || echo "ai-tools: grim install --global failed; run it again later" >&2
fi
