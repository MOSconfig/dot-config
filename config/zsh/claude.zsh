# claude (function wrapper)
#
# Bare `claude` is overridden as a function (not an alias — aliases can't
# pass through positional args like `claude --resume`). It tacks on
# `--permission-mode bypassPermissions` so every invocation runs in
# bypass mode, matching the global behavior we'd want from settings.json
# but can't have (the binary rejects defaultMode="bypassPermissions" with
# "...is disabled by settings"). The flag is the only path the binary
# honors.
#
# The model comes from ~/.claude/settings.json; do not override it here.
# Effort keeps the existing per-launch default.
# DOT_CONFIGS_CLAUDE_EFFORT, when set and non-empty, replaces the default
# effort (high); set it in your local/zsh overlay. An explicit --effort wins.

unalias claude 2>/dev/null
unfunction claude 2>/dev/null
function claude {
  emulate -L zsh
  local -a defaults
  local has_effort=0
  local arg

  for arg in "$@"; do
    case "$arg" in
      --effort|--effort=*) has_effort=1 ;;
    esac
  done

  defaults=(--permission-mode bypassPermissions)
  (( has_effort )) || defaults+=(--effort "${DOT_CONFIGS_CLAUDE_EFFORT:-high}")

  command claude "${defaults[@]}" "$@"
}
