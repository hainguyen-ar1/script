#!/usr/bin/env bash
set -euo pipefail

if [[ "${OSTYPE:-}" != linux* ]]; then
  echo "This script is intended for Ubuntu/Linux only." >&2
  exit 1
fi

if [[ ! -r /etc/os-release ]]; then
  echo "Cannot detect OS: /etc/os-release is missing." >&2
  exit 1
fi

# shellcheck disable=SC1091
source /etc/os-release

if [[ "${ID:-}" != "ubuntu" ]]; then
  echo "This script supports Ubuntu. Detected: ${PRETTY_NAME:-unknown Linux}" >&2
  exit 1
fi

if ! command -v apt-get >/dev/null 2>&1; then
  echo "apt-get is required but was not found." >&2
  exit 1
fi

run_sudo() {
  if [[ "${EUID}" -eq 0 ]]; then
    "$@"
  else
    sudo "$@"
  fi
}

ensure_packages() {
  run_sudo apt-get update
  run_sudo apt-get install -y \
    zsh \
    git \
    curl \
    unzip \
    fontconfig \
    fonts-powerline \
    zsh-autosuggestions \
    zsh-syntax-highlighting
}

find_first_file() {
  local candidate
  for candidate in "$@"; do
    if [[ -f "${candidate}" ]]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done

  return 1
}

find_autosuggestions_script() {
  find_first_file \
    "/usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh" \
    "/usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh" \
    "/usr/local/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
}

find_syntax_highlighting_script() {
  find_first_file \
    "/usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" \
    "/usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" \
    "/usr/local/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
}

get_login_shell() {
  if command -v getent >/dev/null 2>&1; then
    getent passwd "${USER}" | awk -F: '{ print $7 }'
    return 0
  fi

  awk -F: -v user="${USER}" '$1 == user { print $7 }' /etc/passwd
}

install_nerd_font() {
  local font_dir="${HOME}/.local/share/fonts/MesloLGS-NF"
  mkdir -p "${font_dir}"

  local base_url="https://github.com/romkatv/powerlevel10k-media/raw/master"
  local files=(
    "MesloLGS NF Regular.ttf"
    "MesloLGS NF Bold.ttf"
    "MesloLGS NF Italic.ttf"
    "MesloLGS NF Bold Italic.ttf"
  )

  local file
  for file in "${files[@]}"; do
    if [[ -f "${font_dir}/${file}" ]]; then
      continue
    fi

    echo "Downloading ${file}"
    curl -fsSL --retry 3 --connect-timeout 15 \
      -o "${font_dir}/${file}" \
      "${base_url}/${file// /%20}"
  done

  fc-cache -f "${font_dir}" >/dev/null 2>&1 || true
}

remove_managed_block() {
  local file="$1"
  local begin_marker="$2"
  local end_marker="$3"

  if grep -qF "${begin_marker}" "${file}"; then
    awk -v begin="${begin_marker}" -v end="${end_marker}" '
      $0 == begin { skipping = 1; next }
      $0 == end { skipping = 0; next }
      !skipping { print }
    ' "${file}" > "${file}.tmp"
    mv "${file}.tmp" "${file}"
  fi
}

configure_zshrc() {
  local zshrc="${HOME}/.zshrc"
  local backup="${zshrc}.bak.$(date +%Y%m%d%H%M%S)"
  local autosuggestions_script="$1"
  local syntax_highlighting_script="$2"
  local begin_marker="# >>> codex zsh colors fonts >>>"
  local end_marker="# <<< codex zsh colors fonts <<<"
  local old_begin_marker="# >>> codex zsh autosuggestions >>>"
  local old_end_marker="# <<< codex zsh autosuggestions <<<"

  touch "${zshrc}"
  cp "${zshrc}" "${backup}"

  remove_managed_block "${zshrc}" "${old_begin_marker}" "${old_end_marker}"
  remove_managed_block "${zshrc}" "${begin_marker}" "${end_marker}"

  cat >> "${zshrc}" <<EOF

${begin_marker}
# History.
HISTFILE="\${HOME}/.zsh_history"
HISTSIZE=50000
SAVEHIST=10000
setopt APPEND_HISTORY
setopt SHARE_HISTORY
setopt HIST_IGNORE_DUPS
setopt HIST_IGNORE_SPACE

# Completion and editing.
autoload -Uz compinit
compinit
bindkey -e
zstyle ':completion:*' menu select

# Colors for common commands.
export CLICOLOR=1
export LSCOLORS=GxFxCxDxBxegedabagaced
alias ls='ls --color=auto'
alias ll='ls -alF --color=auto'
alias la='ls -A --color=auto'
alias grep='grep --color=auto'

# Colored prompt with git branch.
autoload -Uz colors && colors
setopt PROMPT_SUBST

codex_git_prompt() {
  local branch
  branch="\$(git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)"
  if [[ -n "\${branch}" ]]; then
    print -r -- " %F{magenta}[\${branch}]%f"
  fi
}

PROMPT='%F{green}%n@%m%f:%F{blue}%~%f\$(codex_git_prompt)%# '

# Fish-like inline suggestions and command syntax colors.
ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=244'
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
[[ -f "${autosuggestions_script}" ]] && source "${autosuggestions_script}"
[[ -f "${syntax_highlighting_script}" ]] && source "${syntax_highlighting_script}"
${end_marker}
EOF

  echo "Updated ${zshrc}"
  echo "Backup saved to ${backup}"
}

set_default_shell() {
  local zsh_path
  local login_shell
  zsh_path="$(command -v zsh)"
  login_shell="$(get_login_shell)"

  if [[ "${login_shell}" == "${zsh_path}" ]]; then
    echo "Default shell is already ${zsh_path}"
    return 0
  fi

  if [[ "${EUID}" -eq 0 ]]; then
    echo "Skipping chsh while running as root. Run: chsh -s ${zsh_path} <your-user>"
    return 0
  fi

  echo "Changing default login shell from ${login_shell:-unknown} to ${zsh_path}."
  chsh -s "${zsh_path}"
}

verify_install() {
  local autosuggestions_script="$1"
  local syntax_highlighting_script="$2"

  echo
  echo "Verification:"
  zsh --version
  echo "zsh: $(command -v zsh)"
  echo "login shell: $(get_login_shell)"
  echo "zsh-autosuggestions: ${autosuggestions_script}"
  echo "zsh-syntax-highlighting: ${syntax_highlighting_script}"
  zsh -ic 'source ~/.zshrc >/dev/null 2>&1; print -r -- "autosuggest hook: ${precmd_functions[(r)_zsh_autosuggest_start]:-missing}"'
}

main() {
  echo "Detected ${PRETTY_NAME:-Ubuntu} on $(uname -m)"

  ensure_packages
  install_nerd_font

  local autosuggestions_script
  local syntax_highlighting_script
  if ! autosuggestions_script="$(find_autosuggestions_script)"; then
    echo "zsh-autosuggestions was installed, but its script file was not found." >&2
    exit 1
  fi

  if ! syntax_highlighting_script="$(find_syntax_highlighting_script)"; then
    echo "zsh-syntax-highlighting was installed, but its script file was not found." >&2
    exit 1
  fi

  configure_zshrc "${autosuggestions_script}" "${syntax_highlighting_script}"
  set_default_shell
  verify_install "${autosuggestions_script}" "${syntax_highlighting_script}"

  echo
  echo "Done. Run: exec zsh"
  echo "For SSH sessions, choose 'MesloLGS NF' in your local terminal font settings to use the installed Nerd Font."
  echo "Autosuggestions appear after you have zsh history. Try: ls -la, then type: ls"
}

main "$@"
