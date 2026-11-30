#!/usr/bin/env bash
# Author : nimula+github@gmail.com
#
set -e
INSTALL_DIR="${INSTALL_DIR:-$HOME/.dotfiles}"

# A preview must not update or clone the checkout; match -d in short option groups.
preview=false
for arg in "$@"; do
  case "$arg" in
    --*) ;;
    -*d*) preview=true ;;
  esac
done

if [ "$preview" = true ] && [ ! -d "$INSTALL_DIR" ]; then
  echo "+ git clone --depth=1 https://github.com/nimula/.dotfiles.git $INSTALL_DIR"
  echo "Dry run: clone the dotfiles first to preview setup steps."
  exit 0
elif [ "$preview" = true ]; then
  echo "+ git -C $INSTALL_DIR pull --rebase --autostash --depth=1"
elif [ -d "$INSTALL_DIR" ]; then
  echo "Updating dotfiles..."
  git -C "$INSTALL_DIR" pull --rebase --autostash --depth=1
else
  echo "Cloning dotfiles..."
  git clone --depth=1 https://github.com/nimula/.dotfiles.git "$INSTALL_DIR"
fi

exec bash "$INSTALL_DIR/scripts/setup.sh" "$@"
