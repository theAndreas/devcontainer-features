#!/usr/bin/env bash
# Run by `devcontainer features test`: a secret goes in, is encrypted, and comes back out.
set -e
source dev-container-features-test-lib

devsecrets setup
check "fnox runs" fnox --version
check "age runs" age --version
check "the key is private" bash -c 'test "$(stat -c %a "${DEVSECRETS_STORE}/age.txt")" = 600'
check "fnox's config links to the store" test -L "${HOME}/.config/fnox"
echo "s3cret-value" | devsecrets set DEVSECRETS_TEST
check "the value is not in plain text" bash -c '! grep -q s3cret-value "${DEVSECRETS_STORE}/config.toml"'
check "the value comes back" bash -c 'test "$(devsecrets get DEVSECRETS_TEST)" = s3cret-value'
check "an interactive shell has it" bash -c 'cd /tmp && test "$(bash -ic "printf %s \\"\\$DEVSECRETS_TEST\\"" 2>/dev/null)" = s3cret-value'
devsecrets rm DEVSECRETS_TEST
check "purge deletes the key" bash -c 'devsecrets purge --confirm && test ! -e "${DEVSECRETS_STORE}/age.txt"'

reportResults
