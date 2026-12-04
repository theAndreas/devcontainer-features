#!/usr/bin/env bash
#
# ai-tools: Codex and OpenCode from their GitHub releases, each checked against a SHA-256 before it
# is unpacked, and Claude Code, when asked for, through Anthropic's native installer. The state
# directory that the volume covers is made here, so that the empty volume takes its owner from it.

set -euo pipefail

CLAUDE="${CLAUDE:-none}"
CODEX="${CODEX:-0.174.0}"
OPENCODE="${OPENCODE:-2.4.4}"

REMOTE_USER="${_REMOTE_USER:-root}"
REMOTE_HOME="${_REMOTE_USER_HOME:-/root}"
STATE=/var/lib/ai-tools
SHARE=/usr/local/share/ai-tools

# The checksums of the pinned defaults. 'latest' takes the digest GitHub records for the asset.
declare -A PINNED=(
    [codex/0.174.0/amd64]=f724403204e9c42ce4d4f7d4a3de15b1d7aadb267cd0dd86e1f8d6e6da54aca1
    [codex/0.174.0/arm64]=0e9d1672dababe7ff0acdb78126d44faefaba7481805e7f1adad6f96e371275f
    [opencode/2.4.4/amd64]=c70a43cb2fbbf9724aaba2c7fa47124f5af434f382083fab01508e08ed51c93c
    [opencode/2.4.4/arm64]=dabc62db332545a43a8fa176fefd99294527ddf44d882772a6a9b527430a2e9a
)

ARCH="$(dpkg --print-architecture 2>/dev/null || uname -m)"
case "${ARCH}" in
    amd64 | x86_64) ARCH=amd64 ;;
    arm64 | aarch64) ARCH=arm64 ;;
    *) echo "ai-tools: no build for ${ARCH}" >&2; exit 1 ;;
esac

need() {
    local missing=()
    for tool in "$@"; do command -v "${tool}" >/dev/null || missing+=("${tool}"); done
    [ "${#missing[@]}" -eq 0 ] && return
    if command -v apt-get >/dev/null; then
        apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
            ca-certificates "${missing[@]}" && rm -rf /var/lib/apt/lists/*
    else
        echo "ai-tools: needs ${missing[*]}" >&2; exit 1
    fi
}

# The tag of the newest release of REPO.
latest_tag() {
    curl -fsSL "https://api.github.com/repos/$1/releases/latest" | jq -r .tag_name
}

# Downloads ASSET of release TAG of REPO to FILE, and checks it against SHA256, or, when that is
# empty, against the digest GitHub records for the asset.
fetch() {
    local repo="$1" tag="$2" asset="$3" sha256="$4" file="$5"
    if [ -z "${sha256}" ]; then
        sha256="$(curl -fsSL "https://api.github.com/repos/${repo}/releases/tags/${tag}" |
            jq -r --arg name "${asset}" '.assets[] | select(.name == $name) | .digest' | sed 's/^sha256://')"
        [ -n "${sha256}" ] && [ "${sha256}" != null ] || {
            echo "ai-tools: no digest for ${asset} of ${repo} ${tag}" >&2; exit 1
        }
    fi
    curl -fsSL -o "${file}" "https://github.com/${repo}/releases/download/${tag}/${asset}"
    echo "${sha256}  ${file}" | sha256sum -c -
}

install_codex() {
    local version="$1" tag triple sha256=""
    if [ "${version}" = latest ]; then
        tag="$(latest_tag openai/codex)"; version="${tag#rust-v}"
    else
        tag="rust-v${version}"; sha256="${PINNED[codex/${version}/${ARCH}]:-}"
        [ -n "${sha256}" ] || { echo "ai-tools: no pinned checksum for codex ${version}; use 'latest'" >&2; exit 1; }
    fi
    triple="$([ "${ARCH}" = amd64 ] && echo x86_64 || echo aarch64)-unknown-linux-musl"
    fetch openai/codex "${tag}" "codex-${triple}.tar.gz" "${sha256}" /tmp/codex.tar.gz
    tar -xzf /tmp/codex.tar.gz -C /tmp "codex-${triple}"
    install -m 0755 "/tmp/codex-${triple}" /usr/local/bin/codex
    rm -f /tmp/codex.tar.gz "/tmp/codex-${triple}"
    echo "ai-tools: codex ${version}"
}

install_opencode() {
    local version="$1" tag asset sha256=""
    if [ "${version}" = latest ]; then
        tag="$(latest_tag sst/opencode)"; version="${tag#v}"
    else
        tag="v${version}"; sha256="${PINNED[opencode/${version}/${ARCH}]:-}"
        [ -n "${sha256}" ] || { echo "ai-tools: no pinned checksum for opencode ${version}; use 'latest'" >&2; exit 1; }
    fi
    asset="opencode-linux-$([ "${ARCH}" = amd64 ] && echo x64 || echo arm64).tar.gz"
    fetch sst/opencode "${tag}" "${asset}" "${sha256}" /tmp/opencode.tar.gz
    tar -xzf /tmp/opencode.tar.gz -C /tmp opencode
    install -m 0755 /tmp/opencode /usr/local/bin/opencode
    rm -f /tmp/opencode.tar.gz /tmp/opencode
    echo "ai-tools: opencode ${version}"
}

# Anthropic's installer puts the binary into the remote user's ~/.local/bin, which is what lets
# it update itself; installed as root, every update would fail.
install_claude() {
    local version="$1"
    [ "${REMOTE_USER}" != root ] || { echo "ai-tools: Claude Code needs a remote user other than root" >&2; exit 1; }
    su - "${REMOTE_USER}" -c "curl -fsSL https://claude.ai/install.sh | bash -s -- '${version}'"
    ln -sf "${REMOTE_HOME}/.local/bin/claude" /usr/local/bin/claude
}

need curl jq tar
[ "${CODEX}" = none ] || install_codex "${CODEX}"
[ "${OPENCODE}" = none ] || install_opencode "${OPENCODE}"
[ "${CLAUDE}" = none ] || install_claude "${CLAUDE}"

install -d -o "${REMOTE_USER}" -g "$(id -gn "${REMOTE_USER}")" -m 0700 "${STATE}"
install -d -m 0755 "${SHARE}"
sed -e "s|@REMOTE_USER@|${REMOTE_USER}|g" "$(dirname "$0")/post-create.sh" >"${SHARE}/post-create.sh"
chmod 0755 "${SHARE}/post-create.sh"
install -m 0755 "$(dirname "$0")/ai-tools" /usr/local/bin/ai-tools
