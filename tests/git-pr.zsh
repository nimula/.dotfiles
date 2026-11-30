#!/usr/bin/env zsh
# Regression tests for bin/git-pr using local remotes and stub gh/curl/pass.
set -euo pipefail

REPO_ROOT="${0:A:h:h}"
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf "$TEST_ROOT"' EXIT

STUB_DIR="$TEST_ROOT/stubs"
LOG="$TEST_ROOT/calls.log"
mkdir -p "$STUB_DIR"

cat > "$STUB_DIR/gh" <<'EOF'
#!/bin/sh
printf 'gh %s\n' "$*" >> "$TEST_LOG"
case "$1 $2" in
  "auth status") [ "${TEST_GH_AUTHED:-0}" = 1 ] ;;
  "pr create") echo "https://github.com/o/r/pull/7" ;;
  "pr view") [ -n "${TEST_REVIEWS:-}" ] && printf '%s\n' "$TEST_REVIEWS"; exit 0 ;;
  *) exit 0 ;;
esac
EOF
cat > "$STUB_DIR/curl" <<'EOF'
#!/bin/sh
printf 'curl %s\n' "$*" >> "$TEST_LOG"
printf '{"choices":[{"message":{"content":"feat: stub"}}]}\n200\n'
EOF
printf '#!/bin/sh\nexit 1\n' > "$STUB_DIR/pass"
chmod +x "$STUB_DIR"/*

export TEST_LOG="$LOG"
export PATH="$STUB_DIR:$REPO_ROOT/bin:$PATH"
unset OPENAI_API_KEY GIT_PR_CLI SSH_CONNECTION 2>/dev/null || true

fail() { print -r -- "FAIL: $*" >&2; exit 1; }

new_repo() {
  local dir="$TEST_ROOT/$1"
  git init -q --bare "$dir.origin"
  git init -q -b main "$dir"
  cd "$dir"
  git config user.email t@example.com
  git config user.name t
  git commit -q --allow-empty -m init
  git remote add origin "$dir.origin"
  git push -q origin main
  git switch -q -c feature
  git commit -q --allow-empty -m "fix: thing"
  : > "$LOG"
}

origin_has_feature() {
  git --git-dir="$PWD.origin" show-ref --verify --quiet refs/heads/feature
}

# .env is parsed, not executed, and only OPENAI_API_KEY is taken from it.
new_repo env
print -r -- 'touch pwned' > .env
print -r -- 'export OPENAI_API_KEY="sk-test"' >> .env
TEST_GH_AUTHED=1 git-pr create -n >/dev/null 2>&1 || fail ".env: create failed"
[[ ! -e pwned ]] || fail ".env: shell command executed"
grep -q 'Bearer sk-test' "$LOG" || fail ".env: OPENAI_API_KEY not read"

# Dry run neither logs in, calls the API, nor pushes.
new_repo dry
OPENAI_API_KEY=sk-test git-pr create -n --dry-run >/dev/null 2>&1 || fail "dry-run: failed"
! grep -q 'auth login' "$LOG" || fail "dry-run: called gh auth login"
! grep -q '^curl' "$LOG" || fail "dry-run: called curl"
! origin_has_feature || fail "dry-run: pushed branch"

# Custom labels load under Zsh.
new_repo labels
print -r -- 'fix:bug' > .pr-labels
TEST_GH_AUTHED=1 git-pr create -n --dry-run >"$TEST_ROOT/out" 2>&1 || { cat "$TEST_ROOT/out"; fail ".pr-labels: failed"; }

# Azure fails before pushing.
new_repo az
if GIT_PR_CLI=az git-pr create -n >/dev/null 2>&1; then fail "az: succeeded"; fi
! origin_has_feature || fail "az: pushed branch"

# A summary in an unexpected format keeps the existing PR body.
new_repo summary
reviews='{"reviews":[{"author":{"login":"gemini-code-assist"},"body":"## Summary of Changes\nstuff"}],"comments":[]}'
if TEST_GH_AUTHED=1 TEST_REVIEWS="$reviews" git-pr summary 7 >/dev/null 2>&1; then
  fail "summary: succeeded with empty extraction"
fi
! grep -q 'pr edit' "$LOG" || fail "summary: edited PR body"

print "git-pr tests passed"
