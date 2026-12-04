#!/usr/bin/env bash
#
# Raises the pinned fnox and age of devsecrets to their latest releases: the defaults in
# install.sh, devcontainer-feature.json and README.md, and the checksums in install.sh. Each
# checksum is computed from the downloaded asset and must match the digest GitHub records for it:
# both come from GitHub, so they hold what GitHub served then, not that the maintainer built it.
# When anything changed, the feature's patch version goes up by one.
#
# Prints a Markdown list of the changes, nothing when the pins are current.

set -euo pipefail

cd "$(dirname "$0")/../.."
INSTALL=src/devsecrets/install.sh
FEATURE=src/devsecrets/devcontainer-feature.json
README=README.md

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

api() {
    curl -fsSL -H "Accept: application/vnd.github+json" \
        ${GITHUB_TOKEN:+-H "Authorization: Bearer ${GITHUB_TOKEN}"} "https://api.github.com/repos/$1"
}

# The SHA-256 of ASSET of release TAG of REPO: computed from the download, and checked against the
# digest GitHub records, which it must record.
checksum() {
    local repo="$1" tag="$2" asset="$3" sha256 digest
    curl -fsSL -o "${TMP}/asset" "https://github.com/${repo}/releases/download/${tag}/${asset}"
    sha256="$(sha256sum "${TMP}/asset" | cut -d' ' -f1)"
    digest="$(api "${repo}/releases/tags/${tag}" |
        jq -r --arg name "${asset}" '.assets[] | select(.name == $name) | .digest // empty' | sed 's/^sha256://')"
    if [ -z "${digest}" ]; then
        echo "update-devsecrets: GitHub records no digest for ${asset} of ${repo} ${tag}" >&2
        exit 1
    elif [ "${digest}" != "${sha256}" ]; then
        echo "update-devsecrets: ${asset} of ${repo} ${tag} is ${sha256}, GitHub records ${digest}" >&2
        exit 1
    fi
    echo "${sha256}"
}

# The asset of TOOL at TAG for ARCH (amd64 or arm64), named as install.sh names it.
asset() {
    case "$1" in
        fnox) echo "fnox-$([ "$3" = amd64 ] && echo x86_64 || echo aarch64)-unknown-linux-musl.tar.gz" ;;
        age) echo "age-$2-linux-$3.tar.gz" ;;
    esac
}

changed=false

# Raises TOOL, released in REPO, whose version install.sh reads from VAR.
update() {
    local tool="$1" repo="$2" var="$3" old tag new arch sha256 re
    old="$(jq -r --arg tool "${tool}" '.options[$tool].default' "${FEATURE}")"
    tag="$(api "${repo}/releases/latest" | jq -r .tag_name)"
    new="${tag#v}"
    [ "${new}" != "${old}" ] || return 0
    # A release GitHub marks as latest may be older, a backport for instance: never go back.
    if [ "$(printf '%s\n' "${old}" "${new}" | sort -V | tail -n1)" != "${new}" ]; then
        echo "update-devsecrets: ${repo} marks ${tag} as latest, older than ${old}; kept ${old}" >&2
        return 0
    fi

    re="${old//./\\.}"
    for arch in amd64 arm64; do
        sha256="$(checksum "${repo}" "${tag}" "$(asset "${tool}" "${tag}" "${arch}")")"
        sed -i "s|^\(    \[${tool}/\)${re}/${arch}\]=[0-9a-f]*$|\1${new}/${arch}]=${sha256}|" "${INSTALL}"
    done
    sed -i "s|^${var}=\"\${${var}:-${re}}\"$|${var}=\"\${${var}:-${new}}\"|" "${INSTALL}"
    sed -i "/^        \"${tool}\": {/,/^        }/ s|\"${re}\"|\"${new}\"|g" "${FEATURE}"
    sed -i "s/^| \`${tool}\` | \`${re}\` |/| \`${tool}\` | \`${new}\` |/" "${README}"

    # Every place must now name the new version, and none the old one.
    grep -q "^${var}=\"\${${var}:-${new}}\"$" "${INSTALL}"
    [ "$(grep -c "^    \[${tool}/${new//./\\.}/" "${INSTALL}")" -eq 2 ]
    [ "$(jq -r --arg tool "${tool}" '.options[$tool].default' "${FEATURE}")" = "${new}" ]
    grep -q "^| \`${tool}\` | \`${new}\` |" "${README}"
    if grep -q "${tool}/${re}/" "${INSTALL}"; then exit 1; fi

    echo "- ${tool} ${old} → ${new} ([release notes](https://github.com/${repo}/releases/tag/${tag}))"
    changed=true
}

update fnox jdx/fnox FNOX
update age FiloSottile/age AGE

if "${changed}"; then
    version="$(jq -r .version "${FEATURE}")"
    next="${version%.*}.$((${version##*.} + 1))"
    sed -i "s|^    \"version\": \"${version//./\\.}\",$|    \"version\": \"${next}\",|" "${FEATURE}"
    [ "$(jq -r .version "${FEATURE}")" = "${next}" ]
fi
