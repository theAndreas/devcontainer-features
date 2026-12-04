# Dev Container Features

Two [Dev Container Features](https://containers.dev/implementors/features/) that keep logins and
secrets across rebuilds and across projects: each keeps its state in one named volume that every
dev container using the feature mounts.

| Feature | What it does |
|---|---|
| [`ai-tools`](src/ai-tools) | Installs the OpenAI Codex CLI, OpenCode and Grimoire, and optionally Claude Code through Anthropic's native installer. Keeps the logins of Claude Code, Codex, OpenCode and gh, and Grimoire's global skills, in the volume `devcontainer-ai-tools`. `ai-tools` shows what is installed and logged in. |
| [`devsecrets`](src/devsecrets) | Installs [fnox](https://fnox.jdx.dev/) and [age](https://age-encryption.org). Secrets are encrypted with an age key; the key and the encrypted secrets live in the volume `devcontainer-devsecrets`, and every interactive shell gets them as environment variables. `devsecrets set NAME` stores one. |

## Use

In `devcontainer.json`, beside the official features for Claude Code and gh:

```jsonc
"features": {
    "ghcr.io/anthropics/devcontainer-features/claude-code:1": {},
    "ghcr.io/devcontainers/features/github-cli:1": {},
    "ghcr.io/theandreas/devcontainer-features/ai-tools:1": {},
    "ghcr.io/theandreas/devcontainer-features/devsecrets:1": {}
}
```

Or in every dev container, through VS Code's user settings:

```jsonc
"dev.containers.defaultFeatures": {
    "ghcr.io/theandreas/devcontainer-features/ai-tools:1": {},
    "ghcr.io/theandreas/devcontainer-features/devsecrets:1": {}
}
```

Before the features are published, a project can use a copy of `src/<id>` as a local feature:
`"./ai-tools": {}` with the folder beside its `devcontainer.json`.

### ai-tools

| Option | Default | |
|---|---|---|
| `claude` | `none` | `stable`, `latest` or a version: Claude Code through Anthropic's native installer, in the remote user's `~/.local/bin`, so that it updates itself. `none` leaves Claude Code to the official feature. |
| `codex` | `latest` | `latest`, `0.174.0` or `none` |
| `opencode` | `latest` | `latest`, `2.4.4` or `none` |
| `grim` | `latest` | `latest`, `0.17.0` or `none`: [Grimoire](https://grimoire.rs), with `GRIM_HOME` in the volume |
| `grimPackages` | `ghcr.io/theandreas/agent-skills/implementation-loop:1` | comma-separated grim references the global config declares when the volume has none yet; `grim install --global` runs in every new container |

The state is in `/var/lib/ai-tools`: `CLAUDE_CONFIG_DIR`, `CODEX_HOME` and `GH_CONFIG_DIR` point
there, and `~/.config/opencode` and `~/.local/share/opencode` link there.

The feature brings no VS Code extension: a feature's extensions cannot depend on its options, so
each would come with its tool set to `none` too. VS Code's user settings name the ones wanted for
every dev container:

```json
"dev.containers.defaultExtensions": [
    "anthropic.claude-code",      // Claude Code
    "openai.chatgpt",             // Codex, with a CLI of its own
    "sst-dev.opencode",           // OpenCode
    "grimoire-rs.grimoire-vscode" // Grimoire
]
```

A package added with `grim add --global` in one container is in the shared config at once, and
for Claude Code, Codex and OpenCode at once too, as their directories are in the volume. The
shared skill pool `~/.agents/skills` belongs to the container: another container that is
already running gets it with `grim install --global`.

```sh
ai-tools                 # what is installed and logged in
ai-tools login codex     # claude, codex, opencode, gh
```

A project that keeps these logins in volumes of its own and sets `CLAUDE_CONFIG_DIR` itself (as
embedded-cpp-template does) competes with the feature for the variable: one of the two wins,
depending on the order the features are applied in, and the login lives there. Nothing breaks,
but a login may have to be made once more.

### devsecrets

| Option | Default | |
|---|---|---|
| `fnox` | `1.51.0` | the pinned release or `latest` |
| `age` | `1.4.0` | the pinned release or `latest` |

```sh
devsecrets set GITHUB_TOKEN     # asks for the value, hidden; or: ... | devsecrets set NAME
devsecrets list
devsecrets get GITHUB_TOKEN
devsecrets rm GITHUB_TOKEN
devsecrets purge                # the key and every secret, for good
```

A secret is in the environment of interactive shells (bash and zsh). VS Code reads the
environment for its server and extensions through an interactive login shell (`userEnvProbe`,
`loginInteractiveShell` by default), so after the first reconnect extensions see the secrets as
well; `"userEnvProbe": "none"` in `devcontainer.json` keeps them to the terminals. The key is a classic X25519 age key, not the post-quantum one
age 1.4 makes by default, which fnox 1.51 cannot read. The key is in the same volume as the secrets: the encryption keeps
them out of a backup or a copy of the config, not away from anyone who can read the volume.

## Checksums

Every download is checked against a SHA-256 before it is unpacked: a pinned version against the
sums in `install.sh`, `latest` against the digest GitHub records for the release asset. Codex,
OpenCode and grim default to `latest`; fnox and age stay pinned, as a change of their key
format can leave the secrets unreadable (age 1.4's post-quantum keys did, for fnox 1.51). A new
pinned version needs its sums for amd64 and arm64 in `PINNED`.

The pins of fnox and age are raised by a weekly pull request (`update-devsecrets.yaml`), and every
test run checks them again. A pin's checksum is that of a release asset that carries its
maintainers' signature, which GitHub cannot make: fnox's SLSA provenance, signed through Sigstore
by its release workflow at the tag, and age's [Sigsum proof](https://github.com/FiloSottile/age/blob/main/SIGSUM.md),
signed with Filippo Valsorda's keys. `latest` has the digest GitHub records, and nothing more.

ai-tools and devsecrets ask GitHub's API for each `latest`, which allows an address 60 requests
an hour. When the build's environment has a `GITHUB_TOKEN`, the requests carry it and fall under
its limit; a token GitHub refuses is dropped. The tests here put the job's token, which can only
read and expires with the job, into a base image that never leaves the runner. Do not do that with
a personal token: an `ENV` stays in the image's config, where `docker inspect` shows it to anyone
who gets the image, and in the environment of every process in the container.

## Test and release

```sh
npm install -g @devcontainers/cli
devcontainer features test --skip-scenarios --features devsecrets --base-image mcr.microsoft.com/devcontainers/base:ubuntu .
```

`.github/workflows/test.yaml` runs the same for both features on Ubuntu and Debian.
`.github/workflows/release.yaml`, started by hand, publishes each feature whose `version` is new to
`ghcr.io/<owner>/devcontainer-features/<id>`. A new package on ghcr.io is private: make it public
under the package's settings, or a dev container cannot pull it without a login.
