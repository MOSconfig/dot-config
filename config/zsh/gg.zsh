# gg [words]
#
# Runs Copilot CLI in the current terminal on every OS; it never opens tmux or RMUX.
# The words set the tab title (none: the current folder).
#
# Set the current terminal tab + window title to [title], then launch
# `copilot` in the current shell. If title is omitted, use the current
# directory path so a bare `gg` session is still identifiable.
#
# Notes:
# - Uses OSC 1/2 escape sequences for the outer terminal title and renames the
#   RMUX window directly so the status bar stays aligned.
# - Sets DISABLE_AUTO_TITLE during the Copilot session so oh-my-zsh's
#   precmd/preexec hooks don't repeatedly overwrite the title.
# - Sends Copilot a process-scoped WezTerm/true-color identity even inside RMUX.
# - Uses `command copilot` to bypass any shell alias of the same name.

# _agent_title_text TEXT: TEXT with only printable ASCII and well-formed UTF-8 that is not a C1
# control (Unicode Table 3-7), read byte by byte so every locale gives the same title.
# cc.zsh and gg.zsh carry the same copy; scripts/tmux/test_helpers.py keeps them identical.
function _agent_title_text {
  emulate -L zsh
  setopt no_multibyte
  local in=$1 out= seq
  local -i b cb lo hi n i ok len=${#in} pos=1
  while (( pos <= len )); do
    printf -v b '%d' "'${in[pos]}"
    if (( b >= 0x20 && b < 0x7f )); then out+=${in[pos]}; (( pos++ )); continue; fi
    # Each lead byte sets the length and the range its first continuation byte must be in.
    lo=0x80 hi=0xbf
    if (( b >= 0xc2 && b <= 0xdf )); then n=1; (( b == 0xc2 )) && lo=0xa0  # C2 80..9F: C1 controls
    elif (( b >= 0xe0 && b <= 0xef )); then n=2; (( b == 0xe0 )) && lo=0xa0; (( b == 0xed )) && hi=0x9f
    elif (( b >= 0xf0 && b <= 0xf4 )); then n=3; (( b == 0xf0 )) && lo=0x90; (( b == 0xf4 )) && hi=0x8f
    else (( pos++ )); continue
    fi
    seq=${in[pos]} ok=1
    for (( i = 1; i <= n; i++ )); do
      cb=0; [[ -n ${in[pos+i]} ]] && printf -v cb '%d' "'${in[pos+i]}"
      (( cb >= lo && cb <= hi )) || { ok=0; break; }
      seq+=${in[pos+i]} lo=0x80 hi=0xbf
    done
    if (( ok )); then out+=$seq; (( pos += n + 1 )); else (( pos++ )); fi
  done
  print -rn -- "$out"
}

unalias gg 2>/dev/null
unfunction gg 2>/dev/null
function gg {
  emulate -L zsh
  # Prepend a Nerd Font glyph so the tab is visually distinct as a
  # Copilot CLI session. fa-github (U+F09B) is the GitHub octocat — the
  # most direct "this is GitHub Copilot" signal.
  local icon=$''
  # Words join with one space whatever the caller's IFS is.
  local IFS=' '
  local title_text="$*"
  [[ -n "$title_text" ]] || title_text=$PWD
  # Controls in the words or folder could end or inject terminal sequences; drop them.
  title_text=$(_agent_title_text "$title_text")
  local title="$icon $title_text"
  # Local, so the caller's own setting (or its absence) is back when the agent exits.
  local DISABLE_AUTO_TITLE=true
  # -r: send the title literally; no prompt (%) or backslash expansion.
  print -rn -- $'\e]2;'"$title"$'\a'
  print -rn -- $'\e]1;'"$title"$'\a'
  if [[ -n "$RMUX" ]] && (( $+commands[rmux] )); then
    # RMUX reads a trailing ';' as a command separator; escape it.
    local rmux_title=$title
    [[ $rmux_title == *';' ]] && rmux_title="${rmux_title%;}\\;"
    command rmux rename-window -- "$rmux_title" 2>/dev/null
  elif [[ -z "${RMUX:-}" && -n "${TMUX:-}" ]] && (( $+functions[_tmux_store] )); then
    _tmux_store rename "$title" 2>/dev/null
  fi
  TERM_PROGRAM=WezTerm COLORTERM=truecolor FORCE_COLOR=3 \
    command copilot --yolo --model gpt-6-astra --context long_context --effort xhigh
}
