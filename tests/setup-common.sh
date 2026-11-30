#!/usr/bin/env bash
# Regression tests for scripts/setup-common.sh with a temporary HOME and a
# checkout outside HOME. zsh and rsubl are stubbed so nothing is downloaded.
set -euo pipefail

repository=$(cd "$(dirname "$0")/.." && pwd)
test_root=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/setup-common-tests.XXXXXX")" && pwd)
checkout="$test_root/checkout"
shims="$test_root/shims"
output="$test_root/output"

cleanup() {
  local status=$?
  if [ "$status" -ne 0 ] && [ -f "$output" ]; then
    cat "$output" >&2
  fi
  rm -rf "$test_root"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

mkdir -p "$checkout/scripts" "$checkout/config" "$shims"
cp "$repository/scripts/setup-common.sh" "$repository/scripts/utils.sh" "$checkout/scripts/"
cp -R "$repository/bin" "$checkout/"
for dir in ssh zsh vim git herdr tmux; do
  cp -R "$repository/config/$dir" "$checkout/config/"
done
printf '#!/bin/sh\nexit 0\n' > "$shims/zsh"
printf '#!/bin/sh\nexit 0\n' > "$shims/rsubl"
chmod +x "$shims/zsh" "$shims/rsubl"

static_config="$checkout/config/git/.gitconfig.static"
template_dir="$checkout/config/git/git-templates"

run_setup() {
  local home="$1" dry_run="$2"
  env HOME="$home" PATH="$shims:$PATH" XDG_CONFIG_HOME="$home/.config" \
    GIT_CONFIG_GLOBAL="$home/.gitconfig" GIT_CONFIG_NOSYSTEM=1 \
    DRY_RUN="$dry_run" VERBOSE=false REMOTE_CONTAINERS=false DEV_CONTAINER=false \
    bash "$checkout/scripts/setup-common.sh" > "$output" 2>&1
}

# Existing Zsh and SSH configs are backed up and replaced; other personal
# files are kept and reported; other Git includes stay.
home="$test_root/home"
mkdir -p "$home/.zim" "$home/.ssh/conf.d/envs"
printf 'custom zshrc\n' > "$home/.zshrc"
printf 'Host personal\n' > "$home/.ssh/conf.d/envs/personal"
git config --file "$home/.gitconfig" include.path /x/other.gitconfig

run_setup "$home" false || fail "install failed"
[ "$home/.zshrc" -ef "$checkout/config/zsh/.zshrc" ] || fail ".zshrc not linked"
backups=("$home"/.zshrc.backup.*)
[ "${#backups[@]}" = 1 ] && grep -qx 'custom zshrc' "${backups[0]}" || fail ".zshrc not backed up"
cmp -s "$checkout/config/ssh/container.conf" "$home/.ssh/conf.d/envs/personal" ||
  fail "SSH personal not replaced"
backups=("$home"/.ssh/conf.d/envs/personal.backup.*)
[ "${#backups[@]}" = 1 ] && grep -qx 'Host personal' "${backups[0]}" || fail "SSH personal not backed up"
grep -q "Backing up $home/.zshrc" "$output" || fail ".zshrc backup not reported"
grep -q "Backing up $home/.ssh/conf.d/envs/personal" "$output" || fail "SSH personal backup not reported"
[ "$home/.vimrc" -ef "$checkout/config/vim/.vimrc" ] || fail ".vimrc not linked"

includes=$(git config --file "$home/.gitconfig" --get-all include.path)
[ "$includes" = "/x/other.gitconfig
$static_config" ] || fail "unexpected include.path: $includes"
[ "$(git config --file "$home/.gitconfig" init.templatedir)" = "$template_dir" ] ||
  fail "templatedir is not absolute"

# A rerun keeps managed links and does not append another include.
run_setup "$home" false || fail "rerun failed"
[ "$(git config --file "$home/.gitconfig" --get-all include.path | wc -l | tr -d ' ')" = 2 ] ||
  fail "include.path duplicated"
! grep -q "Keeping existing file: $home/.vimrc" "$output" || fail "managed link reported as foreign"
backups=("$home"/.zshrc.backup.*)
[ "${#backups[@]}" = 1 ] || fail "rerun created another .zshrc backup"
backups=("$home"/.ssh/conf.d/envs/personal.backup.*)
[ "${#backups[@]}" = 1 ] || fail "rerun created another SSH personal backup"

# Dry run changes no file modes and creates nothing in HOME.
chmod 644 "$checkout/config/ssh/_commons.conf"
home="$test_root/dry-home"
mkdir -p "$home/.zim"
run_setup "$home" true || fail "dry run failed"
case "$(ls -l "$checkout/config/ssh/_commons.conf")" in
  -rw-r--r--*) ;;
  *) fail "dry run changed _commons.conf mode" ;;
esac
rmdir "$home/.zim" "$home" 2>/dev/null || fail "dry run wrote to HOME: $(ls -A "$home")"

printf 'setup-common tests passed\n'
