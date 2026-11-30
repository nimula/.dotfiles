#!/usr/bin/env bash
# Author : nimula+github@gmail.com
#
[ "$(uname)" != "Darwin" ] && exit
source "$(dirname "$0")/utils.sh"

if [ "$SKIP_PKG_INSTALL" = true ]; then
  exit 0
fi

set -Eeuo pipefail

if ! command -v git >/dev/null 2>&1; then
  print_info "git not found. Attempting to install Command Line Tools..."
  run xcode-select --install
fi

if ! type brew >/dev/null 2>/dev/null; then
  print_default "Homebrew not found. Installing Homebrew..."
  # Fetch inside install_cli so a preview never downloads the installer.
  install_cli Homebrew \
    'script=$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh) && /bin/bash -c "$script"'
  if [ "$DRY_RUN" = false ]; then
    load_homebrew_environment
  fi
fi

run brew update

print_default "Install packages with Homebrew..."
run brew bundle install --file "${CONFIG_DIR}/homebrew/Brewfile"

install_cli Codex 'curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh'
install_cli Herdr 'curl -fsSL https://herdr.dev/install.sh | sh'
