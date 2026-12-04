#!/usr/bin/env bash
# Run by `devcontainer features test`: the feature with its defaults on the test image.
set -e
source dev-container-features-test-lib

check "codex runs" codex --version
check "opencode runs" opencode --version
check "ai-tools runs" ai-tools status
check "state belongs to the user" test -O "${AI_TOOLS_STATE}"
check "Claude Code's state is in the volume" test "${CLAUDE_CONFIG_DIR}" = /var/lib/ai-tools/claude

reportResults
