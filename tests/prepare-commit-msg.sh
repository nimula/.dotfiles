#!/usr/bin/env bash

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/prepare-commit-msg-tests.XXXXXX")"
trap '
  if [ "$?" -ne 0 ]; then
    printf "Fixtures retained under: %s\n" "$TEST_ROOT" >&2
  else
    rm -rf "$TEST_ROOT"
  fi
' EXIT

mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/home" "$TEST_ROOT/repo"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
git -C "$TEST_ROOT/repo" init -q --template=
printf 'Staged fixture\n' > "$TEST_ROOT/repo/file.txt"
git -C "$TEST_ROOT/repo" add file.txt

cat > "$TEST_ROOT/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
output=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --output) output="$2"; shift 2 ;;
    *) shift ;;
  esac
done
cat >/dev/null
cp "$TEST_ROOT/response.json" "$output"
printf '200'
EOF
chmod +x "$TEST_ROOT/bin/curl"
ln -s "$BASH" "$TEST_ROOT/bin/bash"

run() {
  env -i PATH="$TEST_ROOT/bin:$PATH" HOME="$TEST_ROOT/home" \
    XDG_CONFIG_HOME="$TEST_ROOT/home/.config" TMPDIR="$TEST_ROOT" \
    GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_EDITOR=: \
    GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid \
    GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid \
    OPENAI_API_KEY=test-key AI_COMMIT_STRICT="$strict" TEST_ROOT="$TEST_ROOT" \
    "$@"
}

DESCRIPTION="preserve the complete generated commit message even when its subject exceeds eighty characters"
test "${#DESCRIPTION}" -gt 80
jq -n --arg description "$DESCRIPTION" '{
  status: "completed",
  output: [{type: "message", content: [{type: "output_text", text: ({
    type: "fix", scope: "git", description: $description,
    changes: ["preserve the first change", "preserve the second change"]
  } | tojson)}]}]
}' > "$TEST_ROOT/response.json"
printf 'fix(git): %s\n\n- preserve the first change\n- preserve the second change\n\n# Existing template\n' \
  "$DESCRIPTION" > "$TEST_ROOT/expected"

cd "$TEST_ROOT/repo"
failed=0
for strict in false true; do
  printf '# Existing template\n' > "$TEST_ROOT/message"
  if run "$BASH" "$REPO_ROOT/config/git/git-templates/hooks/prepare-commit-msg" \
    "$TEST_ROOT/message" > "$TEST_ROOT/output-$strict" 2>&1 && \
    cmp "$TEST_ROOT/expected" "$TEST_ROOT/message"; then
    printf 'PASS long subject and complete body retained with strict=%s\n' "$strict"
  else
    cat "$TEST_ROOT/output-$strict" >&2
    failed=1
  fi
done

run git -c core.hooksPath=/dev/null commit -q -m 'feat(api)!: add initial interface' \
  -m $'BREAKING CHANGE: replace the old interface\n  Update existing callers.\n\nCo-authored-by: Peer <peer@example.invalid>'
mkdir -p .git/hooks
cp "$REPO_ROOT/config/git/git-templates/hooks/prepare-commit-msg" .git/hooks/prepare-commit-msg
chmod +x .git/hooks/prepare-commit-msg

expected_lines=(
  "fix(git)!: $DESCRIPTION"
  '- preserve the first change'
  '- preserve the second change'
  'BREAKING CHANGE: replace the old interface'
  '  Update existing callers.'
  'Co-authored-by: Peer <peer@example.invalid>'
)
for trailer in 'Signed-off-by: Test <test@example.invalid>' 'Reviewed-by: Reviewer <reviewer@example.invalid>'; do
  printf '%s\n' "$trailer" > file.txt
  run git add file.txt
  if [[ "$trailer" == Signed-off-by:* ]]; then
    args=(--signoff)
  else
    args=(--trailer "$trailer")
  fi
  run git commit -q --amend --no-edit "${args[@]}" > "$TEST_ROOT/amend-output" 2>&1
  run git log -1 --format=%B > "$TEST_ROOT/amended-message"
  expected_lines+=("$trailer")
  for line in "${expected_lines[@]}"; do
    if ! grep -Fxq -- "$line" "$TEST_ROOT/amended-message"; then
      printf 'FAIL amended message is missing: %s\n' "$line" >&2
      failed=1
    fi
  done
done
if [ "$failed" -eq 0 ]; then
  printf 'PASS amend preserves breaking changes, co-authors and new signoff/review trailers\n'
fi
exit "$failed"
