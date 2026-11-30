#!/usr/bin/env bash

# Run with /bin/bash on macOS to cover the system Bash 3.2.
set -euo pipefail

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/setup-agents-tests.XXXXXX")
trap 'rm -rf "$TEST_ROOT"' EXIT
export TEST_GIT
TEST_GIT=$(command -v git)
command -v yq >/dev/null
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

mkdir -p "$TEST_ROOT/scripts" "$TEST_ROOT/config/agents" "$TEST_ROOT/bin" \
  "$TEST_ROOT/shims" "$TEST_ROOT/source/first" "$TEST_ROOT/source/nested/second"
cp "$TEST_DIR/../scripts/setup-agents.sh" "$TEST_DIR/../scripts/setup-codex.sh" \
  "$TEST_DIR/../scripts/codex-managed.awk" \
  "$TEST_DIR/../scripts/codex-utf8.awk" \
  "$TEST_DIR/../scripts/utils.sh" "$TEST_ROOT/scripts/"
cp "$TEST_DIR/../config/agents/AGENT-POLICIES.md" \
  "$TEST_DIR/../config/agents/ENGINEERING-GUIDELINES.md" "$TEST_ROOT/config/agents/"
cp -R "$TEST_DIR/../config/agents/codex" "$TEST_ROOT/config/agents/codex"
printf 'Test agent configuration\n' > "$TEST_ROOT/config/agents/POLICIES.md"
printf '%s\n' '---' 'name: first' '---' 'First skill.' > "$TEST_ROOT/source/first/SKILL.md"
printf '%s\n' '---' 'name: second' '---' 'Second skill.' > "$TEST_ROOT/source/nested/second/SKILL.md"
"$TEST_GIT" -C "$TEST_ROOT/source" init -q
"$TEST_GIT" -C "$TEST_ROOT/source" add .
"$TEST_GIT" -C "$TEST_ROOT/source" -c user.name=Test -c user.email=test@example.invalid \
  -c core.hooksPath=/dev/null commit -qm fixture

# Redirect the only remote operation to a local fixture; keep real Git for
# discovery, archives, and tree hashes used by the installation code.
cat > "$TEST_ROOT/shims/git" <<'EOF'
#!/bin/bash
if [ "$1" = clone ]; then
  exec "$TEST_GIT" clone -q "$TEST_SOURCE" "$5"
fi
exec "$TEST_GIT" "$@"
EOF
chmod +x "$TEST_ROOT/shims/git"
export TEST_SOURCE="$TEST_ROOT/source"

run_setup() {
  env HOME="$TEST_ROOT/$1" CODEX_HOME="$TEST_ROOT/$1/.codex" PATH="$TEST_ROOT/shims:$PATH" \
    DRY_RUN=false VERBOSE=false DEBUG=false \
    "$BASH" "$TEST_ROOT/scripts/setup-agents.sh"
}

printf 'https://github.com/test/skills.git\n' > "$TEST_ROOT/config/agents/skills.list"
run_setup all
test -f "$TEST_ROOT/all/.codex/AGENTS.md"
test -f "$TEST_ROOT/all/.agents/skills/first/SKILL.md"
test -f "$TEST_ROOT/all/.agents/skills/second/SKILL.md"
test "$(yq -r '.skills | length' "$TEST_ROOT/all/.agents/.skill-lock.json")" = 2
echo 'PASS repository-only entry installs all skills'

printf 'https://github.com/test/skills.git|nested/second/SKILL.md|first\n' \
  > "$TEST_ROOT/config/agents/skills.list"
run_setup selected
test -f "$TEST_ROOT/selected/.agents/skills/first/SKILL.md"
test -f "$TEST_ROOT/selected/.agents/skills/second/SKILL.md"
echo 'PASS explicit paths and bare names preserve multiple arguments'

# A repository-only entry after a selective entry must not reuse its paths.
printf '%s\n' 'https://github.com/test/skills.git|first' \
  'https://github.com/test/skills.git' > "$TEST_ROOT/config/agents/skills.list"
run_setup mixed
test -f "$TEST_ROOT/mixed/.agents/skills/second/SKILL.md"
echo 'PASS repository-only entry resets requested paths'

expect_failure() {
  local name="$1" pattern="$2"
  if run_setup "$name" > "$TEST_ROOT/$name.log" 2>&1; then
    echo "FAIL $name unexpectedly succeeded" >&2
    exit 1
  fi
  grep -Fq "$pattern" "$TEST_ROOT/$name.log" || { cat "$TEST_ROOT/$name.log" >&2; exit 1; }
}

printf 'https://github.com/test/skills.git|first\n' > "$TEST_ROOT/config/agents/skills.list"

# A same-named directory without a lock entry is user-owned and must survive.
mkdir -p "$TEST_ROOT/handmade/.agents/skills/first"
printf 'mine\n' > "$TEST_ROOT/handmade/.agents/skills/first/SKILL.md"
printf 'notes\n' > "$TEST_ROOT/handmade/.agents/skills/first/notes.md"
expect_failure handmade "$TEST_ROOT/handmade/.agents/skills/first"
grep -qx mine "$TEST_ROOT/handmade/.agents/skills/first/SKILL.md"
test -f "$TEST_ROOT/handmade/.agents/skills/first/notes.md"
echo 'PASS unrecorded same-named skill is kept'

# A lock path that is not a regular file fails before anything is installed.
mkdir -p "$TEST_ROOT/lockdir/.agents/.skill-lock.json"
expect_failure lockdir 'not a regular file'
test ! -e "$TEST_ROOT/lockdir/.agents/skills/first"
echo 'PASS non-file lock path is rejected'

# An upstream chmod +x alone must reach the installed copy.
printf '#!/bin/sh\n' > "$TEST_ROOT/source/first/run.sh"
commit_source() {
  "$TEST_GIT" -C "$TEST_ROOT/source" add .
  "$TEST_GIT" -C "$TEST_ROOT/source" -c user.name=Test -c user.email=test@example.invalid \
    -c core.hooksPath=/dev/null commit -qm "$1"
}
commit_source script
run_setup modes > /dev/null
test ! -x "$TEST_ROOT/modes/.agents/skills/first/run.sh"
chmod +x "$TEST_ROOT/source/first/run.sh"
commit_source chmod
run_setup modes > /dev/null
test -x "$TEST_ROOT/modes/.agents/skills/first/run.sh"
echo 'PASS mode-only upstream change updates the installed skill'

# Concurrent installs of different skills keep both lock entries.
mkdir -p "$TEST_ROOT/other"
cp -R "$TEST_ROOT/scripts" "$TEST_ROOT/config" "$TEST_ROOT/bin" "$TEST_ROOT/other/"
printf 'https://github.com/test/skills.git|nested/second/SKILL.md\n' \
  > "$TEST_ROOT/other/config/agents/skills.list"
for attempt in 1 2 3 4 5; do
  home="$TEST_ROOT/concurrent-$attempt"
  for root in "$TEST_ROOT" "$TEST_ROOT/other"; do
    env HOME="$home" CODEX_HOME="$root/codex-$attempt" PATH="$TEST_ROOT/shims:$PATH" \
      DRY_RUN=false VERBOSE=false DEBUG=false \
      "$BASH" "$root/scripts/setup-agents.sh" > /dev/null &
  done
  wait
  test "$(yq -r '.skills | length' "$home/.agents/.skill-lock.json")" = 2
  test ! -e "$home/.agents/.skill-lock.json.lockd"
done
echo 'PASS concurrent installs keep every lock entry'

mkdir -p "$TEST_ROOT/empty-source"
export TEST_SOURCE="$TEST_ROOT/empty-source"
"$TEST_GIT" -C "$TEST_SOURCE" init -q
printf 'https://github.com/test/skills.git\n' > "$TEST_ROOT/config/agents/skills.list"
if run_setup empty > "$TEST_ROOT/empty.log" 2>&1; then
  echo 'FAIL empty repository unexpectedly succeeded' >&2
  exit 1
fi
grep -q 'No agent skills found' "$TEST_ROOT/empty.log"
if grep -q 'unbound variable' "$TEST_ROOT/empty.log"; then
  cat "$TEST_ROOT/empty.log" >&2
  exit 1
fi
echo 'PASS empty repository reports the intended error'
