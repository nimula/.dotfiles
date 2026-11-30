#!/usr/bin/env bash
# Author : nimula+github@gmail.com
#
# Get the directory of the current script
CURR_DIR="$( cd "$( dirname "$0" )" >/dev/null || exit 1; pwd )"
CONFIG_DIR="$(cd "$CURR_DIR/../config" >/dev/null || exit 1; pwd )"
BIN_DIR="$(cd "$CURR_DIR/../bin" >/dev/null || exit 1; pwd )"

export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"

function print_default() {
  echo -e "$*"
}

function print_info() {
  echo -e "\e[1;36m[INFO] $*\e[m" # cyan
}

function print_notice() {
  echo -e "\e[1;35m$*\e[m" # magenta
}

function print_success() {
  echo -e "\e[1;32m$*\e[m" # green
}

function print_warning() {
  echo -e "\e[1;33m[WARN] $*\e[m" # yellow
}

function print_error() {
  echo -e "\e[1;31m[ERROR] $*\e[m" # red
}

function print_debug() {
  if [[ "$VERBOSE" = true || "$DEBUG" = true ]]; then
    echo -e "\e[1;34m[DEBUG] $*\e[m" # blue
  fi
}

function run() {
  if [[ "$VERBOSE" = true || "$DRY_RUN" = true ]]; then
    print_default "+ $*"
  fi
  if [ "$DRY_RUN" = false ]; then
    "$@"
  fi
}

# Download beside the target and only publish the file on success.
function download_file() (
  local url="$1" destination="$2" mode="$3" temp_file
  if [ "$DRY_RUN" = true ]; then
    print_default "+ download $url to $destination"
    return 0
  fi
  temp_file=$(mktemp "${destination}.XXXXXX") || return 1
  trap 'rm -f "$temp_file"' EXIT
  run curl -fsSL "$url" -o "$temp_file" &&
    run chmod "$mode" "$temp_file" &&
    run mv -f "$temp_file" "$destination"
)

function install_cli() {
  # A shell reading an empty stream can succeed after curl has failed.
  if ! run bash -o pipefail -c "$2"; then
    print_error "Failed to install $1." >&2
    return 1
  fi
}

function load_homebrew_environment() {
  local brew_path
  local shellenv

  if command -v brew >/dev/null 2>&1; then
    brew_path="$(command -v brew)"
  elif [ -x /opt/homebrew/bin/brew ]; then
    brew_path=/opt/homebrew/bin/brew
  elif [ -x /usr/local/bin/brew ]; then
    brew_path=/usr/local/bin/brew
  else
    return 1
  fi

  shellenv="$("$brew_path" shellenv)" || return 1
  eval "$shellenv"
}

# Print usage help
function print_help() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  -c, --dev-container
         Install Linux CLI tools and agents without system packages.
         Set up Zim when zsh is available.
  -d     Dry-run mode (print commands without executing)
  -s     Skip package installation
  -v     Verbose output
  -x     Debug mode (enable command tracing with 'set -x')
  -h     Show this help message
EOF
}
