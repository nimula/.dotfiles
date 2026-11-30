#!/usr/bin/env bash
# Author : nimula+github@gmail.com
#
source "$(dirname "$0")/utils.sh"
set -Eeuo pipefail

PLATFORM=$(uname);

SKIPPED_PATHS=""

# Keep a path the installer does not manage so personal settings survive.
function skip_existing() {
  print_warning "Keeping existing file: $1"
  SKIPPED_PATHS="${SKIPPED_PATHS}  $1
"
}

# Link dest to src only when dest is absent or already resolves to src.
function link_managed() {
  local src="$1" dest="$2"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    if ! [ "$dest" -ef "$src" ]; then
      skip_existing "$dest"
      return 0
    fi
  fi
  run ln -fnsv "$src" "$dest"
}

function install_rsubl() {
  if [ "$REMOTE_CONTAINERS" = true ]; then
    print_default "Skip rsubl installation in remote container"
    return 0
  fi

  # Test to see if rsubl is installed.
  if command -v rsubl >/dev/null 2>&1; then
    return 0
  fi

  SRC="https://raw.github.com/aurora/rmate/master/rmate"
  DEST="/usr/local/bin"
  SUDO="sudo"

  # Fallback to ~/.local/bin if /usr/local/bin is not writable or missing
  if [ ! -d "$DEST" ]; then
    DEST="$HOME/.local/bin"
    SUDO=""
    run mkdir -p "$DEST"
  fi

  print_default "Installing rmate to $DEST/rsubl"

  if [ -n "$SUDO" ]; then
    run sudo curl -fsSL "$SRC" -o "$DEST/rsubl"
    run sudo chmod a+x "$DEST/rsubl"
  else
    run curl -fsSL "$SRC" -o "$DEST/rsubl"
    run chmod a+x "$DEST/rsubl"
  fi
}

function setup_ssh_default_config() {
  include_path="${CONFIG_DIR}/ssh/_commons.conf"
  default_container_config="${CONFIG_DIR}/ssh/container.conf"
  run chmod 600 "$include_path"

  if [ "$REMOTE_CONTAINERS" = true ]; then
    print_default "Skip SSH default config installation in remote container"
    return 0
  fi

  ssh_config="${HOME}/.ssh/config"

  # Check if config file exists
  if [ ! -f "$ssh_config" ]; then
    print_default "Creating default SSH config file: $ssh_config"
    run install -d -m 700 "${HOME}/.ssh"
    run touch "$ssh_config"
  fi

  nodes_dir="${HOME}/.ssh/conf.d/nodes"
  os_name=$(uname | tr '[:upper:]' '[:lower:]')
  host_name=$(hostname | cut -d . -f 1 | tr '[:upper:]' '[:lower:]')
  node_conf="${nodes_dir}/${os_name}.${host_name}.conf"
  include_line="Include conf.d/nodes/${os_name}.${host_name}.conf"

  run install -d -m 700 \
    "${HOME}/.ssh/conf.d" \
    "${HOME}/.ssh/conf.d/cm" \
    "${HOME}/.ssh/conf.d/envs" \
    "$nodes_dir" \
    "${HOME}/.ssh/keys"

  link_with_backup "$include_path" "${nodes_dir}/_commons.conf"
  personal_config="${HOME}/.ssh/conf.d/envs/personal"
  if [ -e "$personal_config" ] && ! cmp -s "$default_container_config" "$personal_config"; then
    backup_file "$personal_config"
  fi
  run install -m 600 "$default_container_config" "$personal_config"

  if [ ! -f "$node_conf" ]; then
    run cp -f "${CONFIG_DIR}/ssh/template.conf" "$node_conf"
    run chmod 600 "$node_conf"
  fi

  # Check if include line already exists
  if ! grep -qF "$include_line" "$ssh_config"; then
    print_default "Added include line to SSH config file"
    temp_file=$(mktemp)
    run bash -c "printf \"%s\n\n\" \"$include_line\" > \"$temp_file\" && cat \"$ssh_config\" >> \"$temp_file\""
    run cp -f "$temp_file" "$ssh_config"
    run chmod 600 "$ssh_config"
    rm "$temp_file"
  fi
}

# Move a foreign file aside so the managed version can replace it.
function backup_file() {
  local backup
  backup="$1.backup.$(date +%Y%m%d%H%M%S)"
  print_warning "Backing up $1 to $backup"
  run mv "$1" "$backup"
}

function link_with_backup() {
  local src="$1" dest="$2"
  if { [ -e "$dest" ] || [ -L "$dest" ]; } && ! [ "$dest" -ef "$src" ]; then
    backup_file "$dest"
  fi
  run ln -fnsv "$src" "$dest"
}

function setup_zsh_links() {
  local zsh_dir="$1"
  link_with_backup "$CONFIG_DIR/zsh/.zshrc" "$zsh_dir/.zshrc"
  link_with_backup "$CONFIG_DIR/zsh/.zprofile" "$zsh_dir/.zprofile"
  link_with_backup "$CONFIG_DIR/zsh/.zimrc" "$zsh_dir/.zimrc"
  # The Zsh configuration loads Powerlevel10k's settings from HOME.
  link_with_backup "$CONFIG_DIR/zsh/.p10k.zsh" "$HOME/.p10k.zsh"
}

function setup_config_links() {
  print_default "Linked config files to home directory."
  setup_zsh_links "$HOME"
  # Symlink other dotfiles.
  link_managed "$CONFIG_DIR/vim/.vimrc" "$HOME/.vimrc"
  link_managed "$CONFIG_DIR/vim" "$HOME/.vim"
  link_managed "$CONFIG_DIR/git/.gitignore.global" "$HOME/.gitignore.global"
  link_managed "$CONFIG_DIR/git/.commit-template" "$HOME/.commit-template"
  run mkdir -p "$XDG_CONFIG_HOME/herdr"
  link_managed "$CONFIG_DIR/herdr/config.toml" "$XDG_CONFIG_HOME/herdr/config.toml"

  if [[ "$PLATFORM" == 'Linux' ]]; then
    link_managed "$CONFIG_DIR/tmux/.tmux.conf" "$HOME/.tmux.conf"
  fi

  setup_git_config
}

# Git expands a leading ~/ in these settings; older installs wrote that form.
function same_git_path() {
  # shellcheck disable=SC2088 # compare against the literal ~/ form
  [ "$1" = "$2" ] || [ "$1" = "~/${2#"$HOME"/}" ]
}

function setup_git_config() {
  local static_config="$CONFIG_DIR/git/.gitconfig.static"
  local template_dir="$CONFIG_DIR/git/git-templates"
  local include current_template=""

  # Append the shared config; other include.path entries stay untouched.
  while IFS= read -r include; do
    same_git_path "$include" "$static_config" && static_config=""
  done < <(git config --global --get-all include.path || true)
  if [ -n "$static_config" ]; then
    run git config --global --add include.path "$static_config"
  fi

  current_template=$(git config --global --get init.templatedir || true)
  if [ -z "$current_template" ]; then
    run git config --global init.templatedir "$template_dir"
  elif ! same_git_path "$current_template" "$template_dir"; then
    print_warning "Keeping existing init.templatedir: $current_template"
  fi
}

function setup_bin_links() {
  print_default "Linked bin files to home .local directory."
  # Ensure the local bin directory exists
  if [[ ! -d "$HOME/.local/bin" ]]; then
    print_default "Creating local bin directory: $HOME/.local/bin"
    run mkdir -p "$HOME/.local/bin"
  fi
  # Symlink bin files.
  link_managed "$BIN_DIR/git-pr" "$HOME/.local/bin/git-pr"
  link_managed "$BIN_DIR/git-wt" "$HOME/.local/bin/git-wt"
  link_managed "$BIN_DIR/print_utils.sh" "$HOME/.local/bin/print_utils.sh"
}

function install_zim() {
  export ZIM_HOME="${1:-${ZDOTDIR:-$HOME}}/.zim"
  if [ "${DEV_CONTAINER:-false}" = true ]; then
    # The full Zim installer may change the login shell. Only fetch its manager.
    if [ ! -s "$ZIM_HOME/zimfw.zsh" ]; then
      print_default "Install zim..."
      run mkdir -p "$ZIM_HOME"
      download_file https://github.com/zimfw/zimfw/releases/latest/download/zimfw.zsh \
        "$ZIM_HOME/zimfw.zsh" 644
    fi
    return 0
  fi

  # Install zim if it isn't already present
  if [[ ! -d "$ZIM_HOME" ]]; then
    print_default "Install zim..."
    run bash -c "curl -fsSL https://raw.githubusercontent.com/zimfw/install/master/install.zsh | zsh"
  fi
}

function setup_zim() {
  print_default "Setting up zim..."
  # Update zim module.
  run zsh "$ZIM_HOME/zimfw.zsh" install
  run zsh "$ZIM_HOME/zimfw.zsh" update
  run zsh "$ZIM_HOME/zimfw.zsh" upgrade
  run zsh "$ZIM_HOME/zimfw.zsh" compile

  set_skip_global_compinit "${1:-$HOME}"
}

function set_skip_global_compinit() {
  local zshenv="$1/.zshenv"

  if [ ! -f "$zshenv" ]; then
    print_default "Creating $zshenv"
    run touch "$zshenv"
  fi

  if [ ! -f "$zshenv" ] || ! grep -qF "skip_global_compinit=1" "$zshenv"; then
    run bash -c 'printf "\nskip_global_compinit=1\n" >> "$1"' bash "$zshenv"
  fi
  if [ ! -f "$zshenv" ] || ! grep -qF "autoload -Uz compinit" "$zshenv"; then
    run bash -c 'printf "\nautoload -Uz compinit\n" >> "$1"' bash "$zshenv"
  fi
  if [ ! -f "$zshenv" ] || ! grep -qF "compdef() { : }" "$zshenv"; then
    run bash -c 'printf "\ncompdef() { : }\n" >> "$1"' bash "$zshenv"
  fi
}

function main() {
  if [ "${DEV_CONTAINER:-false}" = true ]; then
    if command -v zsh >/dev/null 2>&1; then
      local zsh_dir="${ZDOTDIR:-$HOME}"
      # A preview must not execute .zshenv. Capture only the path during setup.
      if [ "$DRY_RUN" = false ]; then
        if ! zsh_dir=$(zsh -c 'print -r -- "${ZDOTDIR:-$HOME}" >&3' 3>&1 >/dev/null) ||
          [ -z "$zsh_dir" ]; then
          print_error "Could not determine the Zsh configuration directory." >&2
          return 1
        fi
      fi
      install_zim "$zsh_dir"
      # Zim reads the linked .zimrc when resolving modules.
      setup_zsh_links "$zsh_dir"
      # Zsh reads .zshenv before applying ZDOTDIR set by that file.
      setup_zim "${ZDOTDIR:-$HOME}"
    fi
    report_skipped
    return 0
  fi

  setup_ssh_default_config
  install_rsubl
  install_zim
  setup_config_links
  setup_zim
  setup_bin_links
  report_skipped
}

function report_skipped() {
  if [ -n "$SKIPPED_PATHS" ]; then
    print_warning "These existing files were kept; merge them with the dotfiles manually:"
    printf '%s' "$SKIPPED_PATHS"
  fi
}

main "$@"
