#!/usr/bin/env bash

set -euo pipefail

repository=$(cd "$(dirname "$0")/.." && pwd)
test_root=$(mktemp -d "${TMPDIR:-/tmp}/setup-dev-container-tests.XXXXXX")
checkout="$test_root/dotfiles checkout"
shims="$test_root/shims"
export TEST_GIT TEST_YQ TEST_SKILL_REPO
TEST_GIT=$(command -v git)
TEST_YQ=$(command -v yq)
TEST_SKILL_REPO="$test_root/skill"

cleanup() {
  local status=$?
  if [ "$status" -ne 0 ] && [ -f "$test_root/output" ]; then
    cat "$test_root/output" >&2
  fi
  rm -rf "$test_root"
}
trap cleanup EXIT

mkdir -p "$shims" "$checkout/scripts" "$checkout/bin" "$checkout/config/ssh" "$TEST_SKILL_REPO"
cp "$repository/install.sh" "$checkout/"
cp "$repository/scripts/"setup*.sh "$repository/scripts/utils.sh" \
  "$repository/scripts/"codex-*.awk "$checkout/scripts/"
mkdir -p "$checkout/config/agents/codex/agents" "$checkout/config/zsh"
cp "$repository/config/agents/AGENT-POLICIES.md" \
  "$repository/config/agents/ENGINEERING-GUIDELINES.md" "$checkout/config/agents/"
cp "$repository/config/agents/codex/ORCHESTRATE.md" \
  "$repository/config/agents/codex/config.toml" "$checkout/config/agents/codex/"
cp "$repository/config/agents/codex/agents/"*.toml "$checkout/config/agents/codex/agents/"
for config in .zshrc .zprofile .zimrc .p10k.zsh; do
  cp "$repository/config/zsh/$config" "$checkout/config/zsh/"
done
touch "$checkout/config/ssh/_commons.conf"
printf 'https://github.com/test/dev-container-skill.git\n' > "$checkout/config/agents/skills.list"
printf '%s\n' '---' 'name: fixture-skill' '---' 'Fixture skill.' > "$TEST_SKILL_REPO/SKILL.md"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
git -C "$TEST_SKILL_REPO" init -q
git -C "$TEST_SKILL_REPO" add SKILL.md
git -C "$TEST_SKILL_REPO" -c user.name=Test -c user.email=test@example.invalid \
  -c core.hooksPath=/dev/null commit -qm fixture

# Use a controlled PATH so the host's zsh, yq, and package managers cannot leak in.
for command in awk bash cat chmod cmp cp cut date diff dirname env find grep ln mkdir mktemp mv od rm sed sh sort tar touch; do
  ln -s "$(command -v "$command")" "$shims/$command"
done

cat > "$shims/uname" <<'EOF'
#!/bin/bash
case "${1:-}" in
  -m) printf '%s\n' "$TEST_ARCH" ;;
  *) printf '%s\n' "$TEST_PLATFORM" ;;
esac
EOF

cat > "$shims/git" <<'EOF'
#!/bin/bash
set -euo pipefail
if [ "$1" = -C ] && [ "$3" = pull ]; then
  printf 'pull\n' >> "$TEST_LOG"
  test "$TEST_FAIL_PULL" = false
elif [ "$1" = clone ]; then
  test "$4" = https://github.com/test/dev-container-skill.git
  printf 'skills\n' >> "$TEST_LOG"
  exec "$TEST_GIT" clone -q "$TEST_SKILL_REPO" "$5"
else
  exec "$TEST_GIT" "$@"
fi
EOF

cat > "$shims/curl" <<'EOF'
#!/bin/bash
set -euo pipefail

stub_installer() {
  printf '%s\n' 'set -eu' "$2" \
    'test "$dest" = "$HOME/.local/bin"' \
    'case ":$PATH:" in *":$dest:"*) ;; *) exit 1 ;; esac' \
    'mkdir -p "$dest"' \
    "printf '%s\\n' '#!/bin/sh' 'echo $1 fixture' > \"\$dest/$1\"" \
    "chmod +x \"\$dest/$1\""
}

case "$2" in
  */yq_linux_amd64|*/yq_linux_arm64)
    printf 'download %s\n' "${2##*/}" >> "$TEST_LOG"
    cp "$TEST_YQ" "$4"
    ;;
  */rtk/refs/heads/master/install.sh)
    printf 'rtk\n' >> "$TEST_LOG"
    if [ "$TEST_FAIL_RTK" = true ]; then exit 22; fi
    stub_installer rtk 'dest=$RTK_INSTALL_DIR'
    ;;
  https://chatgpt.com/codex/install.sh)
    printf 'codex\n' >> "$TEST_LOG"
    stub_installer codex 'test "$CODEX_NON_INTERACTIVE" = 1; dest=$CODEX_INSTALL_DIR'
    ;;
  https://herdr.dev/install.sh)
    printf 'herdr\n' >> "$TEST_LOG"
    stub_installer herdr 'dest=$HERDR_INSTALL_DIR'
    ;;
  */zimfw/releases/latest/download/zimfw.zsh)
    printf 'zim download\n' >> "$TEST_LOG"
    printf ':\n' > "$4"
    ;;
  *) printf 'Unexpected download: %s\n' "$*" >&2; exit 1 ;;
esac
EOF

cat > "$test_root/zsh" <<'EOF'
#!/bin/bash
set -euo pipefail
if [ "$1" = -c ]; then
  printf '%s\n' "${ZDOTDIR:-$HOME}" >&3
  exit 0
fi
test "$1" = "$ZIM_HOME/zimfw.zsh"
test -s "$1"
grep -q 'zmodule git' "${ZDOTDIR:-$HOME}/.zimrc"
printf 'zim %s\n' "$2" >> "$TEST_LOG"
if [ "$2" = install ]; then touch "$ZIM_HOME/init.zsh"; fi
EOF

cat > "$shims/apt-get" <<'EOF'
#!/bin/bash
printf 'Forbidden command: %s\n' "$0" >&2
exit 1
EOF
for command in yum sudo chsh; do ln -s "$shims/apt-get" "$shims/$command"; done
chmod +x "$shims/uname" "$shims/git" "$shims/curl" "$shims/apt-get" "$test_root/zsh"

prepare_case() {
  case_home="$test_root/$1"
  case_bin="$case_home/bin"
  log="$case_home/calls"
  mkdir -p "$case_bin"
  touch "$log"
}

run_setup() {
  local script="$1"
  shift
  env -u ZDOTDIR HOME="$case_home" PATH="$case_bin:$shims" SHELL=/bin/bash \
    INSTALL_DIR="$checkout" CODEX_HOME="$case_home/codex-config" \
    XDG_CONFIG_HOME="$case_home/.config" XDG_DATA_HOME="$case_home/.local/share" \
    ${test_zdotdir:+"ZDOTDIR=$test_zdotdir"} DOTFILES_YQ="${test_yq_override:-}" \
    DRY_RUN="${test_dry_run:-false}" VERBOSE=false DEBUG=false SKIP_PKG_INSTALL=false \
    REMOTE_CONTAINERS="${test_remote_containers:-false}" \
    GIT_CONFIG_GLOBAL="$case_home/.gitconfig" TEST_LOG="$log" \
    TEST_ARCH="${test_arch:-x86_64}" TEST_PLATFORM="${test_platform:-Linux}" \
    TEST_FAIL_RTK="${test_fail_rtk:-false}" TEST_FAIL_PULL="${test_fail_pull:-false}" \
    "$BASH" "$checkout/$script" "$@" > "$test_root/output" 2>&1
}

assert_tools() {
  local tool
  for tool in rtk codex herdr; do
    test "$("$case_home/.local/bin/$tool" --version)" = "$tool fixture"
  done
}

assert_agents() {
  test -f "$case_home/codex-config/AGENTS.md"
  test -f "$case_home/codex-config/agents/explorer.toml"
  test -f "$case_home/.agents/skills/fixture-skill/SKILL.md"
  test "$("$TEST_YQ" -r '.skills | length' "$case_home/.agents/.skill-lock.json")" = 1
}

prepare_case fresh-zsh
ln -s "$test_root/zsh" "$case_bin/zsh"
test_zdotdir="$case_home/zsh config" test_arch=aarch64 run_setup install.sh -c
assert_tools
assert_agents
grep -Fxq 'download yq_linux_arm64' "$log"
grep -Fxq 'zim install' "$log"
test -L "$case_home/zsh config/.zshrc"
test -L "$case_home/.p10k.zsh"
test -f "$case_home/zsh config/.zim/init.zsh"
cp "$case_home/.agents/.skill-lock.json" "$case_home/old-lock"
test_zdotdir="$case_home/zsh config" run_setup install.sh --dev-container
test "$(grep -Fxc 'zim download' "$log")" = 1
test "$(grep -Fc 'download yq_' "$log")" = 1
test "$(grep -c '^skip_global_compinit=1$' "$case_home/zsh config/.zshenv")" = 1
cmp "$case_home/old-lock" "$case_home/.agents/.skill-lock.json"
printf 'PASS install and rerun with zsh and initially missing yq\n'

if real_zsh=$(command -v zsh); then
  prepare_case zshenv-zdotdir
  ln -s "$real_zsh" "$case_bin/zsh"
  ln -s "$TEST_YQ" "$case_bin/yq"
  cat > "$case_home/.zshenv" <<'EOF'
ZDOTDIR="$HOME/zsh config"
print -r -- 'Startup output from .zshenv'
printf 'zsh startup\n' >> "$TEST_LOG"
EOF
  run_setup scripts/setup.sh -cd
  test ! -s "$log"
  run_setup scripts/setup.sh -cs
  test -L "$case_home/zsh config/.zshrc"
  test -L "$case_home/zsh config/.zprofile"
  test -L "$case_home/zsh config/.zimrc"
  test -f "$case_home/zsh config/.zim/zimfw.zsh"
  env -u ZDOTDIR HOME="$case_home" TEST_LOG="$log" \
    "$real_zsh" -c '(( skip_global_compinit == 1 ))' >/dev/null
  test ! -e "$case_home/.zim"
  printf 'PASS actual Zsh resolves ZDOTDIR from .zshenv without sourcing it in preview\n'
else
  printf 'SKIP ZDOTDIR startup test requires zsh\n'
fi

prepare_case no-zsh
ln -s "$TEST_YQ" "$case_bin/custom-yq"
test_yq_override="$case_bin/custom-yq" test_remote_containers=true run_setup scripts/setup.sh --dev-container
assert_tools
assert_agents
test ! -e "$case_home/.zshrc"
test ! -e "$case_home/.zim"
test ! -e "$case_home/.vimrc"
printf '%s\n' rtk codex herdr skills | cmp - "$log"
printf 'PASS long option installs without zsh and uses an existing yq override\n'

prepare_case skip
ln -s "$TEST_YQ" "$case_bin/yq"
ln -s "$test_root/zsh" "$case_bin/zsh"
run_setup install.sh --dev-container -s
assert_agents
test ! -e "$case_home/.local/bin/rtk"
grep -Fxq 'zim install' "$log"
printf 'PASS container -s skips CLI tools and still installs agents and Zim\n'

prepare_case legacy-skip
ln -s "$TEST_YQ" "$case_bin/yq"
ln -s "$test_root/zsh" "$case_bin/zsh"
mkdir -p "$case_home/.zim"
printf ':\n' > "$case_home/.zim/zimfw.zsh"
test_remote_containers=true run_setup install.sh -s
assert_agents
test -L "$case_home/.vimrc"
test ! -e "$case_home/.local/bin/rtk"
printf 'PASS legacy -s retains common setup and skips CLI tools\n'

prepare_case legacy-linux
ln -s "$TEST_YQ" "$case_bin/yq"
test_dry_run=true run_setup scripts/setup-linux.sh
grep -Fq '+ sudo apt-get install -yq zsh tmux curl libpam-ssh-agent-auth' "$test_root/output"
grep -Fq 'https://herdr.dev/install.sh' "$test_root/output"
grep -Fq '+ git clone https://github.com/tmux-plugins/tpm' "$test_root/output"
test ! -s "$log"
printf 'PASS legacy Linux still schedules packages, CLI tools, and TPM\n'

prepare_case preview
ln -s "$test_root/zsh" "$case_bin/zsh"
run_setup install.sh -cd
grep -Fq "+ git -C $checkout pull" "$test_root/output"
grep -Fq 'Would set up Codex agents and sync skills.' "$test_root/output"
grep -Fq 'zimfw.zsh' "$test_root/output"
test ! -s "$log"
test ! -e "$case_home/.local"
test ! -e "$case_home/.zshenv"
test ! -e "$case_home/codex-config"
run_setup scripts/setup.sh --help
grep -Fq -- '-c, --dev-container' "$test_root/output"
printf 'PASS -cd previews all phases without installing or downloading\n'

prepare_case failures
ln -s "$TEST_YQ" "$case_bin/yq"
if test_fail_rtk=true run_setup install.sh -c; then exit 1; fi
grep -Fq 'Failed to install RTK.' "$test_root/output"
printf '%s\n' pull rtk | cmp - "$log"
if test_fail_pull=true run_setup install.sh -c; then exit 1; fi
printf '%s\n' pull rtk pull | cmp - "$log"
if test_platform=Darwin run_setup scripts/setup.sh -c; then exit 1; fi
grep -Fq 'Dev Container mode requires Linux.' "$test_root/output"
printf 'PASS errors propagate from bootstrap, download, and platform checks\n'

prepare_case invalid-yq
printf '%s\n' '#!/bin/bash' 'printf "yq version v3.0.0\n"' > "$case_bin/yq"
chmod +x "$case_bin/yq"
if run_setup install.sh -c; then exit 1; fi
grep -Fq 'yq version v3.0.0' "$test_root/output"
printf 'pull\n' | cmp - "$log"
printf 'PASS incompatible yq is reported before installing CLI tools or agents\n'
