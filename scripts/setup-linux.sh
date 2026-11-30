#!/usr/bin/env bash
# Author : nimula+github@gmail.com
#
[ "$(uname)" != "Linux" ] && exit
source "$(dirname "$0")/utils.sh"
set -Eeuo pipefail

function install_yq() {
  local yq_url="https://github.com/mikefarah/yq/releases/latest/download/yq_linux_"
  local dest="/usr/local/bin"
  print_default "Installing yq..."

  case "$(uname -m)" in
    x86_64) yq_url+="amd64" ;;
    aarch64) yq_url+="arm64" ;;
    *) print_error "Unsupported architecture: $(uname -m)" >&2; return 1 ;;
  esac

  if [ "${DEV_CONTAINER:-false}" = true ] || [ ! -d "$dest" ]; then
    dest="$HOME/.local/bin"
    run mkdir -p "$dest"
    download_file "$yq_url" "$dest/yq" 755
  else
    run sudo curl -fsSL "$yq_url" -o "$dest/yq"
    run sudo chmod +x "$dest/yq"
  fi
}

function setup_container_yq() {
  local yq_bin="${DOTFILES_YQ:-yq}" version
  if ! command -v "$yq_bin" >/dev/null 2>&1; then
    if [ -n "${DOTFILES_YQ:-}" ]; then
      print_error "DOTFILES_YQ does not point to an executable: $DOTFILES_YQ" >&2
      return 1
    fi
    install_yq
  fi
  if [ "$DRY_RUN" = false ] && {
    ! version=$("$yq_bin" --version 2>&1) ||
    [[ ! "$version" =~ github\.com/mikefarah/yq.*version[[:space:]]v4\. ]] ||
    ! printf 'probe = true\n' | "$yq_bin" -p toml -e '.probe == true' >/dev/null;
  }; then
    print_error "Expected mikefarah/yq v4 with TOML support ($yq_bin: $version). Set DOTFILES_YQ to a compatible executable." >&2
    return 1
  fi
}

function install_cli() {
  # A shell reading an empty stream can succeed after curl has failed.
  if ! run bash -o pipefail -c "$2"; then
    print_error "Failed to install $1." >&2
    return 1
  fi
}

function install_cli_tools() {
  install_cli RTK 'curl -fsSL https://raw.githubusercontent.com/rtk-ai/rtk/refs/heads/master/install.sh | sh'
  install_cli Codex 'curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh'
  install_cli Herdr 'curl -fsSL https://herdr.dev/install.sh | sh'
}

if [ "${DEV_CONTAINER:-false}" = true ]; then
  # Agents still need yq when -s skips the standalone CLI installers.
  setup_container_yq
  if [ "$SKIP_PKG_INSTALL" = false ]; then
    export RTK_INSTALL_DIR="$HOME/.local/bin"
    export CODEX_INSTALL_DIR="$HOME/.local/bin"
    export HERDR_INSTALL_DIR="$HOME/.local/bin"
    install_cli_tools
  fi
  exit 0
fi

if ! command -v yq >/dev/null 2>&1; then
  install_yq
fi

if [ "$SKIP_PKG_INSTALL" = true ]; then
  exit 0
fi

if command -v apt-get >/dev/null 2>&1; then
  PKG_MGR="apt-get"
elif command -v yum >/dev/null 2>&1; then
  PKG_MGR="yum"
else
  print_error "No supported package manager found (apt-get or yum)." >&2
  exit 1
fi

print_default "Install packages with $PKG_MGR..."
run sudo "$PKG_MGR" update -yqq
run sudo "$PKG_MGR" install -yq zsh tmux curl libpam-ssh-agent-auth
install_cli_tools

# Clone Tmux Plugin Manager if it isn't already present.
if [[ ! -d "${HOME}/.tmux/plugins/tpm/" ]]; then
  run git clone https://github.com/tmux-plugins/tpm ~/.tmux/plugins/tpm
fi
