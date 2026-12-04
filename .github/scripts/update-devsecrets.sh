#!/usr/bin/env bash
#
# Raises the pinned fnox and age of devsecrets to their latest releases: the defaults in
# install.sh, devcontainer-feature.json and README.md, and the checksums in install.sh. Each
# checksum is computed from the downloaded asset, must match the digest GitHub records for it, and
# the asset must carry its maintainers' signature, which GitHub cannot make: fnox's SLSA provenance,
# signed through Sigstore by fnox's release workflow at the tag, and age's Sigsum proof, signed
# with Filippo Valsorda's keys and logged in a public log. When anything changed, the feature's
# patch version goes up by one.
#
# Prints a Markdown list of the changes, nothing when the pins are current.
#
# With --check, it changes nothing and checks the current pins the same way: every checksum in
# install.sh must be that of the signed release asset.
#
# Needs curl, jq, gh 2.49 or later (gh attestation) logged in or with GH_TOKEN, and sigsum-verify
# on PATH or Go to install it.

set -euo pipefail
# Command substitutions stop at a failure too, as every checksum comes out of one.
shopt -s inherit_errexit

cd "$(dirname "$0")/../.."
INSTALL=src/devsecrets/install.sh
FEATURE=src/devsecrets/devcontainer-feature.json
README=README.md

# age's signing keys and Sigsum policy, as https://github.com/FiloSottile/age/blob/main/SIGSUM.md
# gives them, and the sigsum-verify it names.
AGE_KEYS='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM1WpnEswJLPzvXJDiswowy48U+G+G1kmgwUE2eaRHZG
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAz2WM5CyPLqiNjk7CLl4roDXwKhQ0QExXLebukZEZFS'
AGE_POLICY=sigsum-generic-2025-1
SIGSUM_VERIFY=sigsum.org/sigsum-go/cmd/sigsum-verify@v0.13.1

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
# Where sigsum-verify goes when it has to be installed; on PATH for every subshell.
PATH="${TMP}/bin:${PATH}"

api() {
    curl -fsSL -H "Accept: application/vnd.github+json" \
        ${GITHUB_TOKEN:+-H "Authorization: Bearer ${GITHUB_TOKEN}"} "https://api.github.com/repos/$1"
}

# Succeeds when FILE, ASSET of release TAG of TOOL, carries its maintainers' signature.
signed() {
    local tool="$1" tag="$2" asset="$3" file="$4"
    case "${tool}" in
        fnox)
            # SLSA provenance, signed through Sigstore by fnox's release workflow at the tag, on
            # a runner GitHub hosts.
            gh attestation verify "${file}" --repo jdx/fnox \
                --signer-workflow jdx/fnox/.github/workflows/release.yml \
                --source-ref "refs/tags/${tag}" --deny-self-hosted-runners >&2
            ;;
        age)
            if ! command -v sigsum-verify >/dev/null; then
                GOBIN="${TMP}/bin" go install "${SIGSUM_VERIFY}" >&2
            fi
            curl -fsSL -o "${TMP}/proof" \
                "https://github.com/FiloSottile/age/releases/download/${tag}/${asset}.proof"
            printf '%s\n' "${AGE_KEYS}" >"${TMP}/age-keys.pub"
            sigsum-verify -k "${TMP}/age-keys.pub" -P "${AGE_POLICY}" "${TMP}/proof" <"${file}" >&2
            ;;
    esac
}

# The SHA-256 of ASSET of release TAG of TOOL, released in REPO: computed from the download,
# checked against the digest GitHub records, which it must record, and against the signature.
checksum() {
    local tool="$1" repo="$2" tag="$3" asset="$4" sha256 digest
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
    if ! signed "${tool}" "${tag}" "${asset}" "${TMP}/asset"; then
        echo "update-devsecrets: ${asset} of ${repo} ${tag} carries no valid signature of its maintainers" >&2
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

# Checks the current pins of TOOL, released in REPO, as an update checks new ones.
check() {
    local tool="$1" repo="$2" version tag arch sha256 pinned
    version="$(jq -r --arg tool "${tool}" '.options[$tool].default' "${FEATURE}")"
    tag="v${version}"
    for arch in amd64 arm64; do
        sha256="$(checksum "${tool}" "${repo}" "${tag}" "$(asset "${tool}" "${tag}" "${arch}")")"
        pinned="$(sed -n "s|^    \[${tool}/${version//./\\.}/${arch}\]=\([0-9a-f]*\)$|\1|p" "${INSTALL}")"
        if [ "${sha256}" != "${pinned}" ]; then
            echo "update-devsecrets: ${tool} ${version} ${arch} is ${sha256}, install.sh pins '${pinned}'" >&2
            exit 1
        fi
    done
    echo "update-devsecrets: ${tool} ${version}: checksums and signatures check out" >&2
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
        sha256="$(checksum "${tool}" "${repo}" "${tag}" "$(asset "${tool}" "${tag}" "${arch}")")"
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

if [ "${1:-}" = --check ]; then
    check fnox jdx/fnox
    check age FiloSottile/age
    exit 0
fi

update fnox jdx/fnox FNOX
update age FiloSottile/age AGE

if "${changed}"; then
    version="$(jq -r .version "${FEATURE}")"
    next="${version%.*}.$((${version##*.} + 1))"
    sed -i "s|^    \"version\": \"${version//./\\.}\",$|    \"version\": \"${next}\",|" "${FEATURE}"
    [ "$(jq -r .version "${FEATURE}")" = "${next}" ]
fi
