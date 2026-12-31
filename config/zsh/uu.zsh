# uu [--firefox]
#
# Update this machine from dot-configs: fast-forward the checkout to its
# upstream branch, then run ./install.sh to apply the synced settings.
# Options pass through to install.sh; --firefox also sets up Firefox.
#
# Notes:
# - The checkout is found through this file's installed link, so a clone in
#   any folder works. DOT_CONFIGS_DIR overrides it.
# - A local overlay (DOT_CONFIGS_LOCAL, or local/ in the checkout) that is its
#   own Git repo is fast-forwarded too. See the Customization Wiki page.
# - Refuses a dirty tree, a detached HEAD, or a branch with no upstream, and
#   never merges or rebases: local work is left untouched.
# - A fork mirror (branch tracks upstream, DOT_CONFIGS_FORK_REMOTE or origin
#   is your fork) gets the same commits pushed after the fast-forward, so both
#   repos stay equal. The push never forces or prompts; a failed push only
#   warns. DOT_CONFIGS_FORK_REMOTE=none turns it off.
# - Works the same on Apple silicon and Intel Macs; install.sh finds Homebrew
#   in /opt/homebrew or /usr/local.
# - Steps show live activity and per-item outcomes. Raw command output stays in
#   ~/Library/Logs/dot-configs-install.log. Color, bold and italic appear only on
#   a terminal without NO_COLOR or TERM=dumb. A Mac without Homebrew yet shows
#   the raw output, so a first-install prompt is never hidden.

# While a file is sourced, zsh sets $0 to its path; :A resolves the link.
typeset -g _DOT_CONFIGS_UU_ROOT="${0:A:h:h:h}"

unfunction _dot_configs_uu_ready _dot_configs_uu_pull _dot_configs_uu_sync_fork \
  _dot_configs_uu_style _dot_configs_uu_plain _dot_configs_uu_render \
  _dot_configs_uu_step_end _dot_configs_uu_frame _dot_configs_uu_erase 2>/dev/null

# Set the style codes in the caller's locals: empty unless stdout is a terminal,
# NO_COLOR and CI are empty, and TERM is not dumb.
function _dot_configs_uu_style {
  if [[ -t 1 && -z "${NO_COLOR:-}${CI:-}" && "${TERM:-}" != dumb ]]; then
    B=$'\e[1m' D=$'\e[2m' I=$'\e[3m' R=$'\e[0m'
    BLUE=$'\e[34m' GREEN=$'\e[32m' YELLOW=$'\e[33m' RED=$'\e[31m'
  else
    B= D= I= R= BLUE= GREEN= YELLOW= RED=
  fi
}

# Set REPLY to $1 without ANSI style codes.
function _dot_configs_uu_plain {
  emulate -L zsh
  setopt extended_glob
  local esc=$'\e' bel=$'\a'
  REPLY="${1//$esc\[[0-9;:]#m/}"
  # OSC (for example a terminal hyperlink) ends with BEL or ESC backslash.
  REPLY="${REPLY//$esc\][^$bel$esc]#($bel|$esc\\)/}"
  REPLY="${REPLY//[[:cntrl:]]/}"
}

# Check that a checkout can fast-forward safely; print why not.
function _dot_configs_uu_ready {
  emulate -L zsh
  local repo="$1" branch
  if [[ -n "$(command git -C "$repo" status --porcelain --untracked-files=no --ignore-submodules=all)" ]]; then
    print -u2 "uu: $repo has uncommitted changes; commit or stash them first"
    return 1
  fi
  if ! branch="$(command git -C "$repo" symbolic-ref --quiet --short HEAD)"; then
    print -u2 "uu: $repo is on a detached HEAD; switch to a branch first"
    return 1
  fi
  if ! command git -C "$repo" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' >/dev/null 2>&1; then
    print -u2 "uu: branch $branch in $repo has no upstream; run git branch --set-upstream-to"
    return 1
  fi
}

function _dot_configs_uu_pull {
  emulate -L zsh
  local repo="$1" branch upstream before after
  branch="$(command git -C "$repo" symbolic-ref --quiet --short HEAD)"
  upstream="$(command git -C "$repo" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}')"
  before="$(command git -C "$repo" rev-parse --short HEAD)"
  local home="$HOME" tilde="~"
  print -r -- "${B}${BLUE}==>${R} ${B}Sync${R} ${D}${repo/#$home/$tilde}  $branch ← $upstream${R}"
  command git -C "$repo" pull --ff-only --quiet || {
    print -u2 "uu: cannot fast-forward $branch to $upstream; resolve it in $repo"
    return 1
  }
  after="$(command git -C "$repo" rev-parse --short HEAD)"
  if [[ "$before" == "$after" ]]; then
    print -r -- "    already at ${D}$after${R}"
  else
    print -r -- "    updated ${D}$before..$after${R}"
    local hash subject
    command git -C "$repo" --no-pager log --format='%h%x09%s' "$before..$after" | while IFS=$'\t' read -r hash subject; do
      _dot_configs_uu_plain "$subject"; subject="$REPLY"
      print -r -- "      ${D}$hash${R} ${I}$subject${R}"
    done
  fi
}

# After a fast-forward from upstream, push the branch to the fork remote so a
# fork mirror stays equal to upstream. Skips when DOT_CONFIGS_FORK_REMOTE=none,
# the branch already tracks the fork remote, or that remote is missing. Never
# forces, never prompts; failures only warn.
function _dot_configs_uu_sync_fork {
  emulate -L zsh
  local repo="$1" fork="${DOT_CONFIGS_FORK_REMOTE:-origin}" branch remote err
  local -a ssh_env
  [[ "$fork" == none ]] && return 0
  branch="$(command git -C "$repo" symbolic-ref --quiet --short HEAD)" || return 0
  remote="$(command git -C "$repo" config --get "branch.$branch.remote")" || return 0
  [[ "$remote" == "$fork" ]] && return 0
  command git -C "$repo" remote get-url "$fork" >/dev/null 2>&1 || return 0
  # Fail instead of waiting on an SSH passphrase or host prompt, unless the
  # user already chose an SSH command.
  if [[ -z "${GIT_SSH_COMMAND:-}" ]] && ! command git -C "$repo" config --get core.sshCommand >/dev/null; then
    ssh_env=(GIT_SSH_COMMAND='ssh -o BatchMode=yes')
  fi
  if err="$(env GIT_TERMINAL_PROMPT=0 "${ssh_env[@]}" git -C "$repo" push --quiet "$fork" "HEAD:refs/heads/$branch" 2>&1)"; then
    print -r -- "    pushed $branch to $fork"
  else
    print -u2 -r -- "    ${YELLOW}!${R} uu: warning: could not push $branch to $fork; sync the fork once by hand, or set DOT_CONFIGS_FORK_REMOTE=none"
    [[ -n "$err" ]] && print -r -- "$err" | command sed "s/^/        ${D}/; s/\$/${R}/" >&2
  fi
  return 0
}

unalias uu 2>/dev/null
unfunction uu 2>/dev/null
function uu {
  emulate -L zsh
  local repo="${DOT_CONFIGS_DIR:-$_DOT_CONFIGS_UU_ROOT}"
  local overlay="" B D I R BLUE GREEN YELLOW RED rc=0 warnings=0 logged=0 logfile=0
  local sync_dir="" sync_rw="" sync_r="" sync_w="" sync_token=""
  local -a tail_lines
  _dot_configs_uu_style

  if [[ ! -x "$repo/install.sh" ]] || ! command git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
    print -u2 "uu: no dot-configs checkout at $repo (set DOT_CONFIGS_DIR)"
    return 1
  fi
  # Only an overlay with its own .git is synced here; a fork's tracked local/
  # moves with the checkout itself.
  [[ -e "${DOT_CONFIGS_LOCAL:-$repo/local}/.git" ]] && overlay="${DOT_CONFIGS_LOCAL:-$repo/local}"

  _dot_configs_uu_ready "$repo" || return 1
  if [[ -n "$overlay" ]]; then
    _dot_configs_uu_ready "$overlay" || return 1
  fi
  _dot_configs_uu_pull "$repo" || return 1
  _dot_configs_uu_sync_fork "$repo"
  if [[ -n "$overlay" ]]; then
    _dot_configs_uu_pull "$overlay" || return 1
  fi

  print -r -- "${B}${BLUE}==>${R} ${B}Install${R}"
  if [[ "$OSTYPE" == darwin* ]] && ! whence -p brew >/dev/null \
      && [[ ! -x /opt/homebrew/bin/brew && ! -x /usr/local/bin/brew ]]; then
    # First run: Homebrew's installer may prompt on stdout, so show it all.
    (cd "$repo" && DOT_CONFIGS_UU_RENDER=0 DOT_CONFIGS_UU_SYNC_FD="" DOT_CONFIGS_UU_SYNC_TOKEN="" ./install.sh "$@")
    rc=$?
    logged=0
  else
    # Private unlinked FIFO for install.sh's uu_sync barrier before /dev/tty
    # prompts; split read/write fds so closing sync_w in the child subshell
    # gives install.sh immediate EOF if the renderer exits, while keeping
    # sync_r open here prevents SIGPIPE on late acks. Wrap exec in { ... }
    # 2>/dev/null so caller stderr is never permanently redirected.
    if sync_dir="$(command mktemp -d 2>/dev/null)" && command mkfifo "$sync_dir/ack" 2>/dev/null; then
      if { exec {sync_rw}<>"$sync_dir/ack" && exec {sync_r}<"$sync_dir/ack" && exec {sync_w}>"$sync_dir/ack"; } 2>/dev/null; then
        sync_token="$$-$RANDOM-$SECONDS"
      else
        [[ -n "$sync_r" ]] && { exec {sync_r}<&-; } 2>/dev/null
        [[ -n "$sync_w" ]] && { exec {sync_w}>&-; } 2>/dev/null
        sync_r="" sync_w=""
      fi
      [[ -n "$sync_rw" ]] && { exec {sync_rw}>&-; } 2>/dev/null
      sync_rw=""
      command unlink "$sync_dir/ack" 2>/dev/null
      command rmdir "$sync_dir" 2>/dev/null
    elif [[ -n "$sync_dir" ]]; then
      command rmdir "$sync_dir" 2>/dev/null
    fi
    if [[ -n "$sync_r" ]]; then
      function TRAPEXIT {
        [[ -n "$sync_r" ]] && { exec {sync_r}<&-; } 2>/dev/null
        [[ -n "$sync_w" ]] && { exec {sync_w}>&-; } 2>/dev/null
      }
    fi
    (
      [[ -n "$sync_w" ]] && { exec {sync_w}>&-; } 2>/dev/null
      cd "$repo" && DOT_CONFIGS_UU_RENDER=1 DOT_CONFIGS_UU_SYNC_FD="$sync_r" DOT_CONFIGS_UU_SYNC_TOKEN="$sync_token" ./install.sh "$@"
    ) 2>&1 | {
      _dot_configs_uu_render
      # Close sync_w as soon as the renderer exits so install.sh gets EOF
      # immediately instead of waiting out the sync timeout.
      if [[ -n "$sync_w" ]]; then
        { exec {sync_w}>&-; } 2>/dev/null
        sync_w=""
      fi
    }
    rc=${pipestatus[1]}
    if [[ -n "$sync_r" ]]; then
      { exec {sync_r}<&-; } 2>/dev/null
      sync_r=""
    fi
    if [[ -n "$sync_w" ]]; then
      { exec {sync_w}>&-; } 2>/dev/null
      sync_w=""
    fi
  fi

  local log="${DOT_CONFIGS_INSTALL_LOG:-$HOME/Library/Logs/dot-configs-install.log}" home="$HOME" tilde="~"
  log="${log/#$home/$tilde}"
  if (( rc )); then
    print -u2 -r -- "${B}${RED}✘ uu: install.sh failed${R} ${D}(exit $rc)${R}"
    # Only this run's lines; an argument error before logging was shown already.
    (( logged && ${#tail_lines} )) && print -u2 -rl -- "${tail_lines[@]}"
    (( logfile )) && print -u2 -r -- "    ${D}full log: $log${R}"
    return 1
  fi
  local note=""
  (( warnings )) && note=" ${YELLOW}${warnings} warning$( (( warnings > 1 )) && print s)${R}"
  print -r -- "${B}${GREEN}✔ uu: done${R}${note}  ${I}open a new tab to load shell changes${R}"
  if (( logfile )); then
    print -r -- "    ${D}log $log${R}"
  elif (( logged )); then
    print -r -- "    ${D}${I}no install log was written${R}"
  fi
}

# Only the bottom line is transient; never move up into scrollback or hide the cursor.
function _dot_configs_uu_erase {
  if (( drawn )); then printf '\r\033[K'; drawn=0; fi
}

function _dot_configs_uu_frame {
  (( live && !paused )) && [[ -n "$step" ]] || return 0
  local width=${COLUMNS:-80} row glyph
  (( width > 2 )) || { _dot_configs_uu_erase; return 0; }
  glyph=${frames[frame]}
  # The animated payload uses single-cell ASCII. Permanent item rows retain the
  # full label, including Unicode; truncating arbitrary code points is not wcwidth.
  row=" $(( SECONDS - step_seen ))s  $step${activity:+  $activity}"
  row="${row//[^ -~]/?}"
  row="${row:0:$((width - 2))}"
  printf '\r\033[K%s%s%s%s' "$BLUE" "$glyph" "$R" "$row"
  drawn=1; frame=$((frame % ${#frames} + 1)); last_tick=$SECONDS
}

function _dot_configs_uu_step_end {
  local secs=$(( SECONDS - step_seen )) mark="${GREEN}✔" suffix=""
  if [[ -n "$1" && -n "$step_at" ]]; then secs=$(( 10#$1 - 10#$step_at )); fi
  (( secs < 0 )) && secs=0
  (( attention )) && mark="${YELLOW}!"
  if [[ "$2" == stopped ]]; then mark="${RED}✘"; suffix="${activity:+  $activity}"; fi
  _dot_configs_uu_erase
  printf '    %s%s %-19s %s%ss%s%s\n' "$mark" "$R" "$step" "$D" "$secs" "$R" "$suffix"
  step='' activity='' attention=0 paused=0
}

# Read complete log records. A timed sysread (rather than a timed line read)
# preserves partial lines across ticks and distinguishes idle input from EOF.
function _dot_configs_uu_render {
  emulate -L zsh
  setopt extended_glob
  local line text kind rest cli id ver old n i pad current=0 wname=0 wver=0
  local step='' step_at='' step_seen=0 now activity='' attention=0 paused=0 live=0 drawn=0
  local buf='' chunk read_rc frame=1 last_tick=0 state label color
  local -a notes words kinds ids olds vers clis uptodate frames read_args
  frames=( '⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏' )
  case "${LC_ALL:-${LC_CTYPE:-$LANG}}" in *[Uu][Tt][Ff]*8*) ;; *) frames=('|' '/' '-' '\') ;; esac
  if [[ -t 1 && -n "$R" ]] && zmodload zsh/system 2>/dev/null; then live=1; fi
  while :; do
    if (( live )); then
      while [[ "$buf" != *$'\n'* ]]; do
        read_args=()
        if [[ -n "$step" ]] && (( !paused )); then read_args=(-t 0.15); fi
        sysread -i 0 -s 8192 "${read_args[@]}" chunk; read_rc=$?
        case "$read_rc" in
          0) buf+="$chunk" ;;
          4) _dot_configs_uu_frame ;;
          *) [[ -n "$buf" ]] || break 2; buf+=$'\n'; break ;;
        esac
      done
      line="${buf%%$'\n'*}"; buf="${buf#*$'\n'}"
    else
      IFS= read -r line || [[ -n "$line" ]] || break
    fi
    _dot_configs_uu_plain "$line"; text="$REPLY"
    text="${text#\[[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]\] }"
    if [[ -n "${sync_w:-}" && -n "${sync_token:-}" && "$text" == "Step: sync $sync_token "* ]]; then
      _dot_configs_uu_erase
      paused=1
      [[ "${text#Step: sync $sync_token }" == brew-tty-* ]] && paused=2
      print -u "$sync_w" -r -- "${text#Step: sync $sync_token }"
      continue
    fi
    if (( ! logged )); then
      case "$text" in
        "Install log: "*) logged=1 logfile=1; continue ;;
        "Warning: cannot write install log"*) logged=1; continue ;;
      esac
      print -r -- "$text"
      continue
    fi
    # Blank lines and step markers say nothing about a failure; the step rows do.
    if [[ -n "$text" && "$text" != "Step: "* && "$text" != "Item: "* ]]; then
      tail_lines+=("$text")
      (( ${#tail_lines} > 20 )) && shift tail_lines
    fi
    case "$text" in
      "Step: "*" @"|"Step: "*" @"[0-9]*)
        # install.sh's "Step: <name> @<epoch>" (the epoch is empty if date
        # failed). Close the open row; "pause" and "done" open none.
        rest="${text#Step: }"
        now="${rest##* @}"
        # Not install.sh's marker (hook output that only looks like one).
        [[ "$now" == *[!0-9]* ]] && continue
        rest="${rest% @*}"
        # Private hook output is not an install step or a source of activity.
        [[ "$step" == 'Local hook' && "$rest" != done ]] && continue
        [[ -n "$step" ]] && _dot_configs_uu_step_end "$now" ''
        case "$rest" in done|pause) continue ;; esac
        step="$rest"; step_at="$now"; step_seen=$SECONDS; frame=1; paused=0
        [[ "$step" == 'Local hook' ]] && paused=1
        print -r -- "    ${D}·${R} ${B}$step${R}"
        _dot_configs_uu_frame ;;
      "Item: "*" | "*)
        [[ -n "$step" && "$step" != 'Local hook' ]] || continue
        (( paused == 2 )) && paused=0
        rest="${text#Item: }"; state="${rest%% | *}"; label="${rest#* | }"
        [[ -n "$label" ]] || continue
        color=$D
        case "$state" in
          checking|installing|updating|refreshing|running)
            activity="$state $label"
            if (( live )); then _dot_configs_uu_frame; continue; fi ;;
          failed) color=$RED; attention=1; activity='' ;;
          installed|updated|removed|fixed) color=$GREEN; activity='' ;;
          current|ok|skipped|loaded|healthy|linked|active|merged|secure|ready) activity='' ;;
          *) continue ;;
        esac
        # A plugin command's zero exit is not its version result. report_plugins
        # supplies the actual outcome; don't print both 'ok' and 'current'.
        if [[ "$step" == Plugins && "$state" == ok && ( "$label" == 'claude plugin '* || "$label" == 'copilot plugin '* ) ]]; then
          _dot_configs_uu_frame; continue
        fi
        _dot_configs_uu_erase
        print -r -- "      ${color}${state}${R}  $label"
        _dot_configs_uu_frame ;;
      *"ACTION REQUIRED:"*)
        _dot_configs_uu_erase; attention=1
        print -r -- "${B}${YELLOW}!! ACTION REQUIRED:${R} ${B}${text#*ACTION REQUIRED: }${R}" ;;
      "Error: "*)
        _dot_configs_uu_erase; attention=1
        print -r -- "${B}${RED}✘${R} ${text#Error: }" ;;
      "Warning: "*)
        attention=1
        notes+=("${text#Warning: }") ;;
      "Apollo config: "*"could not"*|"Apollo config: "*"commit or discard"*|"Apollo config: "*"kept the current checkout"*|"Apollo config: "*"not checked out"*)
        attention=1; notes+=("$text") ;;
      "Plugin updated: "*|"Plugin installed: "*|"Plugin current: "*|"Plugin ok: "*)
        kind="${text#Plugin }"; kind="${kind%%:*}"
        rest="${text#*: }"
        cli="${rest##* \(}"; cli="${cli%\)}"
        words=(${=rest% \(*})
        id="${words[1]}"
        old="" ver="${words[2]:-}"
        [[ "$kind" == updated ]] && old="${words[2]}" ver="${words[4]}"
        if [[ "$step" == Plugins ]]; then
          _dot_configs_uu_erase
          label="$cli plugin $id"; color=$D
          case "$kind" in
            updated) color=$GREEN; label+=" $old → $ver" ;;
            installed) color=$GREEN; label+=" $ver" ;;
            current) label+=" $ver" ;;
          esac
          print -r -- "      ${color}${kind}${R}  $label"
        fi
        # One row per plugin result; CLIs share a row only when the result matches.
        n=0
        for (( i = 1; i <= ${#ids}; i++ )); do
          if [[ "${kinds[i]}|${ids[i]}|${olds[i]}|${vers[i]}" == "$kind|$id|$old|$ver" ]]; then n=$i; break; fi
        done
        if (( n )); then
          clis[n]+=", $cli"
        else
          kinds+=("$kind") ids+=("$id") olds+=("$old") vers+=("$ver") clis+=("$cli")
        fi ;;
    esac
    (( live && last_tick < SECONDS )) && _dot_configs_uu_frame
  done
  # Input ended inside a step: install.sh stopped there.
  [[ -n "$step" ]] && _dot_configs_uu_step_end "" stopped
  warnings=${#notes}
  for (( i = 1; i <= ${#ids}; i++ )); do
    if [[ "${kinds[i]}" == current ]]; then
      (( ${uptodate[(Ie)${ids[i]}]} )) || uptodate+=("${ids[i]}")
      continue
    fi
    id="${ids[i]%%@*}"
    (( ${#id} > wname )) && wname=${#id}
    n=${#vers[i]}; [[ -n "${olds[i]}" ]] && n=$(( ${#olds[i]} + 3 + ${#vers[i]} ))
    (( n > wver )) && wver=$n
  done
  if (( ${#ids} )); then
    print -r -- "${B}${BLUE}==>${R} ${B}Plugins${R}"
    for kind in updated installed ok; do
      for (( i = 1; i <= ${#ids}; i++ )); do
        [[ "${kinds[i]}" == "$kind" ]] || continue
        id="${ids[i]%%@*}"
        printf -v pad '%*s' $(( wname - ${#id} )) ''
        if [[ "$kind" == updated ]]; then
          printf -v rest '%*s' $(( wver - ${#olds[i]} - 3 - ${#vers[i]} )) ''
          print -r -- "    ${B}${GREEN}updated${R}  ${B}${id}${R}${pad}  ${D}${olds[i]}${R} → ${B}${GREEN}${vers[i]}${R}${rest}  ${I}${clis[i]}${R}"
        elif [[ "$kind" == ok ]]; then
          printf -v rest '%*s' "$wver" ''
          print -r -- "    ${B}${GREEN}ok${R}       ${B}${id}${R}${pad}  ${rest}  ${I}${clis[i]}${R}"
        else
          printf -v rest '%*s' $(( wver - ${#vers[i]} )) ''
          print -r -- "    ${B}${GREEN}new${R}      ${B}${id}${R}${pad}  ${GREEN}${vers[i]}${R}${rest}  ${I}${clis[i]}${R}"
        fi
      done
    done
    current=${#uptodate}
    if (( current )); then
      n="plugins are"; (( current == 1 )) && n="plugin is"
      print -r -- "    ${D}${I}$current $n up to date${R}"
    fi
  fi
  if (( warnings )); then
    print -r -- "${B}${YELLOW}==> Needs attention${R}"
    for line in "${notes[@]}"; do print -r -- "    ${YELLOW}!${R} $line"; done
  fi
}
