# cc [words]
#
# Runs Claude Code in the current terminal on every OS; it never opens tmux or RMUX.
# The words set the tab title (none: the current folder).
#
# Sibling of `gg` (config/zsh/gg.zsh) but launches Anthropic's
# Claude Code CLI instead of GitHub Copilot CLI. Sets the active terminal
# tab + window title to [title] via OSC 1/2 and tells RMUX directly so the
# title sticks when nested, then runs `claude` in
# the current shell. If title is omitted, use the current directory path.
#
# Model + effort are pinned globally in ~/.claude/settings.json and injected
# here because Claude Code may rewrite settings.json at runtime.
# DOT_CONFIGS_CLAUDE_EFFORT, when set and non-empty, replaces the default
# effort (high); set it in your local/zsh overlay.
# Permission mode CANNOT be pinned via settings.json — the binary explicitly rejects
# defaultMode="bypassPermissions" with "bypassPermissions mode is
# disabled by settings". So we pass --permission-mode at the command
# line on every invocation, which the binary does honor.
#
# See gg.zsh for the rationale on each title-update path; this is the
# same recipe with a different launcher.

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

unalias cc 2>/dev/null
unfunction cc 2>/dev/null
function cc {
  emulate -L zsh
  # Prepend a Nerd Font glyph so the tab is visually distinct as a Claude
  # Code session. mdi-creation (U+F0674) renders as sparkles in any Nerd
  # Font — fits the "AI agent" vibe and reads cleanly even without color.
  # Wrap in $'...' (zsh ANSI-C quoting) so the literal codepoint sits in
  # the title bytes.
  local icon=$''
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
  command claude --permission-mode bypassPermissions --model 'claude-opus-5-5[1m]' --effort "${DOT_CONFIGS_CLAUDE_EFFORT:-high}"
}
