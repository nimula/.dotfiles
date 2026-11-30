#!/usr/bin/env bash
# Author : nimula+github@gmail.com
#
set -e
INSTALL_DIR="${INSTALL_DIR:-$HOME/.dotfiles}"

if [ -d "$INSTALL_DIR" ]; then
  echo "Updating dotfiles..."
  git -C "$INSTALL_DIR" pull --rebase --autostash --depth=1
else
  echo "Cloning dotfiles..."
  git clone --depth=1 https://github.com/nimula/.dotfiles.git "$INSTALL_DIR"
fi

exec bash "$INSTALL_DIR/scripts/setup.sh" "$@"
