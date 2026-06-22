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

if [[ "$(uname -m)" != "aarch64" && "$(uname -m)" != "arm64" ]]; then
  echo "Warning: expected aarch64/arm64, detected $(uname -m). Continuing..." >&2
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
  run_sudo apt-get install -y zsh git curl zsh-autosuggestions
}

find_autosuggestions_script() {
  local candidates=(
    "/usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
    "/usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh"
    "/usr/local/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
  )

  local candidate
  for candidate in "${candidates[@]}"; do
    if [[ -f "${candidate}" ]]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done

  return 1
}

get_login_shell() {
  if command -v getent >/dev/null 2>&1; then
    getent passwd "${USER}" | awk -F: '{ print $7 }'
    return 0
  fi

  awk -F: -v user="${USER}" '$1 == user { print $7 }' /etc/passwd
}

configure_zshrc() {
  local zshrc="${HOME}/.zshrc"
  local backup="${zshrc}.bak.$(date +%Y%m%d%H%M%S)"
  local autosuggestions_script="$1"

  touch "${zshrc}"
  cp "${zshrc}" "${backup}"

  local begin_marker="# >>> codex zsh autosuggestions >>>"
  local end_marker="# <<< codex zsh autosuggestions <<<"

  if grep -qF "${begin_marker}" "${zshrc}"; then
    awk -v begin="${begin_marker}" -v end="${end_marker}" '
      $0 == begin { skipping = 1; next }
      $0 == end { skipping = 0; next }
      !skipping { print }
    ' "${zshrc}" > "${zshrc}.tmp"
    mv "${zshrc}.tmp" "${zshrc}"
  fi

  cat >> "${zshrc}" <<EOF

${begin_marker}
# Basic zsh history settings used by zsh-autosuggestions.
HISTFILE="\${HOME}/.zsh_history"
HISTSIZE=50000
SAVEHIST=10000
setopt APPEND_HISTORY
setopt SHARE_HISTORY
setopt HIST_IGNORE_DUPS
setopt HIST_IGNORE_SPACE

# Minimal colored prompt: user@host:cwd%.
autoload -Uz colors && colors
PROMPT='%F{green}%n@%m%f:%F{blue}%~%f%# '

# Fish-like inline suggestions from command history.
ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=244'
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
[[ -f "${autosuggestions_script}" ]] && source "${autosuggestions_script}"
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

  echo "Changing default login shell from ${login_shell:-unknown} to ${zsh_path}. You may be asked for your password."
  chsh -s "${zsh_path}"
}

verify_install() {
  local autosuggestions_script="$1"

  echo
  echo "Verification:"
  zsh --version
  echo "zsh: $(command -v zsh)"
  echo "zsh-autosuggestions: ${autosuggestions_script}"
  echo "current shell env: ${SHELL:-unknown}"
  echo "login shell: $(get_login_shell)"

  zsh -ic 'source ~/.zshrc >/dev/null 2>&1; print -r -- "autosuggest hook: ${precmd_functions[(r)_zsh_autosuggest_start]:-missing}"'
}

main() {
  echo "Detected ${PRETTY_NAME:-Ubuntu} on $(uname -m)"

  ensure_packages

  local autosuggestions_script
  if ! autosuggestions_script="$(find_autosuggestions_script)"; then
    echo "zsh-autosuggestions was installed, but its script file was not found." >&2
    exit 1
  fi

  configure_zshrc "${autosuggestions_script}"
  set_default_shell
  verify_install "${autosuggestions_script}"

  echo
  echo "Done. Log out and back in for the default shell change to apply, or run: exec zsh"
  echo "Type a command you have used in zsh before; the suggestion appears as gray inline text."
  echo "Press the right arrow key to accept it."
}

main "$@"
