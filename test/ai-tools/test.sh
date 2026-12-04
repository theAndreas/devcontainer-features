#!/usr/bin/env bash
# Run by `devcontainer features test`: the feature with its defaults on the test image.
set -e
source dev-container-features-test-lib

check "codex runs" codex --version
check "opencode runs" opencode --version
check "ai-tools runs" ai-tools status
check "state belongs to the user" test -O "${AI_TOOLS_STATE}"
check "Claude Code's state is in the volume" test "${CLAUDE_CONFIG_DIR}" = /var/lib/ai-tools/claude
check "grim runs" grim --version
# post-create.sh is not run by `devcontainer features test`; run it, then check what grim installed.
/usr/local/share/ai-tools/post-create.sh
check "the default skill for Claude Code" test -s "${CLAUDE_CONFIG_DIR}/skills/implementation-loop/SKILL.md"
check "its agent for Claude Code" test -s "${CLAUDE_CONFIG_DIR}/agents/fresh-reviewer.md"
check "its agent for Codex" test -s "${CODEX_HOME}/agents/fresh-reviewer.toml"
check "its agent for OpenCode" test -s "${HOME}/.config/opencode/agents/fresh-reviewer.md"
check "the skill in the shared pool" test -s "${HOME}/.agents/skills/implementation-loop/SKILL.md"

reportResults
