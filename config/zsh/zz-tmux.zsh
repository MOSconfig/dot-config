unalias tt tl td th ts 2>/dev/null
unfunction tt tl td th ts 2>/dev/null

# Print the helper _tmux_store runs: the first executable regular file.
function _tmux_store_path {
  local helper
  for helper in "$HOME/.local/bin/tmux-store" "${commands[tmux-store]:-}"; do
    [[ -n "$helper" && -f "$helper" && -x "$helper" ]] && { print -r -- "$helper"; return 0; }
  done
  return 1
}

function _tmux_store {
  local helper
  if helper=$(_tmux_store_path); then
    "$helper" "$@"
  else
    print -u2 'Tmux helpers are not installed; run ./install.sh in dot-configs.'
    return 127
  fi
}

function tt {
  emulate -L zsh
  if (( $# != 1 )); then
    print -u2 'usage: tt <session>'
    return 2
  fi
  _tmux_store attach "$1"
}

function tl {
  emulate -L zsh
  if (( $# )); then
    print -u2 'usage: tl'
    return 2
  fi
  _tmux_store list
}

function td {
  emulate -L zsh
  if (( $# != 1 )); then
    print -u2 'usage: td <session>'
    return 2
  fi
  _tmux_store delete "$1"
}

function th {
  emulate -L zsh
  if (( $# )); then
    print -u2 'usage: th'
    return 2
  fi
  _tmux_store help
}

function ts {
  emulate -L zsh
  if (( $# )); then
    print -u2 'usage: ts'
    return 2
  fi
  _tmux_store restart
}

if [[ -o interactive ]]; then
  unalias tr 2>/dev/null
  unfunction tr 2>/dev/null
  function tr {
    emulate -L zsh
    if (( $# == 1 )) && [[ "$1" != -* ]]; then
      tt "$1"
    else
      command tr "$@"
    fi
  }
fi
