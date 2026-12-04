#!/usr/bin/env bash
#
# devsecrets: fnox and age from their GitHub releases, each checked against a SHA-256 before it is
# unpacked, the devsecrets command, and the shell hook that loads the secrets.

set -euo pipefail

FNOX="${FNOX:-1.51.0}"
AGE="${AGE:-1.4.0}"

REMOTE_USER="${_REMOTE_USER:-root}"
STORE=/var/lib/devsecrets

# The checksums of the pinned defaults. 'latest' takes the digest GitHub records for the asset.
declare -A PINNED=(
    [fnox/1.51.0/amd64]=8035a2284187a7bdeb357128edabf455bbb685145ed3dca6b4f3264f3a4d88fa
    [fnox/1.51.0/arm64]=a0f772d47161c885ca19ba143b3273ccea2dc9390668fc85a4fd9d708dbd49f9
    [age/1.4.0/amd64]=63d2f666efd5456eff86c956449ecb322f2b6eb6c5a5af4714ebb318650867cd
    [age/1.4.0/arm64]=2d6f8a8c3eb30f365103993601a71fce71e57eeccf6a4c43c42192f899eab436
)

ARCH="$(dpkg --print-architecture 2>/dev/null || uname -m)"
case "${ARCH}" in
    amd64 | x86_64) ARCH=amd64 ;;
    arm64 | aarch64) ARCH=arm64 ;;
    *) echo "devsecrets: no build for ${ARCH}" >&2; exit 1 ;;
esac

need() {
    local missing=()
    for tool in "$@"; do command -v "${tool}" >/dev/null || missing+=("${tool}"); done
    [ "${#missing[@]}" -eq 0 ] && return
    if command -v apt-get >/dev/null; then
        apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
            ca-certificates "${missing[@]}" && rm -rf /var/lib/apt/lists/*
    else
        echo "devsecrets: needs ${missing[*]}" >&2; exit 1
    fi
}

# GitHub's API on PATH of a repository: with GITHUB_TOKEN, when the build has one, under the
# token's rate limit rather than the 60 requests an hour an address gets without one. A token
# GitHub refuses, expired or for another host, does not fail the build: the request goes again
# without it.
api() {
    local url="https://api.github.com/repos/$1" out
    if [ -n "${GITHUB_TOKEN:-}" ]; then
        if out="$(curl -fsSL -H "Accept: application/vnd.github+json" \
            -H "Authorization: Bearer ${GITHUB_TOKEN}" "${url}")"; then
            printf '%s\n' "${out}"
            return
        fi
        echo "devsecrets: GitHub's API failed with GITHUB_TOKEN; once more without it" >&2
    fi
    curl -fsSL -H "Accept: application/vnd.github+json" "${url}"
}

latest_tag() {
    api "$1/releases/latest" | jq -r .tag_name
}

# Downloads ASSET of release TAG of REPO to FILE, and checks it against SHA256, or, when that is
# empty, against the digest GitHub records for the asset.
fetch() {
    local repo="$1" tag="$2" asset="$3" sha256="$4" file="$5"
    if [ -z "${sha256}" ]; then
        sha256="$(api "${repo}/releases/tags/${tag}" |
            jq -r --arg name "${asset}" '.assets[] | select(.name == $name) | .digest' | sed 's/^sha256://')"
        [ -n "${sha256}" ] && [ "${sha256}" != null ] || {
            echo "devsecrets: no digest for ${asset} of ${repo} ${tag}" >&2; exit 1
        }
    fi
    curl -fsSL -o "${file}" "https://github.com/${repo}/releases/download/${tag}/${asset}"
    echo "${sha256}  ${file}" | sha256sum -c -
}

# The pinned checksum of TOOL at VERSION, or a failure that says to use 'latest'.
pinned() {
    local sha256="${PINNED[$1/$2/${ARCH}]:-}"
    [ -n "${sha256}" ] || { echo "devsecrets: no pinned checksum for $1 $2; use 'latest'" >&2; exit 1; }
    echo "${sha256}"
}

install_fnox() {
    local version="$1" tag sha256="" triple
    if [ "${version}" = latest ]; then tag="$(latest_tag jdx/fnox)"; else tag="v${version}"; sha256="$(pinned fnox "${version}")"; fi
    triple="$([ "${ARCH}" = amd64 ] && echo x86_64 || echo aarch64)-unknown-linux-musl"
    fetch jdx/fnox "${tag}" "fnox-${triple}.tar.gz" "${sha256}" /tmp/fnox.tar.gz
    tar -xzf /tmp/fnox.tar.gz -C /tmp fnox
    install -m 0755 /tmp/fnox /usr/local/bin/fnox
    rm -f /tmp/fnox.tar.gz /tmp/fnox
    echo "devsecrets: fnox ${tag}"
}

install_age() {
    local version="$1" tag sha256=""
    if [ "${version}" = latest ]; then tag="$(latest_tag FiloSottile/age)"; else tag="v${version}"; sha256="$(pinned age "${version}")"; fi
    fetch FiloSottile/age "${tag}" "age-${tag}-linux-${ARCH}.tar.gz" "${sha256}" /tmp/age.tar.gz
    # Every binary of the release, the plugins among them, so that a post-quantum recipient
    # works once fnox reads such keys; devsecrets itself makes a classic one.
    tar -xzf /tmp/age.tar.gz -C /tmp age
    find /tmp/age -maxdepth 1 -type f -perm -u+x -exec install -m 0755 {} /usr/local/bin/ \;
    rm -rf /tmp/age.tar.gz /tmp/age
    echo "devsecrets: age ${tag}"
}

need curl jq tar
install_fnox "${FNOX}"
install_age "${AGE}"
install -m 0755 "$(dirname "$0")/devsecrets" /usr/local/bin/devsecrets

# The store, owned by the remote user, so that the empty volume takes that owner.
install -d -o "${REMOTE_USER}" -g "$(id -gn "${REMOTE_USER}")" -m 0700 "${STORE}"

# fnox's hook loads secrets in a directory that has a fnox config, or below one. An empty one
# at the root puts every directory below one, so that the global secrets are there everywhere.
[ -e /fnox.toml ] || printf '[secrets]\n' >/fnox.toml

# The hook for interactive shells: bash, which reads /etc/bash.bashrc without being a login
# shell, as a terminal of VS Code is not, and zsh.
hook() {
    cat <<EOF
# devsecrets: the secrets of fnox's global config as environment variables.
if [ -n "\${PS1:-}" ] && command -v fnox >/dev/null 2>&1; then
    eval "\$(fnox activate $1)"
    # The hook runs before each prompt; once now, so that the secrets are there from the start.
    _fnox_hook
fi
EOF
}
for rc in /etc/bash.bashrc /etc/bashrc; do
    [ -f "${rc}" ] && ! grep -q 'devsecrets:' "${rc}" && hook bash >>"${rc}"
done
if [ -d /etc/zsh ] && ! grep -qs 'devsecrets:' /etc/zsh/zshrc; then
    hook zsh >>/etc/zsh/zshrc
fi
exit 0
