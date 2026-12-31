# acc [words]
#
# Opens Claude Code in Apollo TUI, with the current folder as its workspace. The words name the
# workspace (none: the folder's name).
#
# When Claude Code already runs in this folder in Apollo, acc goes there instead of starting another.
# Claude is started by `cc` (config/zsh/cc.zsh) in the new pane, so it has the same defaults, and its
# shell stays when it ends. From inside Apollo, the window you are in goes to the workspace.

unalias acc 2>/dev/null
unfunction acc 2>/dev/null
function acc {
  emulate -L zsh
  local IFS=' ' tool
  for tool in apollo jq; do
    (( $+commands[$tool] )) || { print -ru2 -- "acc: $tool is not installed"; return 1; }
  done
  local folder=${PWD:A} label="$*" panes found made pane workspace
  [[ -n $label ]] || label=${folder:t}
  [[ -n $label ]] || label=/
  panes=$(command apollo pane list --json) || return
  found=$(print -r -- "$panes" | command jq -r --arg folder "$folder" \
    'first(.result.panes[]? | select(.agent == "claude" and .cwd == $folder) | [.workspace_id, .pane_id] | @tsv) // empty') || return
  if [[ -n $found ]]; then
    IFS=$'\t' read -r workspace pane <<<"$found"
    command apollo agent focus "$pane" >/dev/null || return
  else
    made=$(command apollo workspace create --cwd "$folder" --label "$label" --no-focus) || return
    IFS=$'\t' read -r workspace pane < <(print -r -- "$made" \
      | command jq -r '.result | [.workspace.workspace_id, .root_pane.pane_id] | @tsv')
    [[ -n $workspace && -n $pane ]] || { print -ru2 -- 'acc: Apollo made no workspace'; return 1; }
    command apollo pane run "$pane" cc >/dev/null || return
  fi
  if [[ -n ${APOLLO_PANE_ID:-} ]]; then
    command apollo workspace focus "$workspace" >/dev/null
  else
    command apollo --workspace "$workspace"
  fi
}
