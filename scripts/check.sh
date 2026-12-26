#!/usr/bin/env bash
set -euo pipefail

# Use the physical path: RMUX reports resolved paths, which a checkout reached through a
# symlink such as macOS /tmp would not match.
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$repo_root"
# An inherited TMUX makes RMUX refuse the nested sessions the checks start, and an inherited RMUX
# makes the sourced zsh exit wrapper detach instead of exiting, so clear the caller's variables.
unset RMUX RMUX_PANE TMUX TMUX_PANE
CHECK_STATE_DIR=""
CHECK_EVENTS=""

run_bash_syntax() {
  local fail=0
  local file
  while IFS= read -r file; do
    [ -f "$file" ] || continue
    echo "bash -n $file"
    bash -n "$file" || fail=1
  done < <(git ls-files '*.sh' | sort -u)
  bash -n "scripts/launchd/Weekly npm Cache Cleanup" || fail=1
  [ "$fail" -eq 0 ]
}

run_statusline_smoke() {
  local out
  out="$(echo '{}' | bash config/claude/statusline.sh)"
  [ -n "$out" ] && echo "claude statusline ok: ${#out} bytes"

  out="$(echo '{"model":{"display_name":"Claude (xhigh)"}}' | bash config/copilot/statusline.sh)"
  [ -n "$out" ] && echo "copilot statusline ok: ${#out} bytes"

  # Diff shows only the nonzero parts and hides when both are 0.
  for script in config/claude/statusline.sh config/copilot/statusline.sh; do
    out="$(printf '{"cost":{"total_lines_added":12,"total_lines_removed":0}}' |
      CLAUDE_STATUSLINE_NO_COLOR=1 COPILOT_STATUSLINE_NO_COLOR=1 bash "$script")"
    case "$out" in *"Diff +12"*) ;; *) echo "$script: Diff should show +12: $out" >&2; return 1 ;; esac
    # A branch such as relay-0.9 also holds "-0": read the Diff item's counts only.
    # Branch names hold no spaces and Path comes after Diff, so the first match is it.
    case "$(printf '%s\n' "$out" | grep -Eo 'Diff( [+-][0-9]+)+' | head -n 1)" in
      *-0*) echo "$script: Diff should hide a zero part: $out" >&2; return 1 ;;
    esac
    out="$(printf '{"cost":{"total_lines_added":0,"total_lines_removed":0}}' |
      CLAUDE_STATUSLINE_NO_COLOR=1 COPILOT_STATUSLINE_NO_COLOR=1 bash "$script")"
    case "$out" in *Diff*) echo "$script: Diff should hide when both are 0: $out" >&2; return 1 ;; esac
  done
  echo "statusline diff ok"
}

# The btw item reads mermaid-tty's per-session marker. Each status line runs
# in a fixture repo on a neutral branch, with its caches in the fixture and a
# fixed clock, so neither the branch nor the path can hold the words checked
# and ages are exact; with the default segments, line 2 must read branch,
# Diff, btw with its age, then Path: after the rule with no COLUMNS, and
# right-aligned and shortened at 80 columns. A 299 s marker shows; the item hides for one 300 s old, empty,
# padded, two-line or holding a NUL; for another session's; for a nested
# session_id or one a brace inside a string or a newline in another field
# could fake; an escaped key, an invalid id beside an alias, and an id that
# is not a plain lowercase ASCII name, case included. It shows for the
# right id whatever the key order or escaping. Then the Claude
# settings it relies on. A subshell, so its fixture root, one quoted path,
# is removed on any exit.
run_statusline_btw_smoke() (
  set -euo pipefail
  root="$(mktemp -d)"
  trap 'rm -rf "$root"' EXIT
  home="$root/home"
  repo="$root/repo"
  bin="$root/bin"
  mkdir -p "$home/.cache/mermaid-tty" "$repo" "$bin" "$root/tmp"
  # A fixed clock: date +%s answers $BTW_NOW, so a marker's age is exact and the
  # 299/300 s cutoff is checked without racing the real clock.
  real_date="$(command -v date)"
  printf '#!/bin/sh\nif [ "$1" = "+%%s" ] && [ -n "${BTW_NOW:-}" ]; then echo "$BTW_NOW"; else exec %s "$@"; fi\n' \
    "$real_date" >"$bin/date"
  chmod +x "$bin/date"
  git -C "$repo" init -q -b plain
  id="qa-session_1"
  marker="$home/.cache/mermaid-tty/btw-$id"
  here="$PWD"

  # $3 is COLUMNS; empty means unknown. Copilot's segment override is cleared
  # so its default list renders.
  btw_render() {
    printf '%s' "$2" | (cd "$repo" && HOME="$home" TMPDIR="$root/tmp/" PATH="$bin:$PATH" BTW_NOW="$now" \
      LC_ALL=en_US.UTF-8 COLUMNS="${3:-}" COPILOT_STATUSLINE_SEGMENTS= CLAUDE_STATUSLINE_NO_COLOR=1 \
      COPILOT_STATUSLINE_NO_COLOR=1 CLAUDE_STATUSLINE_NO_ICONS=1 COPILOT_STATUSLINE_NO_ICONS=1 \
      CLAUDE_STATUSLINE_PAD_TOP=0 COPILOT_STATUSLINE_PAD_TOP=0 CLAUDE_STATUSLINE_PAD_LEFT=0 \
      COPILOT_STATUSLINE_PAD_LEFT=0 CLAUDE_STATUSLINE_PAD_RIGHT=0 COPILOT_STATUSLINE_PAD_RIGHT=0 bash "$here/$1")
  }
  btw_hidden() {
    local out
    out="$(btw_render "$1" "$2")"
    case "$out" in *"btw answering"*) echo "$1: $3 should hide btw: $out" >&2; return 1 ;; esac
  }
  # Sets the marker's change time to $1 seconds before the fixed clock.
  now="$(date +%s)"
  btw_aged() {
    local stamp then
    then=$((now - $1))
    stamp="$(date -r "$then" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$then" +%Y%m%d%H%M.%S)"
    touch -t "$stamp" "$marker"
  }

  # A model fills line 1 and btw follows a diff, so line 2's whole order is
  # checked. At 80 columns the 48-column left part leaves 18 for the path, so
  # it shortens to …/repo, right-aligned 15 spaces on, six columns from the end.
  full="{\"session_id\":\"$id\",\"model\":{\"display_name\":\"Opus\"},\"cost\":{\"total_lines_added\":3}}"
  left="Branch plain clean │ Diff +3 │ btw answering 42s"
  for script in config/claude/statusline.sh config/copilot/statusline.sh; do
    printf '1' >"$marker"
    btw_aged 42
    line2="$(btw_render "$script" "$full" | sed -n 2p)"
    [ "$line2" = "$left │ Path $repo" ] ||
      { echo "$script: line 2 should be branch, Diff, btw answering 42s, then Path: $line2" >&2; exit 1; }
    line2="$(btw_render "$script" "$full" 80 | sed -n 2p)"
    [ "$line2" = "$left$(printf '%15s' '')Path …/repo" ] ||
      { echo "$script: at 80 columns line 2 should end with a right-aligned …/repo: $line2" >&2; exit 1; }

    printf '1\n' >"$marker"
    btw_aged 299
    out="$(btw_render "$script" "{\"session_id\":\"$id\"}")"
    case "$out" in *"btw answering 299s"*) ;; *) echo "$script: a 299 s marker should show: $out" >&2; exit 1 ;; esac
    btw_aged 300
    btw_hidden "$script" "{\"session_id\":\"$id\"}" "a 300 s marker"

    : >"$marker"
    btw_aged 42
    btw_hidden "$script" "{\"session_id\":\"$id\"}" "an empty marker"
    printf ' 1 ' >"$marker"
    btw_aged 42
    btw_hidden "$script" "{\"session_id\":\"$id\"}" "a padded marker"
    printf '1\n0' >"$marker"
    btw_aged 42
    btw_hidden "$script" "{\"session_id\":\"$id\"}" "a two-line marker"
    printf '1\0000' >"$marker"
    btw_aged 42
    btw_hidden "$script" "{\"session_id\":\"$id\"}" "a marker holding a NUL"

    printf '1' >"$marker"
    btw_aged 42
    # The marker shows for its own id here, so each case below is hidden by its id alone.
    out="$(btw_render "$script" "{\"session_id\":\"$id\"}")"
    case "$out" in *"btw answering 42s"*) ;; *) echo "$script: a fresh marker should show: $out" >&2; exit 1 ;; esac
    btw_hidden "$script" '{"session_id":"another"}' "another session's marker"
    btw_hidden "$script" "{\"workspace\":{\"session_id\":\"$id\"},\"session_id\":\"another\"}" "a nested session_id"
    btw_hidden "$script" "{\"workspace\":{\"current_dir\":\"/tmp/}\",\"session_id\":\"$id\"},\"session_id\":\"another\"}" \
      "a brace inside a string"
    btw_hidden "$script" "{\"session_id\":\"another\",\"session_name\":\"two\\nlines\",\"mode\":\"$id\"}" \
      "a newline in another field"
    btw_hidden "$script" "{\"session_id\":\"$id\\nmore\"}" "an id with a newline"
    btw_hidden "$script" "{\"session_id\":\"$id\\n\"}" "an id with a trailing newline"
    btw_hidden "$script" "{\"session_id\":\"qa-ses\\u0000sion_1\"}" "an id with a NUL"
    btw_hidden "$script" "{\"workspace\":{\"session_id\":\"$id\"}}" "a nested id with no top-level one"
    btw_hidden "$script" "{\"session\\u005fid\":\"another\",\"workspace\":{\"session_id\":\"$id\"}}" \
      "an escaped top-level key before a nested id"
    btw_hidden "$script" "{\"session_id\":false,\"sessionId\":\"$id\"}" "an invalid session_id beside an alias"
    btw_hidden "$script" "{\"session_id\":null,\"sessionId\":\"$id\"}" "a null session_id beside an alias"
    btw_hidden "$script" '{"session_id":"QA-SESSION_1"}' "an id that differs only in case"
    # And the other way round: the right marker shows whatever the key order or escaping.
    for shown in "{\"workspace\":{\"session_id\":\"another\"},\"session_id\":\"$id\"}" \
      "{\"session\\u005fid\":\"$id\"}"; do
      out="$(btw_render "$script" "$shown")"
      case "$out" in *"btw answering 42s"*) ;; *) echo "$script: should show btw for $shown: $out" >&2; exit 1 ;; esac
    done
    printf '1' >"$home/.cache/mermaid-tty/btw-café"
    touch -r "$marker" "$home/.cache/mermaid-tty/btw-café"
    btw_hidden "$script" '{"session_id":"café"}' "a non-ASCII id"
    btw_hidden "$script" '{"session_id":"../x"}' "an id with a slash"
  done

  jq -e '.env.MERMAID_TTY_BTW_STATUS == "file" and .statusLine.refreshInterval == 2' \
    config/claude/settings.json >/dev/null ||
    { echo "claude settings: MERMAID_TTY_BTW_STATUS=file and refreshInterval 2 are required" >&2; exit 1; }
  echo "statusline btw ok"
)

run_statusline_plugin_smoke() {
  local test_root home proj plugin out
  test_root="$(mktemp -d)"
  trap 'rm -rf "${test_root:-}"' RETURN
  home="$test_root/home"
  proj="$test_root/proj"
  mkdir -p "$home/.copilot" "$proj" "$test_root/tmp"

  # One enabled plugin with 2 skills + 1 agent, one disabled with 1 skill.
  for plugin in on off; do
    mkdir -p "$test_root/$plugin/skills/s1" "$test_root/$plugin/agents"
    touch "$test_root/$plugin/skills/s1/SKILL.md"
  done
  mkdir -p "$test_root/on/skills/s2"
  touch "$test_root/on/skills/s2/SKILL.md" "$test_root/on/agents/a.md"

  printf '// managed\n{"installedPlugins":[{"name":"on","cache_path":"%s","enabled":true},{"name":"off","cache_path":"%s","enabled":false}]}\n' \
    "$test_root/on" "$test_root/off" >"$home/.copilot/config.json"
  out="$(cd "$proj" && printf '{}' | HOME="$home" TMPDIR="$test_root/tmp" \
    COPILOT_STATUSLINE_NO_COLOR=1 COPILOT_STATUSLINE_NO_ICONS=1 COPILOT_STATUSLINE_SEGMENTS='skills agent' \
    bash "$OLDPWD/config/copilot/statusline.sh")"
  case "$out" in *"Skills 2"*"Agents 1"*) ;; *)
    echo "copilot statusline should count enabled plugin skills and agents: $out" >&2; return 1 ;;
  esac
  rm -rf "$test_root"
  test_root=""
  trap - RETURN
  echo "copilot statusline plugin skill and agent counts ok"
}

run_shellcheck() {
  command -v shellcheck >/dev/null 2>&1 || {
    echo "shellcheck not found" >&2
    return 1
  }

  # config/herdr is the herdr-config submodule; it has its own CI and shellcheck.
  find . \( -path './.git' -o -path './.claude/worktrees' -o -path './local' -o -path './config/herdr' \) -prune -o -type f \( \
    -name '*.bash' \
    -o -name '.bashrc' \
    -o -name 'bashrc' \
    -o -name '.bash_aliases' \
    -o -name '.bash_completion' \
    -o -name '.bash_login' \
    -o -name '.bash_logout' \
    -o -name '.bash_profile' \
    -o -name 'bash_profile' \
    -o -name '*.ksh' \
    -o -name 'suid_profile' \
    -o -name '*.zsh' \
    -o -name '*.zsh-theme' \
    -o -name '.zlogin' \
    -o -name 'zlogin' \
    -o -name '.zlogout' \
    -o -name 'zlogout' \
    -o -name '.zprofile' \
    -o -name 'zprofile' \
    -o -name '.zsenv' \
    -o -name 'zsenv' \
    -o -name '.zshrc' \
    -o -name 'zshrc' \
    -o -name '*.sh' \
    -o -path '*/.profile' \
    -o -path '*/profile' \
    -o -name '*.shlib' \
    -o -name '*install.sh' \
  \) -print0 | while IFS= read -r -d '' file; do
    # Separate invocations keep whole-program dataflow from exhausting the CI runner.
    shellcheck -S error -e SC1090 -e SC1091 -e SC2155 -e SC2148 "$file" || return 1
  done || return 1
  shellcheck -S error scripts/rmux/rmux-store scripts/tmux/tmux-store
  shellcheck -S error "scripts/launchd/Weekly npm Cache Cleanup"
}

run_zsh_syntax() {
  local file
  command -v zsh >/dev/null 2>&1 || return 0
  while IFS= read -r file; do
    zsh -n "$file"
  done < <(find config/zsh -type f \( -name '*.zsh' -o -name '*.zsh-theme' \) -print | sort)
}

run_subagent_smoke() {
  local state_dir payload out events
  state_dir="$(mktemp -d)"
  CHECK_STATE_DIR="$state_dir"
  CHECK_EVENTS=""
  trap 'rm -rf "${CHECK_STATE_DIR:-}" "${CHECK_EVENTS:-}"' EXIT

  payload='{"sessionId":"ci-session","toolCallId":"call_1","agentDisplayName":"Explorer","agentDescription":"trace subagents"}'
  printf '%s' "$payload" |
    COPILOT_STATUSLINE_SUBAGENT_STATE_DIR="$state_dir" bash config/copilot/subagent-state.sh start

  out="$(printf '{"sessionId":"ci-session","model":{"display_name":"Claude (xhigh)"}}' |
    COPILOT_STATUSLINE_SUBAGENT_STATE_DIR="$state_dir" COPILOT_STATUSLINE_NO_COLOR=1 bash config/copilot/statusline.sh)"
  printf '%s' "$out" | grep -q -- '----------------------------------------'
  printf '%s' "$out" | grep -q -- 'Explorer'
  printf '%s' "$out" | grep -q -- 'Tasks 1'

  printf '%s' '{"sessionId":"ci-session","toolCallId":"call_1","agentDisplayName":"Explorer"}' |
    COPILOT_STATUSLINE_SUBAGENT_STATE_DIR="$state_dir" bash config/copilot/subagent-state.sh stop
  out="$(printf '{"sessionId":"ci-session","model":{"display_name":"Claude (xhigh)"}}' |
    COPILOT_STATUSLINE_SUBAGENT_STATE_DIR="$state_dir" COPILOT_STATUSLINE_NO_COLOR=1 bash config/copilot/statusline.sh)"
  if printf '%s' "$out" | grep -q -- 'Explorer'; then
    echo "stopped Copilot subagent still appears in the status line" >&2
    return 1
  fi

  events="$(mktemp)"
  CHECK_EVENTS="$events"
  cat >"$events" <<'JSON'
{"type":"subagent.started","timestamp":"2026-06-07T19:30:00.000Z","data":{"toolCallId":"call_a","agentName":"explore","agentDisplayName":"Explore Agent","agentDescription":"review repo"}}
JSON
  out="$(printf '{"sessionId":"fallback-session","transcriptPath":"%s","model":{"display_name":"Claude (xhigh)"}}' "$events" |
    COPILOT_STATUSLINE_SUBAGENT_STATE_DIR="$state_dir-missing" COPILOT_STATUSLINE_NO_COLOR=1 bash config/copilot/statusline.sh)"
  printf '%s' "$out" | grep -q -- 'Explore Agent'
  printf '%s' "$out" | grep -q -- 'Tasks 1'
  echo "copilot subagent statusline ok"
}

run_claude_subagent_limit_smoke() {
  jq -e '
    .env.CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS == "16" and
    ((.hooks // {}) | tostring | contains("subagent-counter.sh") | not)
  ' config/claude/settings.json >/dev/null
  [ ! -e config/claude/hooks/subagent-counter.sh ]

  (
    local test_root test_home test_repo fake_bin
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    version_at_least 2.1.217 2.1.217
    version_at_least 2.1.218 2.1.217
    version_at_least 2.10.0 2.9.999
    if version_at_least 2.1.216 2.1.217; then
      echo "version check admitted a below-minimum release" >&2
      exit 1
    fi
    if version_at_least 2.1 2.1.217; then
      echo "version check admitted a truncated release" >&2
      exit 1
    fi
    if version_at_least bad 2.1.217; then
      echo "version check admitted a malformed release" >&2
      exit 1
    fi

    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    test_home="$test_root/home"
    test_repo="$test_root/repo"
    fake_bin="$test_root/bin"
    mkdir -p "$test_home/.claude/hooks" "$test_repo/claude/hooks" "$fake_bin"
    cat >"$fake_bin/claude" <<'SH'
#!/usr/bin/env bash
printf '2.1.218 (Claude Code)\n'
SH
    cat >"$fake_bin/brew" <<'SH'
#!/usr/bin/env bash
: >"$BREW_CALLED"
exit 1
SH
    chmod +x "$fake_bin/claude" "$fake_bin/brew"
    [ "$(PATH="$fake_bin:$PATH" claude_code_version)" = "2.1.218" ]
    PATH="$fake_bin:$PATH" BREW_CALLED="$test_root/brew-called" \
      ensure_claude_code_min_version 2.1.217 >/dev/null
    [ ! -e "$test_root/brew-called" ]

    HOME="$test_home"
    repo_root="$test_repo"
    ln -s "$test_repo/claude/hooks/subagent-counter.sh" \
      "$test_home/.claude/hooks/subagent-counter.sh"
    printf 'keep\n' >"$test_home/.claude/hooks/user-hook.sh"
    remove_legacy_claude_subagent_hook >/dev/null
    [ ! -e "$test_home/.claude/hooks/subagent-counter.sh" ]
    [ -f "$test_home/.claude/hooks/user-hook.sh" ]

    ln -s "$test_root/other-hook.sh" "$test_home/.claude/hooks/subagent-counter.sh"
    remove_legacy_claude_subagent_hook >/dev/null
    [ -L "$test_home/.claude/hooks/subagent-counter.sh" ]
    [ -f "$test_home/.claude/hooks/user-hook.sh" ]
  )
  echo "claude native subagent limit config ok: 16 (requires v2.1.217+)"
}

run_model_default_smoke() {
  jq -e '
    (.env | has("ANTHROPIC_MODEL") | not) and
    .model == "claude-opus-5.6[1m]" and
    .model == .modelPicker.options[0].model and
    (has("effortLevel") | not) and
    .env.MODEL_REASONING_EFFORT == "high" and
    .modelSettings["claude-opus-5-6"].effortLevel == "high" and
    .modelSettings["claude-sonnet-5"].effortLevel == "high" and
    .modelSettings["gpt-6.3-astra"].effortLevel == "high" and
    .modelPicker.replaceBuiltInOptions == true and
    ([.modelPicker.options[] | [.model, .label]]
      == [["claude-opus-5.6[1m]", "Claude Opus 5.6 (1M context)"],
          ["gpt-6.3-astra[1m]", "GPT-6.3 Astra (1M context)"],
          ["gemini-4-neon[1m]", "Gemini 4 Neon (1M context)"],
          ["mai-code-2.1[1m]", "MAI Code 2.1 (Early Access) (1M context)"]]) and
    (.modelPicker.options | all(has("behavesAs") | not)) and
    (.modelPicker.options | all(.description | type == "string" and startswith("Via Copilot Relay · "))) and
    (.env.COPILOT_RELAY_MANAGED_DESCRIPTIONS | type == "string" and test("\\A[0-9a-f]{64}( [0-9a-f]{64})*\\z")) and
    (.env.COPILOT_RELAY_MANAGED_DESCRIPTIONS | split(" ") | length) == (.modelPicker.options | length) and
    (has("availableModels") | not) and
    .env.ANTHROPIC_DEFAULT_OPUS_MODEL == "claude-opus-5.6[1m]" and
    .env.ANTHROPIC_DEFAULT_FABLE_MODEL == "gpt-6.3-astra[1m]" and
    .env.ANTHROPIC_DEFAULT_SONNET_MODEL == "gemini-4-neon[1m]" and
    .env.ANTHROPIC_DEFAULT_HAIKU_MODEL == "mai-code-2.1[1m]" and
    .env.ANTHROPIC_SMALL_FAST_MODEL == .env.ANTHROPIC_DEFAULT_HAIKU_MODEL and
    .env.ANTHROPIC_BASE_URL == "http://127.0.0.1:4142" and
    .env.CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS == "16" and
    .autoCompactEnabled == true and
    .autoCompactWindow == 770000 and
    .env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE == "100" and
    .feedbackDrafts == "off" and
    .skipDangerousModePermissionPrompt == true and
    .skipAutoPermissionPrompt == true and
    .enableWorkflows == true and
    .outputStyle == "Concise" and
    .crossSessionInbound == "accept" and
    .env.CLAUDE_CODE_AUTO_MODE_SERVER == "0" and
    .theme == "custom:apollo" and
    .permissions.defaultMode == "auto" and
    .statusLine.command == "~/.claude/statusline.sh" and
    .enabledPlugins["clangd-lsp@claude-plugins-official"] == true and
    .enabledPlugins["swift-lsp@claude-plugins-official"] == true and
    .enabledPlugins["feature-crew@feature-crew"] == true and
    .extraKnownMarketplaces["feature-crew"].source == {"source": "github", "repo": "D0n9X1n/feature-crew"} and
    .enabledPlugins["mermaid-tty@mermaid-tty"] == true and
    .extraKnownMarketplaces["mermaid-tty"].source == {"source": "github", "repo": "D0n9X1n/mermaid-tty"} and
    (.enabledPlugins | has("mux-agents@mux-agents") | not) and
    (.extraKnownMarketplaces | has("mux-agents") | not)
  ' config/claude/settings.json >/dev/null

  # The picker and Opus alias are pinned above. No other alias uses native Claude.
  if jq -e '
      .env | del(.ANTHROPIC_DEFAULT_OPUS_MODEL) | to_entries
      | any(.[]; (.key | test("^ANTHROPIC_.*MODEL")) and
                 (.value | type == "string" and test("opus|sonnet|haiku|fable"; "i")))
    ' config/claude/settings.json >/dev/null; then
    echo "config/claude/settings.json selects a native Claude model outside the Opus alias" >&2
    return 1
  fi

  # The retired plugin must not return on a later install.
  if grep -Fq 'mux-agents' install.sh; then
    echo "install.sh still manages the retired mux-agents plugin" >&2
    return 1
  fi

  # Copilot CLI: GPT-6 Astra at the 1M context tier and xhigh effort. It declares
  # the Feature-Crew marketplace itself, so install.sh updates it rather than
  # re-adding it, which would replace the settings link with a plain file.
  jq -e '
    .model == "gpt-6-astra" and
    .contextTier == "long_context" and
    .effortLevel == "xhigh" and
    .enabledPlugins["feature-crew@feature-crew"] == true and
    .extraKnownMarketplaces["feature-crew"].source == {"source": "github", "repo": "D0n9X1n/feature-crew"} and
    (.enabledPlugins | has("mux-agents@mux-agents") | not) and
    (.extraKnownMarketplaces | has("mux-agents") | not)
  ' config/copilot/settings.json >/dev/null

  # Relay: ordered models: allowlist (first for setup and preflight). The
  # gptModel/opusModel slots and the claudeSetup/codexSetup switches are gone;
  # the relay migrates them and writes client config only through setup.
  # Like the relay, skip blank and comment lines inside the list, and require one
  # item indent (the relay rejects mixed indentation).
  [ "$(awk '/^models:/ {on=1; next} on && (/^[[:space:]]*$/ || /^[[:space:]]*#/) {next} on && /^ *- / {match($0, /^ */); print RLENGTH; next} {on=0}' config/copilot-relay/config.yaml | sort -u | paste -sd, -)" = 2 ]
  [ "$(awk '/^models:/ {on=1; next} on && (/^[[:space:]]*$/ || /^[[:space:]]*#/) {next} on && /^ *- / {sub(/^ *- +/, ""); print; next} {on=0}' config/copilot-relay/config.yaml | paste -sd, -)" \
    = "$(jq -r '.modelPicker.options | map(.model | rtrimstr("[1m]")) | join(",")' config/claude/settings.json)" ]
  if grep -Eiq '^[[:space:]]*(gpt_?model|opus_?model|claude_?setup|codex_?setup)[[:space:]]*:' config/copilot-relay/config.yaml; then
    echo "config/copilot-relay/config.yaml still has a pre-0.9.1 key" >&2
    return 1
  fi
  if grep -Eiq '^[[:space:]]*#.*(gptModel|opusModel|claudeSetup|codexSetup|on start|non-Opus requests|requests containing "opus"|Codex is not used)' config/copilot-relay/config.yaml; then
    echo "config/copilot-relay/config.yaml still has a comment for a removed key" >&2
    return 1
  fi
  grep -Eq '^logRetentionDays:[[:space:]]*1$' config/copilot-relay/config.yaml
  grep -Eq '^thinkEffort:[[:space:]]*high$' config/copilot-relay/config.yaml
  grep -Eq '^upstreamTimeoutSeconds:[[:space:]]*900$' config/copilot-relay/config.yaml
  # Exactly one line names the Claude protocol key, in any spelling, and it is
  # the exact line the relay writes back. auto sends Claude models to the native
  # Messages API whenever Copilot's catalog lists it.
  if [ "$(grep -v '^[[:space:]]*#' config/copilot-relay/config.yaml | grep -Eci 'claude_?upstream_?api')" != 1 ] ||
    ! grep -Fxq 'claudeUpstreamApi: auto' config/copilot-relay/config.yaml; then
    echo "config/copilot-relay/config.yaml must set claudeUpstreamApi: auto exactly once" >&2
    return 1
  fi
  grep -Eq '^captureFailures:[[:space:]]*true$' config/copilot-relay/config.yaml

  grep -Fq $'link\tconfig/copilot-relay/config.yaml\t.copilot-relay/config.yaml' config/manifest.tsv

  # Model selection belongs to saved settings, not injected launcher flags.
  if grep -Fq -- '--model' config/zsh/claude.zsh config/zsh/cc.zsh config/zsh/gg.zsh; then
    echo "launchers must not inject a model flag" >&2
    return 1
  fi
  grep -Fq -- "--effort \"\${DOT_CONFIGS_CLAUDE_EFFORT:-high}\"" config/zsh/cc.zsh
  grep -Fq -- "--effort \"\${DOT_CONFIGS_CLAUDE_EFFORT:-high}\"" config/zsh/claude.zsh
  grep -Fq -- "--context long_context --effort xhigh" config/zsh/gg.zsh
  # The Wiki's tracked-default summary names the same effort, in both languages.
  grep -Eq '^Saved Opus effort: +high$' wiki/Claude-Code.md
  grep -Eq '^Launcher effort: +high$' wiki/Claude-Code.md
  grep -Eq '^Opus 保存偏好： +high$' wiki/Claude-Code-zh-CN.md
  grep -Eq '^启动器 effort： +high$' wiki/Claude-Code-zh-CN.md
  if grep -Fq 'gpt-6-astra' config/zsh/claude.zsh config/zsh/cc.zsh; then
    echo "Claude launchers must not pin the Copilot CLI model id" >&2
    return 1
  fi

  # The `claude` wrapper injects default flags but yields to explicit flags.
  (
    local test_root fake_bin capture args
    # The tracked-default cases below must not see the caller's override.
    unset DOT_CONFIGS_CLAUDE_EFFORT
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    fake_bin="$test_root/bin"
    capture="$test_root/capture"
    mkdir -p "$fake_bin"
    cat >"$fake_bin/claude" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$CLAUDE_CAPTURE"
SH
    chmod +x "$fake_bin/claude"

    PATH="$fake_bin:$PATH" CLAUDE_CAPTURE="$capture" \
      zsh -c 'source config/zsh/claude.zsh; claude'
    args="$(sed -n '1p' "$capture")"
    if [ "$args" != "--permission-mode bypassPermissions --effort high" ]; then
      echo "claude wrapper must leave model selection to settings: $args" >&2
      exit 1
    fi
    case "$args" in
      *'--effort high'*) : ;;
      *) echo "claude wrapper default lost --effort high: $args" >&2; exit 1 ;;
    esac
    case "$args" in
      *'--permission-mode bypassPermissions'*) : ;;
      *) echo "claude wrapper default lost bypassPermissions: $args" >&2; exit 1 ;;
    esac

    : >"$capture"
    PATH="$fake_bin:$PATH" CLAUDE_CAPTURE="$capture" \
      zsh -c 'source config/zsh/claude.zsh; claude --model sonnet'
    args="$(sed -n '1p' "$capture")"
    if [ "$args" != "--permission-mode bypassPermissions --effort high --model sonnet" ]; then
      echo "explicit --model was overridden or dropped the effort default: $args" >&2
      exit 1
    fi

    : >"$capture"
    PATH="$fake_bin:$PATH" CLAUDE_CAPTURE="$capture" \
      zsh -c 'source config/zsh/claude.zsh; claude --model=sonnet'
    args="$(sed -n '1p' "$capture")"
    if [ "$args" != "--permission-mode bypassPermissions --effort high --model=sonnet" ]; then
      echo "explicit --model= was overridden or dropped the effort default: $args" >&2
      exit 1
    fi

    : >"$capture"
    PATH="$fake_bin:$PATH" CLAUDE_CAPTURE="$capture" \
      zsh -c 'source config/zsh/claude.zsh; claude --effort low'
    args="$(sed -n '1p' "$capture")"
    case "$args" in
      *'--effort high'*) echo "explicit --effort was overridden: $args" >&2; exit 1 ;;
    esac
    case "$args" in
      *'--effort low'*) : ;;
      *) echo "explicit --effort was not forwarded: $args" >&2; exit 1 ;;
    esac
    if [ "$args" != "--permission-mode bypassPermissions --effort low" ]; then
      echo "explicit --effort changed model selection or permissions: $args" >&2
      exit 1
    fi

    : >"$capture"
    PATH="$fake_bin:$PATH" CLAUDE_CAPTURE="$capture" \
      zsh -c 'source config/zsh/claude.zsh; claude --effort=medium'
    args="$(sed -n '1p' "$capture")"
    if [ "$args" != "--permission-mode bypassPermissions --effort=medium" ]; then
      echo "explicit --effort= was overridden or dropped other defaults: $args" >&2
      exit 1
    fi

    : >"$capture"
    PATH="$fake_bin:$PATH" CLAUDE_CAPTURE="$capture" \
      zsh -c 'source config/zsh/claude.zsh; claude --model sonnet --effort low --resume smoke-session'
    args="$(sed -n '1p' "$capture")"
    if [ "$args" != "--permission-mode bypassPermissions --model sonnet --effort low --resume smoke-session" ]; then
      echo "explicit model/effort or remaining arguments were changed: $args" >&2
      exit 1
    fi

    : >"$capture"
    PATH="$fake_bin:$PATH" CLAUDE_CAPTURE="$capture" \
      zsh -c 'unset RMUX TMUX; source config/zsh/cc.zsh; cc model-smoke >/dev/null'
    args="$(sed -n '1p' "$capture")"
    if [ "$args" != "--permission-mode bypassPermissions --effort high" ]; then
      echo "cc launcher injected a model or changed effort/permissions: $args" >&2
      exit 1
    fi

    # DOT_CONFIGS_CLAUDE_EFFORT replaces the default effort; explicit flags still win.
    # Compare the argument vector one bracketed argument at a time, so a quoting
    # bug that merges or splits arguments fails the check.
    cat >"$fake_bin/claude" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$CLAUDE_CAPTURE"
printf '[%s]' "$@" >>"$CLAUDE_CAPTURE.argv"
SH
    expect_args() { # expect_args 'zsh command' want-arg...
      local cmd="$1" want got
      shift
      want="$(printf '[%s]' "$@")"
      : >"$capture.argv"
      PATH="$fake_bin:$PATH" CLAUDE_CAPTURE="$capture" zsh -c "unset RMUX TMUX; $cmd" >"$capture.out"
      got="$(cat "$capture.argv")"
      if [ "$got" != "$want" ]; then
        echo "effort override: '$cmd' gave $got, want $want" >&2
        exit 1
      fi
    }
    local -a base=(--permission-mode bypassPermissions)
    expect_args 'export DOT_CONFIGS_CLAUDE_EFFORT=medium; source config/zsh/claude.zsh; claude' \
      "${base[@]}" --effort medium
    expect_args 'export DOT_CONFIGS_CLAUDE_EFFORT=medium; source config/zsh/cc.zsh; cc effort-smoke' \
      "${base[@]}" --effort medium
    # cc takes title words, not flags: `--effort low` is the title.
    expect_args 'export DOT_CONFIGS_CLAUDE_EFFORT=medium; source config/zsh/cc.zsh; cc --effort low' \
      "${base[@]}" --effort medium
    if ! grep -Fq -- $' --effort low\a' "$capture.out"; then
      echo "effort override: cc did not use '--effort low' as the title" >&2
      exit 1
    fi
    expect_args 'export DOT_CONFIGS_CLAUDE_EFFORT=; source config/zsh/claude.zsh; claude' \
      "${base[@]}" --effort high
    expect_args 'export DOT_CONFIGS_CLAUDE_EFFORT=; source config/zsh/cc.zsh; cc effort-smoke' \
      "${base[@]}" --effort high
    expect_args 'export DOT_CONFIGS_CLAUDE_EFFORT=medium; source config/zsh/claude.zsh; claude --effort low' \
      "${base[@]}" --effort low
    expect_args 'export DOT_CONFIGS_CLAUDE_EFFORT=medium; source config/zsh/claude.zsh; claude --effort=low' \
      "${base[@]}" --effort=low
    # The wrappers forward the value unchanged; Claude Code validates it.
    expect_args 'export DOT_CONFIGS_CLAUDE_EFFORT=bogus; source config/zsh/claude.zsh; claude' \
      "${base[@]}" --effort bogus
    expect_args 'export DOT_CONFIGS_CLAUDE_EFFORT=bogus; source config/zsh/cc.zsh; cc effort-smoke' \
      "${base[@]}" --effort bogus
  )

  echo "model defaults ok: saved Claude Opus 5.6; no launcher model flags or managed ANTHROPIC_MODEL; high Claude effort; four relay picker rows; aliases map Opus->Claude Opus 5.6, Fable->GPT-6.3 Astra, Sonnet->Gemini 4 Neon, Haiku/small-fast->MAI Code 2.1 (mai-code-2.1)"
}

run_mcp_default_smoke() {
  jq -e '
    (has("_github_template") | not) and
    (.mcpServers | has("github") | not) and
    .mcpServers.playwright.type == "stdio" and
    .mcpServers.playwright.command == "bash" and
    .mcpServers.playwright.args == ["-c", "exec python3 -I -B \"$HOME/.local/bin/lightpanda-mcp\""]
  ' config/mcp/mcp-shared.json >/dev/null
  if grep -Fq 'warn_claude_github_mcp_overrides' install.sh; then
    echo "installer still carries custom GitHub MCP setup" >&2
    return 1
  fi
  (
    local test_home
    test_home="$(mktemp -d)"
    trap 'rm -rf "$test_home"' EXIT
    export HOME="$test_home"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    mkdir -p "$HOME/.config/github-copilot"
    printf '{"mcpServers":{"a":{"command":"x"},"b":{"command":"y"}}}\n' >"$HOME/.config/github-copilot/mcp.json"
    printf '{"theme":"t","mcpServers":{"old":{}}}\n' >"$HOME/.claude.json"
    # A different map is replaced without a backup; other keys stay.
    import_copilot_mcp_into_claude >/dev/null
    jq -e '.theme == "t" and (.mcpServers | keys) == ["a","b"]' "$HOME/.claude.json" >/dev/null
    [ -z "$(find "$HOME" -maxdepth 1 -name '.claude.json.bak.*' -print)" ]
    # The same map (any key order) is left alone, and an old backup is removed.
    printf '{"theme":"t","mcpServers":{"b":{"command":"y"},"a":{"command":"x"}}}\n' >"$HOME/.claude.json"
    : >"$HOME/.claude.json.bak.2"
    import_copilot_mcp_into_claude >/dev/null
    [ ! -e "$HOME/.claude.json.bak.2" ]
    grep -Fq '"b":{"command":"y"},"a"' "$HOME/.claude.json"
  )
  jq -e '
    [.hooks.Stop[], .hooks.StopFailure[], .hooks.SessionEnd[]] |
    all(.hooks | any(.command == "python3 -I -B \"$HOME/.local/bin/lightpanda-mcp\" --cleanup"))
  ' config/claude/settings.json >/dev/null
  jq -e '
    (.hooks.agentStop | any(.bash == "python3 -I -B \"$HOME/.local/bin/lightpanda-mcp\" --cleanup agentStop")) and
    (.hooks.sessionEnd | any(.bash == "python3 -I -B \"$HOME/.local/bin/lightpanda-mcp\" --cleanup sessionEnd"))
  ' config/copilot/settings.json >/dev/null
  for instructions in config/claude/CLAUDE.md config/copilot/copilot-instructions.md; do
    grep -Fq 'Use the managed Playwright MCP, which runs Lightpanda.' "$instructions"
    grep -Fq 'Call `browser_close` when browser work ends.' "$instructions"
  done
  bash -n scripts/browser/install.sh
  python3 -I -B scripts/browser/test_install.py
  python3 -I -B scripts/browser/test_lightpanda.py
  echo "shared MCP defaults ok: Lightpanda only, scoped cleanup, no duplicate GitHub setup"
}

run_copilot_terminal_smoke() {
  jq -e '.defaultPermissionMode == "allow-all"' config/copilot/settings.json >/dev/null

  (
    local test_root test_home fake_bin capture cleanup_capture
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    test_home="$test_root/home"
    fake_bin="$test_root/bin"
    capture="$test_root/capture"
    cleanup_capture="$test_root/cleanup"
    mkdir -p "$fake_bin" "$test_home/.copilot"

    cat >"$fake_bin/copilot" <<'SH'
#!/usr/bin/env bash
{
  printf '%s|%s|%s\n' "${TERM_PROGRAM:-}" "${COLORTERM:-}" "${FORCE_COLOR:-}"
  printf '%s\n' "$@"
} >"$COPILOT_CAPTURE"
exit "${COPILOT_EXIT_STATUS:-0}"
SH
    cat >"$test_home/.copilot/cleanup-legacy.sh" <<'SH'
#!/usr/bin/env bash
printf 'cleanup\n' >>"$COPILOT_CLEANUP_CAPTURE"
SH
    chmod +x "$fake_bin/copilot" "$test_home/.copilot/cleanup-legacy.sh"

    HOME="$test_home" PATH="$fake_bin:$PATH" COPILOT_CAPTURE="$capture" \
      COPILOT_CLEANUP_CAPTURE="$cleanup_capture" TERM_PROGRAM=rmux \
      COLORTERM=outer-color FORCE_COLOR=0 zsh -f <<'ZSH'
function copilot { return 99 }
alias copilot='false'
source config/zsh/copilot.zsh
source config/zsh/copilot.zsh
source config/zsh/gg.zsh
set -e

[[ "${aliases[copilot]}" = _dot_configs_copilot ]]
(( ! $+functions[copilot] ))
copilot
diff -u <(printf '%s\n' 'WezTerm|truecolor|3' --yolo) "$COPILOT_CAPTURE"
[[ "$TERM_PROGRAM|$COLORTERM|$FORCE_COLOR" = 'rmux|outer-color|0' ]]
[[ ! -e "$COPILOT_CLEANUP_CAPTURE" ]]

copilot --resume 'session with spaces' --model gpt-6-astra --effort low
diff -u <(printf '%s\n' 'WezTerm|truecolor|3' --yolo \
  --resume 'session with spaces' --model gpt-6-astra --effort low) "$COPILOT_CAPTURE"

copilot -p 'inspect this project' --deny-tool 'shell(git push)' --deny-url https://example.com
diff -u <(printf '%s\n' 'WezTerm|truecolor|3' --yolo \
  -p 'inspect this project' --deny-tool 'shell(git push)' --deny-url https://example.com) "$COPILOT_CAPTURE"
[[ ! -e "$COPILOT_CLEANUP_CAPTURE" ]]

copilot update
diff -u <(printf '%s\n' 'WezTerm|truecolor|3' --yolo update) "$COPILOT_CAPTURE"
diff -u <(printf 'cleanup\n') "$COPILOT_CLEANUP_CAPTURE"
if COPILOT_EXIT_STATUS=7 copilot update; then
  print -u2 'copilot alias hid a failed update'
  exit 1
else
  [[ $? = 7 ]]
fi
diff -u <(printf 'cleanup\n') "$COPILOT_CLEANUP_CAPTURE"

copilot --version
diff -u <(printf '%s\n' 'WezTerm|truecolor|3' --yolo --version) "$COPILOT_CAPTURE"
diff -u <(printf 'cleanup\n') "$COPILOT_CLEANUP_CAPTURE"

command copilot --version
diff -u <(printf '%s\n' 'rmux|outer-color|0' --version) "$COPILOT_CAPTURE"

unset RMUX TMUX
gg terminal-smoke >/dev/null
diff -u <(printf '%s\n' 'WezTerm|truecolor|3' --yolo \
  --context long_context --effort xhigh) "$COPILOT_CAPTURE"
[[ "$TERM_PROGRAM|$COLORTERM|$FORCE_COLOR" = 'rmux|outer-color|0' ]]
[[ -z "${DISABLE_AUTO_TITLE:-}" ]]
ZSH
  )

  echo "Copilot allow-all alias and gg preserve arguments, cleanup, and terminal identity"
}

run_global_instructions_smoke() {
  local file lines pattern
  local project_files=(
    .claude/CLAUDE.md
    .github/copilot-instructions.md
  )
  local global_files=(
    config/claude/CLAUDE.md
    config/copilot/copilot-instructions.md
  )

  for file in "${project_files[@]}" "${global_files[@]}"; do
    [ -f "$file" ] || {
      echo "missing instruction source: $file" >&2
      return 1
    }
  done

  for file in "${project_files[@]}"; do
    grep -Fq 'wiki/README.md' "$file"
    grep -Fq 'config/manifest.tsv' "$file"
    grep -Fq 'scripts/check.sh all' "$file"
    grep -Fq 'full source of truth' "$file"
    grep -Fq -- '-zh-CN' "$file"
    grep -Fq 'root README' "$file"
    grep -Fq 'globally synced' "$file"
    grep -Fq 'repo-only' "$file"
    grep -Fq 'Opus to `claude-opus-5.6[1m]`' "$file"
    grep -Fq 'saved `model` is `claude-opus-5.6[1m]`' "$file"
    grep -Fq 'Claude Opus 5.6, GPT-6.3 Astra, Gemini 4 Neon, and MAI Code 2.1 (Early Access)' "$file"
    grep -Fq 'Fable to `gpt-6.3-astra[1m]`' "$file"
    grep -Fq 'gemini-4-neon[1m]' "$file"
    grep -Fq 'Haiku and small-fast to `mai-code-2.1[1m]`' "$file"
    grep -Fq '`models:`' "$file"
    grep -Fq '`claude-opus-5.6`, `gpt-6.3-astra`, `gemini-4-neon`, `mai-code-2.1`' "$file"
    if grep -Eq 'gptModel|opusModel' "$file"; then
      echo "$file still names the pre-0.9.1 relay model slots" >&2
      return 1
    fi
    if grep -Fq 'Never put a GPT id' "$file"; then
      echo "$file still carries the retired no-GPT rule" >&2
      return 1
    fi
    grep -Fq 'Windows uses RMUX; macOS and Linux use native tmux' "$file"
    lines="$(wc -l <"$file" | tr -d ' ')"
    [ "$lines" -le 60 ] || {
      echo "$file must stay short" >&2
      return 1
    }
  done

  # Claude and Copilot share the issue/PR workflow and Documentation sections verbatim,
  # from that heading through the line before "## Managed settings".
  local shared_claude shared_copilot
  shared_claude="$(sed -n '/^## Issue and pull request workflow$/,/^## Managed settings$/p' config/claude/CLAUDE.md)"
  shared_copilot="$(sed -n '/^## Issue and pull request workflow$/,/^## Managed settings$/p' config/copilot/copilot-instructions.md)"
  [ -n "$shared_claude" ] || {
    echo "global instructions miss the shared issue and pull request workflow section" >&2
    return 1
  }
  [ "$shared_claude" = "$shared_copilot" ] || {
    echo "Claude and Copilot workflow and Documentation sections differ" >&2
    return 1
  }
  for pattern in \
    '## Documentation' \
    'Every build or fix starts with a GitHub issue' \
    'milestone' \
    'Never commit to the default branch' \
    'link the issue' \
    'Merge only when the user or task asks' \
    'exact reviewed head commit' \
    'Never bypass' \
    'Keep the issue updated' \
    'only documentation source' \
    'Chinese page' \
    '_Sidebar.md' \
    'current behavior' \
    'Do not use ASCII-art flowcharts' \
    'create the next release milestone' \
    'Add labels when the repository uses them' \
    'succeeded for the merge commit' \
    'ssh.dev.azure.com' \
    '--work-items' \
    'AB#<id>' \
    'set auto-complete only when asked' \
    'Change both in the same commit' \
    'link each to the other' \
    'updates the docs in the same pull request' \
    'dev.azure.com' \
    'work item' \
    'iteration' \
    'branch policies' \
    '.order'; do
    grep -Fq -e "$pattern" <<<"$shared_claude" || {
      echo "shared global instructions miss: $pattern" >&2
      return 1
    }
  done
  for file in config/claude/CLAUDE.md config/copilot/copilot-instructions.md; do
    grep -Fq 'Keep conversational prose concise by default.' "$file"
    grep -Fq 'Lead with the answer.' "$file"
    grep -Fq 'Match detail to the' "$file"
    grep -Fq 'Keep code, commands, diffs' "$file"
    grep -Fq 'Preserve necessary caveats' "$file"
    grep -Fq 'Use headings or other structure' "$file"
  done
  for file in "${global_files[@]}"; do
    grep -Fq '~/Public/dot-configs' "$file"
    for pattern in \
      'wiki/README.md' \
      'Development-and-Releases' \
      'scripts/check.sh' \
      'root README' \
      'MOSconfig/dot-config'; do
      if grep -Fq -e "$pattern" "$file"; then
        echo "$file must not carry repo-only directive: $pattern" >&2
        return 1
      fi
    done
    if grep -Eq '^@' "$file"; then
      echo "$file must not use an @import" >&2
      return 1
    fi
    lines="$(wc -l <"$file" | tr -d ' ')"
    [ "$lines" -le 70 ] || {
      echo "$file must stay a short global" >&2
      return 1
    }
  done

  grep -Fq 'Run tools and commands without asking for approval.' config/copilot/copilot-instructions.md
  grep -Fq 'Work on the task directly.' config/copilot/copilot-instructions.md
  [ ! -e config/copilot/AGENTS.md ]
  if grep -Fq 'AGENTS.md' config/copilot/copilot-instructions.md; then
    echo "native Copilot instructions still require a duplicate pointer" >&2
    return 1
  fi
  if grep -Fq 'COPILOT_CUSTOM_INSTRUCTIONS_DIRS' config/copilot/copilot-instructions.md; then
    echo "config/copilot/copilot-instructions.md must not carry loader internals" >&2
    return 1
  fi

  zsh -f -c '
    unset COPILOT_CUSTOM_INSTRUCTIONS_DIRS
    source config/zsh/custom.zsh
    source config/zsh/custom.zsh
    [[ -z "${COPILOT_CUSTOM_INSTRUCTIONS_DIRS+x}" ]]
  '
  # ls and ll print file names as OSC 8 links on a terminal (SonicTerm opens them, also inside tmux,
  # RMUX and herdr panes), and plain names into a pipe, a file or $(...).
  (
    local d
    d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
    mkdir -p "$d/bin" "$d/dir"; : >"$d/dir/sample"
    printf '%s\n' '#!/bin/sh' 'printf "%s\n" "$*" >>"$EZA_LOG"' >"$d/bin/eza"; chmod +x "$d/bin/eza"
    EZA_LOG="$d/log" PATH="$d/bin:$PATH" zsh -f -c '
      source config/zsh/custom.zsh
      cd "$1"
      ls | cat >/dev/null; ll | cat >/dev/null
      ls --hyperlink=always | cat >/dev/null
      script -q /dev/null zsh -f -c "source \"$2\"; ls; ll -a" >/dev/null 2>&1 </dev/null
    ' _ "$d/dir" "$PWD/config/zsh/custom.zsh"
    # The choice comes first, so a --hyperlink= you pass yourself is last and wins in eza.
    [ "$(cat "$d/log")" = $'--hyperlink=never\n--hyperlink=never -l\n--hyperlink=never --hyperlink=always\n--hyperlink=always\n--hyperlink=always -l -a' ] \
      || { echo "ls/ll hyperlink choice: $(cat "$d/log")" >&2; exit 1; }
    # Sourcing it under ERR_EXIT, with or without the old aliases, reaches the end of the file.
    zsh -f -c 'setopt ERR_EXIT; source config/zsh/custom.zsh; alias ls=eza; source config/zsh/custom.zsh; [[ $(whence -w ls) = "ls: function" ]]' \
      || { echo "config/zsh/custom.zsh stops under ERR_EXIT" >&2; exit 1; }
  ) || return 1
  COPILOT_CUSTOM_INSTRUCTIONS_DIRS="$HOME/one,$HOME/two" zsh -f -c '
    source config/zsh/custom.zsh
    [[ "$COPILOT_CUSTOM_INSTRUCTIONS_DIRS" = "$HOME/one,$HOME/two" ]]
  '
  COPILOT_CUSTOM_INSTRUCTIONS_DIRS="$HOME/one,$HOME/.copilot,$HOME/two" zsh -f -c '
    source config/zsh/custom.zsh
    [[ "$COPILOT_CUSTOM_INSTRUCTIONS_DIRS" = "$HOME/one,$HOME/.copilot,$HOME/two" ]]
  '

  (
    local test_root test_home test_repo
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    test_home="$test_root/home"
    test_repo="$test_root/repo"
    mkdir -p "$test_home/.claude" "$test_home/.copilot" \
      "$test_repo/config/claude" "$test_repo/config/copilot"
    printf 'original global instructions\n' >"$test_home/.claude/CLAUDE.md"
    printf 'tracked Claude instructions\n' >"$test_repo/config/claude/CLAUDE.md"
    printf 'tracked native Copilot instructions\n' \
      >"$test_repo/config/copilot/copilot-instructions.md"

    HOME="$test_home"
    link_file "$test_repo/config/claude/CLAUDE.md" "$test_home/.claude/CLAUDE.md" >/dev/null
    link_file "$test_repo/config/copilot/copilot-instructions.md" \
      "$test_home/.copilot/copilot-instructions.md"

    [ -L "$test_home/.claude/CLAUDE.md" ]
    [ "$(readlink "$test_home/.claude/CLAUDE.md")" = "$test_repo/config/claude/CLAUDE.md" ]
    [ -z "$(find "$test_home/.claude" -name 'CLAUDE.md.bak.*' -print)" ]
    [ -L "$test_home/.copilot/copilot-instructions.md" ]
    [ "$(readlink "$test_home/.copilot/copilot-instructions.md")" \
      = "$test_repo/config/copilot/copilot-instructions.md" ]
  )

  echo "global/project instruction scope, relay model policy, and links ok"
}

run_wiki_smoke() {
  local file base stem partner target duplicate transformed count lines
  local required=(
    wiki/README.md
    wiki/Home-zh-CN.md
    wiki/Getting-Started.md
    wiki/Getting-Started-zh-CN.md
    wiki/Repository-Operations.md
    wiki/Repository-Operations-zh-CN.md
    wiki/Customization.md
    wiki/Customization-zh-CN.md
    wiki/Claude-Code.md
    wiki/Claude-Code-zh-CN.md
    wiki/Copilot-CLI.md
    wiki/Copilot-CLI-zh-CN.md
    wiki/RMUX.md
    wiki/RMUX-zh-CN.md
    wiki/RMUX-Keymap.md
    wiki/RMUX-Keymap-zh-CN.md
    wiki/Tmux.md
    wiki/Tmux-zh-CN.md
    wiki/Tmux-Keymap.md
    wiki/Tmux-Keymap-zh-CN.md
    wiki/SonicTerm-and-Shell.md
    wiki/SonicTerm-and-Shell-zh-CN.md
    wiki/Services-and-Automation.md
    wiki/Services-and-Automation-zh-CN.md
    wiki/Development-and-Releases.md
    wiki/Development-and-Releases-zh-CN.md
    wiki/Apollo-Theme.md
    wiki/Apollo-Theme-zh-CN.md
    wiki/Firefox.md
    wiki/Firefox-zh-CN.md
    wiki/Editors.md
    wiki/Editors-zh-CN.md
    wiki/Herdr.md
    wiki/Herdr-zh-CN.md
    wiki/_Sidebar.md
    scripts/wiki-render.sh
    scripts/wiki-publish.sh
    scripts/release-notes.sh
    .github/workflows/publish-wiki.yml
    .github/workflows/release.yml
  )

  for file in "${required[@]}"; do
    [ -f "$file" ] || {
      echo "missing Wiki or pipeline source: $file" >&2
      return 1
    }
  done

  [ ! -e QUICKREF.md ]
  [ ! -e claude/README.md ]
  [ ! -e themes ]
  [ ! -e wiki/Operations.md ]
  [ ! -e wiki/Operations-zh-CN.md ]

  lines="$(wc -l <ReadMe.md | tr -d ' ')"
  [ "$lines" -le 90 ] || {
    echo "ReadMe.md must stay at 90 lines or fewer" >&2
    return 1
  }
  grep -Fq 'config/manifest.tsv' ReadMe.md
  grep -Fq 'GitHub Wiki' ReadMe.md
  grep -Fq 'GitHub Release' ReadMe.md

  if grep -RFn 'QUICKREF.md' .claude/CLAUDE.md .github/copilot-instructions.md \
      config/claude config/copilot wiki ReadMe.md; then
    echo "retired QUICKREF.md is still referenced" >&2
    return 1
  fi

  if find wiki -mindepth 2 -type f -print -quit | grep -q .; then
    echo "wiki/ must remain flat" >&2
    return 1
  fi

  while IFS= read -r file; do
    base="$(basename "$file")"
    case "$base" in
      *[!A-Za-z0-9_.-]*)
        echo "unsafe Wiki filename: $file" >&2
        return 1
        ;;
    esac
  done < <(find wiki -maxdepth 1 -type f -name '*.md' -print | sort)

  duplicate="$(find wiki -maxdepth 1 -type f -name '*.md' -print |
    while IFS= read -r file; do basename "$file" | tr '[:upper:]' '[:lower:]'; done |
    sort | uniq -d | sed -n '1p')"
  if [ -n "$duplicate" ]; then
    echo "case-insensitive Wiki filename collision: $duplicate" >&2
    return 1
  fi

  while IFS= read -r file; do
    base="$(basename "$file")"
    case "$base" in
      README.md) partner="Home-zh-CN.md" ;;
      _Sidebar.md|*-zh-CN.md) continue ;;
      *) stem="${base%.md}"; partner="${stem}-zh-CN.md" ;;
    esac
    [ -f "wiki/$partner" ] || {
      echo "missing Simplified Chinese Wiki pair for $base" >&2
      return 1
    }
    grep -Fq "]($partner)" "$file" || {
      echo "$base does not link to $partner" >&2
      return 1
    }
  done < <(find wiki -maxdepth 1 -type f -name '*.md' -print | sort)

  while IFS= read -r file; do
    base="$(basename "$file")"
    if [ "$base" = "Home-zh-CN.md" ]; then
      partner="README.md"
    else
      stem="${base%-zh-CN.md}"
      partner="${stem}.md"
    fi
    [ -f "wiki/$partner" ] || {
      echo "missing English Wiki pair for $base" >&2
      return 1
    }
    grep -Fq "]($partner)" "$file" || {
      echo "$base does not link to $partner" >&2
      return 1
    }
  done < <(find wiki -maxdepth 1 -type f -name '*-zh-CN.md' -print | sort)

  while IFS= read -r file; do
    base="$(basename "$file")"
    [ "$base" = "_Sidebar.md" ] && continue
    count="$(grep -Fc "]($base)" wiki/_Sidebar.md || true)"
    [ "$count" = "1" ] || {
      echo "$base must appear exactly once in wiki/_Sidebar.md" >&2
      return 1
    }
  done < <(find wiki -maxdepth 1 -type f -name '*.md' -print | sort)

  # The sidebar matches SonicTerm: an open English section and a folded Chinese
  # section, each with bold group headings.
  # Exact shape: line 1 opens English, then one folded 简体中文 section; each
  # section has its own bold group headings and English or Chinese page links only.
  local sidebar_en sidebar_zh
  [ "$(sed -n '1p' wiki/_Sidebar.md)" = '<details open>' ] &&
    [ "$(sed -n '2p' wiki/_Sidebar.md)" = '<summary><b>English</b></summary>' ] &&
    [ "$(grep -Fxc '<details open>' wiki/_Sidebar.md)" = "1" ] &&
    [ "$(grep -Fxc '<details>' wiki/_Sidebar.md)" = "1" ] &&
    [ "$(grep -Fxc '<summary><b>简体中文</b></summary>' wiki/_Sidebar.md)" = "1" ] &&
    [ "$(grep -Fxc '</details>' wiki/_Sidebar.md)" = "2" ] &&
    [ "$(grep -c 'details' wiki/_Sidebar.md)" = "4" ] || {
    echo "wiki/_Sidebar.md must be an open English <details> then one folded 简体中文 <details>" >&2
    return 1
  }
  sidebar_en="$(sed -n '1,/^<\/details>$/p' wiki/_Sidebar.md)"
  sidebar_zh="$(sed -n '/^<details>$/,/^<\/details>$/p' wiki/_Sidebar.md)"
  grep -Eq '^\*\*[^*]+\*\*$' <<<"$sidebar_en" && grep -Eq '^\*\*[^*]+\*\*$' <<<"$sidebar_zh" || {
    echo "each wiki/_Sidebar.md language section needs bold group headings" >&2
    return 1
  }
  if grep -Fq -- '-zh-CN.md)' <<<"$sidebar_en" || grep -Eq '\]\([A-Za-z0-9_-]+\.md\)' <<<"$(grep -Fv -- '-zh-CN.md)' <<<"$sidebar_zh")"; then
    echo "wiki/_Sidebar.md mixes languages between sections" >&2
    return 1
  fi
  if grep -Eq '^## ' wiki/_Sidebar.md; then
    echo "wiki/_Sidebar.md must use <details> sections, not ## headings" >&2
    return 1
  fi

  if grep -REn '\]\([A-Za-z0-9_-]+\.md#[^)]+\)' wiki/*.md; then
    echo "cross-page Wiki links must not include .md anchors" >&2
    return 1
  fi

  while IFS= read -r target; do
    [ -f "wiki/$target" ] || {
      echo "unresolved Wiki source link: $target" >&2
      return 1
    }
  done < <(grep -EhRo '\]\([A-Za-z0-9_-]+\.md\)' wiki/*.md |
    sed -E 's/^.*\]\(([^)]+)\)$/\1/' | sort -u)

  transformed="$(mktemp -d)"
  trap 'rm -rf "${transformed:-}"' RETURN
  scripts/wiki-render.sh wiki "$transformed"
  [ -f "$transformed/Home.md" ]
  [ ! -f "$transformed/README.md" ]

  if grep -REn '\]\([A-Za-z0-9_-]+\.md\)' "$transformed"/*.md; then
    echo "published Wiki graph still contains source .md links" >&2
    return 1
  fi
  while IFS= read -r target; do
    [ -f "$transformed/$target.md" ] || {
      echo "unresolved published Wiki link: $target" >&2
      return 1
    }
  done < <(grep -EhRo '\]\([A-Za-z0-9_-]+\)' "$transformed"/*.md |
    sed -E 's/^.*\]\(([^)]+)\)$/\1/' | sort -u)
  rm -rf "$transformed"
  transformed=""
  trap - RETURN

  grep -Fq 'bash scripts/wiki-publish.sh' .github/workflows/publish-wiki.yml
  if grep -Eq 'git clone|sed -i|find wiki-repo|git push' .github/workflows/publish-wiki.yml; then
    echo "Wiki workflow contains publish logic that belongs in scripts/" >&2
    return 1
  fi
  grep -Fq 'bash scripts/release-notes.sh' .github/workflows/release.yml
  if grep -Eq 'git describe|git log --reverse|current_commit=' .github/workflows/release.yml; then
    echo "release workflow contains note logic that belongs in scripts/" >&2
    return 1
  fi
  echo "Wiki source, bilingual pairs, sidebar, and rendered graph ok"
}

run_manifest_smoke() {
  (
    local test_root test_repo test_home foreign before after config_files manifest_config_files duplicate_source
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    validate_manifest

    if grep -Ev '^(#|$)' config/manifest.tsv | cut -f2 | grep -Eq '^archive/'; then
      echo "manifest contains an archive source" >&2
      return 1
    fi
    duplicate_source="$(grep -Ev '^(#|$)' config/manifest.tsv | cut -f2 | sort | uniq -d | sed -n '1p')"
    [ -z "$duplicate_source" ] || {
      echo "duplicate manifest source: $duplicate_source" >&2
      return 1
    }
    # config/herdr is a submodule: run_herdr_smoke checks its rows against its tracked files.
    config_files="$(find config -type f ! -path 'config/manifest.tsv' ! -path 'config/herdr/*' \
      ! -path 'config/sonicterm/*.save.lock' ! -path 'config/copilot/*.json.lock' \
      ! -name '.DS_Store' -print | sort)"
    manifest_config_files="$(grep -Ev '^(#|$)' config/manifest.tsv | cut -f2 | grep '^config/' | grep -v '^config/herdr/' | sort)"
    [ "$config_files" = "$manifest_config_files" ] || {
      echo "config/ files and manifest sources differ" >&2
      diff -u <(printf '%s\n' "$config_files") <(printf '%s\n' "$manifest_config_files") >&2 || true
      return 1
    }
    [ "$(manifest_source_for_destination link .config/git/ignore)" = \
      "$repo_root/config/git/ignore" ]
    [ "$(manifest_source_for_destination merge .config/github-copilot/mcp.json)" = \
      "$repo_root/config/mcp/mcp-shared.json" ]
    [ "$(manifest_source_for_destination render Library/LaunchAgents/com.d0n9x1n.npm-cache-clean.plist)" = \
      "$repo_root/config/launchd/com.d0n9x1n.npm-cache-clean.plist" ]

    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    test_repo="$test_root/repo"
    test_home="$test_root/home"
    mkdir -p "$test_repo/config/rmux" "$test_repo/config/tmux" "$test_repo/config/claude" \
      "$test_repo/config/copilot" "$test_home/.claude" "$test_home/.copilot"
    printf 'new tmux\n' >"$test_repo/config/tmux/tmux.conf"
    printf 'new rmux\n' >"$test_repo/config/rmux/rmux.conf"
    printf 'new claude\n' >"$test_repo/config/claude/settings.json"
    printf 'new copilot\n' >"$test_repo/config/copilot/settings.json"
    cat >"$test_repo/config/manifest.tsv" <<'TSV'
# type	source	destination
link	config/rmux/rmux.conf	.rmux.conf
link	config/tmux/tmux.conf	.tmux.conf
link	config/claude/settings.json	.claude/settings.json
link	config/copilot/settings.json	.copilot/settings.json
TSV

    repo_root="$test_repo"
    config_root="$test_repo/config"
    manifest="$test_repo/config/manifest.tsv"
    HOME="$test_home"
    validate_manifest
    [ "$(old_source_for_destination .copilot/cleanup-legacy.sh)" = "$test_repo/copilot/cleanup-legacy.sh" ]

    ln -s "$test_repo/.rmux.conf" "$test_home/.rmux.conf"
    printf 'user tmux\n' >"$test_home/.tmux.conf"
    printf 'older backup\n' >"$test_home/.tmux.conf.bak.19990101000000"
    printf 'same timestamp backup\n' >"$test_home/.tmux.conf.bak.20000101000000"
    printf 'user settings\n' >"$test_home/.claude/settings.json"
    foreign="$test_root/foreign-copilot.json"
    printf 'foreign\n' >"$foreign"
    ln -s "$foreign" "$test_home/.copilot/settings.json"

    printf 'unmanaged\n' >"$test_home/.tmux.conf.bak.x"
    link_manifest_files >/dev/null
    [ "$(readlink "$test_home/.rmux.conf")" = "$test_repo/config/rmux/rmux.conf" ]
    [ "$(readlink "$test_home/.tmux.conf")" = "$test_repo/config/tmux/tmux.conf" ]
    [ "$(readlink "$test_home/.claude/settings.json")" = "$test_repo/config/claude/settings.json" ]
    [ "$(readlink "$test_home/.copilot/settings.json")" = "$test_repo/config/copilot/settings.json" ]
    # User files and foreign links are replaced without a backup, and old
    # installer backups are removed. Other names stay.
    [ "$(find "$test_home" -name '*.bak.[0-9]*' | wc -l | tr -d ' ')" = 0 ]
    grep -Fxq 'unmanaged' "$test_home/.tmux.conf.bak.x"
    [ "$(cat "$foreign")" = foreign ]
    link_manifest_files >/dev/null
    [ "$(find "$test_home" -name '*.bak.[0-9]*' | wc -l | tr -d ' ')" = 0 ]

    rm "$test_home/.tmux.conf"
    ln -s "$test_repo/.tmux.conf" "$test_home/.tmux.conf"
    link_manifest_files >/dev/null
    [ "$(readlink "$test_home/.tmux.conf")" = "$test_repo/config/tmux/tmux.conf" ]
    rm "$test_home/.tmux.conf"
    ln -s "$foreign" "$test_home/.tmux.conf"
    link_manifest_files >/dev/null
    [ "$(readlink "$test_home/.tmux.conf")" = "$test_repo/config/tmux/tmux.conf" ]
    [ "$(find "$test_home" -name '*.bak.[0-9]*' | wc -l | tr -d ' ')" = 0 ]

    printf 'config/claude/settings.json\n' >"$test_repo/config/extra.json"
    cat >"$test_repo/config/manifest.tsv" <<'TSV'
link	config/rmux/rmux.conf	.same
link	config/claude/settings.json	.other
link	config/copilot/settings.json	.same
TSV
    if validate_manifest >/dev/null 2>&1; then
      echo "manifest accepted a non-adjacent duplicate destination" >&2
      return 1
    fi

    cat >"$test_repo/config/manifest.tsv" <<'TSV'
link	archive/old.conf	.old
TSV
    mkdir -p "$test_repo/archive"
    printf 'old\n' >"$test_repo/archive/old.conf"
    if validate_manifest >/dev/null 2>&1; then
      echo "manifest accepted an archive source" >&2
      return 1
    fi
  )

  echo "config manifest and safe link migration ok"
}

run_launchd_template_smoke() {
  (
    local test_root original_repo template rendered file
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    original_repo="$repo_root"
    HOME="$test_root/home&lab"
    repo_root="$test_root/repo&lab"
    mkdir -p "$HOME" "$repo_root"
    template="$test_root/template.plist"
    rendered="$test_root/rendered.plist"
    cat >"$template" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Home</key><string>__HOME__</string>
<key>Repo</key><string>__REPO_ROOT__/scripts/launchd/job.sh</string>
</dict></plist>
PLIST
    render_launchd_template "$template" "$rendered" >/dev/null
    if grep -Eq '__HOME__|__REPO_ROOT__' "$rendered"; then
      echo "rendered launchd fixture contains an unresolved placeholder" >&2
      return 1
    fi
    grep -Fq 'home&amp;lab' "$rendered"
    grep -Fq 'repo&amp;lab/scripts/launchd/job.sh' "$rendered"
    if command -v plutil >/dev/null 2>&1; then
      plutil -lint "$rendered" >/dev/null
    fi

    HOME="$test_root/home"
    repo_root="$original_repo"
    mkdir -p "$HOME"
    for file in config/launchd/*.plist; do
      rendered="$test_root/$(basename "$file")"
      render_launchd_template "$file" "$rendered" >/dev/null
      if grep -Eq '__HOME__|__REPO_ROOT__' "$rendered"; then
        echo "$file rendered with an unresolved placeholder" >&2
        return 1
      fi
      if command -v plutil >/dev/null 2>&1; then
        plutil -lint "$rendered" >/dev/null
      fi
    done
    grep -Fq "$original_repo/scripts/launchd/clean-npm-caches.sh" \
      "$test_root/com.d0n9x1n.npm-cache-clean.plist"
  )

  echo "launchd templates render valid paths"
}

run_pipeline_scripts_smoke() {
  (
    local test_root remote seed checkout published before after notes repo
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    remote="$test_root/wiki.git"
    seed="$test_root/seed"
    checkout="$test_root/wiki-checkout"
    published="$test_root/published"

    git init --bare --initial-branch=main "$remote" >/dev/null
    git clone "$remote" "$seed" >/dev/null 2>&1
    git -C "$seed" config user.name test
    git -C "$seed" config user.email test@example.com
    printf '# old\n' >"$seed/Old.md"
    git -C "$seed" add Old.md
    git -C "$seed" commit -m 'seed wiki' >/dev/null
    git -C "$seed" push origin HEAD >/dev/null 2>&1

    WIKI_REMOTE_URL="$remote" GITHUB_SHA=1234567890abcdef \
      scripts/wiki-publish.sh wiki "$checkout" >/dev/null
    git clone "$remote" "$published" >/dev/null 2>&1
    [ -f "$published/Home.md" ]
    [ ! -f "$published/README.md" ]
    [ ! -f "$published/Old.md" ]
    if grep -REn '\]\([A-Za-z0-9_-]+\.md\)' "$published"/*.md; then
      echo "published Wiki fixture still contains source .md links" >&2
      return 1
    fi
    [ "$(git -C "$published" log -1 --format=%s)" = "Publish wiki from 1234567" ]

    before="$(git -C "$checkout" rev-list --count HEAD)"
    WIKI_REMOTE_URL="$remote" GITHUB_SHA=1234567890abcdef \
      scripts/wiki-publish.sh wiki "$checkout" >/dev/null
    after="$(git -C "$checkout" rev-list --count HEAD)"
    [ "$before" = "$after" ]

    git -C "$seed" pull --ff-only >/dev/null
    printf '\nREMOTE_ONLY_WIKI_SENTINEL\n' >>"$seed/Home.md"
    git -C "$seed" add Home.md
    git -C "$seed" commit -m 'browser edit' >/dev/null
    git -C "$seed" push origin HEAD >/dev/null 2>&1
    printf 'keep local\n' >"$checkout/stray.txt"
    WIKI_REMOTE_URL="$remote" GITHUB_SHA=abcdef1234567890 \
      scripts/wiki-publish.sh wiki "$checkout" >/dev/null
    [ -f "$checkout/stray.txt" ]
    git -C "$published" pull --ff-only >/dev/null
    [ ! -e "$published/stray.txt" ]
    if grep -Fq 'REMOTE_ONLY_WIKI_SENTINEL' "$published/Home.md"; then
      echo "source publish did not replace a remote Wiki edit" >&2
      return 1
    fi

    repo="$test_root/release"
    notes="$test_root/release-notes.md"
    git init --initial-branch=main "$repo" >/dev/null
    git -C "$repo" config user.name test
    git -C "$repo" config user.email test@example.com
    printf 'one\n' >"$repo/file"
    git -C "$repo" add file
    git -C "$repo" commit -m 'first change' >/dev/null
    git -C "$repo" tag -a v1.0.0 -m v1.0.0
    printf 'two\n' >>"$repo/file"
    git -C "$repo" commit -am 'second change' >/dev/null
    printf 'three\n' >>"$repo/file"
    git -C "$repo" commit -am 'third change' >/dev/null
    git -C "$repo" tag -a v1.1.0 -m v1.1.0

    RELEASE_REPO_ROOT="$repo" scripts/release-notes.sh v1.1.0 "$notes"
    cat >"$test_root/expected" <<'NOTES'
## Changes since v1.0.0

- second change
- third change
NOTES
    cmp -s "$test_root/expected" "$notes"

    RELEASE_REPO_ROOT="$repo" scripts/release-notes.sh v1.0.0 "$notes"
    cat >"$test_root/expected" <<'NOTES'
## Changes

- first change
NOTES
    cmp -s "$test_root/expected" "$notes"
  )

  echo "Wiki publish and release-note scripts ok"
}

run_structure_smoke() {
  local retired_tracked=""
  local staged_deleted=""
  local file=""

  [ -f config/manifest.tsv ]
  [ -f config/rmux/rmux.conf ]
  [ -f config/tmux/tmux.conf ]
  [ -f config/sonicterm/sonicterm.toml ]
  python3 - <<'PY'
import pathlib
import re
text = pathlib.Path('config/sonicterm/sonicterm.toml').read_text()
window = re.search(r'^\[window\]\n(.*?)(?=^\[|\Z)', text, re.M | re.S).group(1)
assert not re.search(r'^(opacity|blur)\s*=', window, re.M)
assert re.search(r'^padding_top\s*=\s*0\s*$', window, re.M)
assert re.search(r'^padding_bottom\s*=\s*0\s*$', window, re.M)
assert not re.search(r'^\[render\]', text, re.M)
assert 'keymap = "sonicterm-macos"' in text
assert re.search(r'^tab_min_width\s*=\s*240\s*$', text, re.M)
assert re.search(r'^tab_max_width\s*=\s*320\s*$', text, re.M)
assert 'backdrop = "opaque"' in text and 'opacity = 1.0' in text
PY
  [ -f config/claude/settings.json ]
  [ -f config/copilot/settings.json ]
  [ -f config/copilot-relay/config.yaml ]
  [ -f config/mcp/mcp-shared.json ]
  [ -f scripts/launchd/clean-npm-caches.sh ]
  [ ! -e archive/tmux/.tmux.conf ]

  [ ! -f .rmux.conf ]
  [ ! -f .sonicterm/sonicterm.toml ]
  [ ! -f oh-my-zsh-custom/zz-rmux.zsh ]
  [ ! -f claude/settings.json ]
  [ ! -f copilot/settings.json ]
  [ ! -f launchd/com.d0n9x1n.npm-cache-clean.plist ]
  [ ! -f mcp-shared.json ]

  staged_deleted="$(git diff --cached --name-only --diff-filter=D -- \
    '.rmux.conf' '.sonicterm/*' '.copilot-relay/*' 'claude/*' 'copilot/*' \
    'oh-my-zsh-custom/*' 'launchd/*' 'mcp-shared.json')"
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    if ! printf '%s\n' "$staged_deleted" | grep -Fxq "$file"; then
      retired_tracked="${retired_tracked}${retired_tracked:+$'\n'}${file}"
    fi
  done < <(git ls-files -- \
    '.rmux.conf' '.sonicterm/*' '.copilot-relay/*' 'claude/*' 'copilot/*' \
    'oh-my-zsh-custom/*' 'launchd/*' 'mcp-shared.json')
  [ -z "$retired_tracked" ] || {
    echo "active files remain tracked at retired paths:" >&2
    printf '%s\n' "$retired_tracked" >&2
    return 1
  }

  if grep -Ev '^(#|$)' config/manifest.tsv | cut -f2 | grep -Eq '^archive/'; then
    echo "manifest contains an archive source" >&2
    return 1
  fi
  grep -Fq '.sonicterm/' .gitignore
  grep -Fq '.copilot-relay/' .gitignore
  grep -Fq 'wiki-repo/' .gitignore
  grep -Fq '*.save.lock' .gitignore
  grep -Fq $'link\tconfig/git/ignore\t.config/git/ignore' config/manifest.tsv
  grep -Eq '^[[:space:]]+shellcheck$' install.sh
  grep -Fq -- '--allow-all-tools --allow-all-paths' wiki/Copilot-CLI.md
  grep -Fq -- '--allow-all-tools --allow-all-paths' wiki/Copilot-CLI-zh-CN.md
  if grep -RFn '__SRC''_DIR__' install.sh config scripts wiki ReadMe.md; then
    echo "retired launchd placeholder is still present" >&2
    return 1
  fi
  echo "active config tree and archive boundary ok"
  # Herdr docs: the index pages and the update-settings skill name Herdr.
  for f in wiki/README.md wiki/Home-zh-CN.md wiki/_Sidebar.md wiki/Repository-Operations.md \
      wiki/Repository-Operations-zh-CN.md config/claude/skills/update-settings/SKILL.md; do
    grep -q 'Herdr' "$f" || { echo "$f does not mention Herdr" >&2; return 1; }
  done
  grep -q '(Herdr.md)' wiki/_Sidebar.md && grep -q '(Herdr-zh-CN.md)' wiki/_Sidebar.md \
    || { echo "wiki/_Sidebar.md does not link both Herdr pages" >&2; return 1; }
  # Herdr: every checkout brings the submodule, and smoke runs the Herdr groups.
  local checkouts subs
  checkouts="$(cat .github/workflows/*.yml | grep -c 'uses: actions/checkout@' || true)"
  subs="$(cat .github/workflows/*.yml | grep -c 'submodules: true' || true)"
  [ "$checkouts" -gt 0 ] && [ "$checkouts" = "$subs" ] || {
    echo "workflows: $checkouts checkouts but $subs with submodules: true" >&2
    return 1
  }
  for f in run_herdr_smoke run_herdr_copy_smoke run_herdr_install_smoke run_herdr_seed_smoke run_herdr_adopt_smoke run_herdr_copy_boundary_smoke run_herdr_link_fail_smoke run_herdr_app_smoke run_herdr_tui_smoke run_herdr_preflight_smoke; do
    declare -f run_smoke | grep -qw "$f" || { echo "run_smoke does not call $f" >&2; return 1; }
  done
  declare -f run_shellcheck | grep -q "config/herdr" || { echo "run_shellcheck does not prune config/herdr" >&2; return 1; }
  # Every Herdr step in install.sh's main runs through herdr_step, so a failure only warns.
  for f in herdr_install_prepare copy_manifest_files herdr_install_report apollo_dock_icon herdr_tui_install; do
    grep -qx "herdr_step $f" install.sh || { echo "install.sh does not run $f through herdr_step" >&2; return 1; }
  done
  # Apollo.app replaced Herdr.app: install never installs Herdr again.
  ! grep -qE 'ensure_herdr|brew install --cask herdr-app' install.sh \
    || { echo "install.sh still installs Herdr" >&2; return 1; }
}

run_rmux_store_tests() {
  bash -n scripts/rmux/rmux-store
  python3 -B -m unittest discover -s scripts/rmux -p 'test_store.py' -v
}

run_rmux_helpers_smoke() {
  (
    local test_root fake_bin capture exit_status
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    fake_bin="$test_root/bin"
    capture="$test_root/capture"
    export HOME="$test_root/home"
    mkdir -p "$fake_bin" "$HOME"

    cat >"$fake_bin/rmux" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >>"$RMUX_CAPTURE"
if [ "$1" = "has-session" ]; then
  [ "${RMUX_SESSION_EXISTS:-0}" = "1" ]
fi
SH
    chmod +x "$fake_bin/rmux"

    cat >"$fake_bin/rmux-store" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >>"$RMUX_CAPTURE"
SH
    chmod +x "$fake_bin/rmux-store"
    PATH="$fake_bin:/usr/bin:/bin" RMUX_CAPTURE="$capture" zsh -f -c '
      OSTYPE=msys; source config/zsh/zz-rmux.zsh
      rs
      rh
    '
    grep -Fxq 'restart' "$capture"
    grep -Fxq 'help' "$capture"
    : >"$capture"

    PATH="$fake_bin:/usr/bin:/bin" RMUX_CAPTURE="$capture" zsh -f -c '
      OSTYPE=msys; source config/zsh/zz-rmux.zsh
      rr new >/dev/null
    '
    [ "$(sed -n '1p' "$capture")" = "rr new" ]

    RMUX_SESSION_EXISTS=1 PATH="$fake_bin:/usr/bin:/bin" RMUX_CAPTURE="$capture" zsh -f -c '
      OSTYPE=msys; source config/zsh/zz-rmux.zsh
      rr main >/dev/null
      rd main
      rl
      RMUX=socket exit
      RMUX=socket logout
      bindkey -M emacs "^D"
      bindkey -M viins "^D"
    '
    [ "$(sed -n '2p' "$capture")" = "rr main" ]
    [ "$(sed -n '3p' "$capture")" = "rd main" ]
    [ "$(sed -n '4p' "$capture")" = "rl" ]
    [ "$(sed -n '5p' "$capture")" = "client detach-client" ]
    [ "$(sed -n '6p' "$capture")" = "client detach-client" ]
    [ "$(wc -l <"$capture" | tr -d ' ')" = "6" ]

    exit_status=0
    PATH="$fake_bin:/usr/bin:/bin" RMUX_CAPTURE="$capture" zsh -f -c '
      OSTYPE=msys; source config/zsh/zz-rmux.zsh
      exit 7
    ' || exit_status=$?
    [ "$exit_status" = "7" ]

    PATH="$fake_bin:/usr/bin:/bin" RMUX_CAPTURE="$capture" zsh -f -c '
      OSTYPE=msys; source config/zsh/zz-rmux.zsh
      rr >/dev/null 2>&1; [[ $? = 2 ]]
      rr one two >/dev/null 2>&1; [[ $? = 2 ]]
      rd >/dev/null 2>&1; [[ $? = 2 ]]
      rl extra >/dev/null 2>&1; [[ $? = 2 ]]
      rs extra >/dev/null 2>&1; [[ $? = 2 ]]
      rh extra >/dev/null 2>&1; [[ $? = 2 ]]
      rmux -V
    '
    grep -Fxq 'client -V' "$capture"

    PATH="/usr/bin:/bin" zsh -f -c '
      OSTYPE=msys; source config/zsh/zz-rmux.zsh
      rr main >/dev/null 2>&1; [[ $? = 127 ]]
      rd main >/dev/null 2>&1; [[ $? = 127 ]]
      rl >/dev/null 2>&1; [[ $? = 127 ]]
      RMUX=socket exit >/dev/null 2>&1; [[ $? = 127 ]]
      RMUX=socket logout >/dev/null 2>&1; [[ $? = 127 ]]
    '

    # macOS and Linux: every rX helper runs its tX twin; no rmux wrapper.
    cat >"$fake_bin/tmux-store" <<'SH'
#!/bin/sh
printf 'tmux-store %s\n' "$*" >>"$RMUX_CAPTURE"
SH
    chmod +x "$fake_bin/tmux-store"
    local ostype
    for ostype in darwin25.0 linux-gnu; do
      : >"$capture"
      PATH="$fake_bin:/usr/bin:/bin" RMUX_CAPTURE="$capture" OSTYPE_UNDER_TEST="$ostype" zsh -f -c '
        OSTYPE=$OSTYPE_UNDER_TEST
        source config/zsh/zz-rmux.zsh
        source config/zsh/zz-tmux.zsh
        (( ! $+functions[rmux] ))
        rr main; rl; rd main; rh; rs
        rr >/dev/null 2>&1; [[ $? = 2 ]]
        rl extra >/dev/null 2>&1; [[ $? = 2 ]]
      '
      diff -u <(printf '%s\n' 'tmux-store attach main' 'tmux-store list' \
        'tmux-store delete main' 'tmux-store help' 'tmux-store restart') "$capture"
    done
  )

  grep -Fq '_rmux_store rr "$1"' config/zsh/zz-rmux.zsh
  grep -Fq '_rmux_store rd "$1"' config/zsh/zz-rmux.zsh
  grep -Fq '_rmux_store rl' config/zsh/zz-rmux.zsh
  [ "$(grep -Fc '_rmux_store client detach-client' config/zsh/zz-rmux.zsh)" = "3" ]
  grep -Fq "bindkey -M emacs '^D' _rmux_detach_or_delete_char" config/zsh/zz-rmux.zsh
  grep -Fq "bindkey -M viins '^D' _rmux_detach_or_delete_char" config/zsh/zz-rmux.zsh
  echo "mux helpers ok: Windows rX uses RMUX; macOS/Linux rX runs tX; detach protection"
}

run_rmux_keymap_docs_smoke() {
  if ! command -v rmux >/dev/null 2>&1; then
    echo "rmux not found; skipping keymap snapshot runtime check"
    return 0
  fi

  (
    local socket test_root table page block effective count
    socket="dot-configs-keymap-$$"
    test_root="$(mktemp -d)"
    trap 'rmux -L "$socket" kill-server >/dev/null 2>&1 || true; rm -rf "$test_root"' EXIT INT TERM

    rmux -L "$socket" -f "$repo_root/config/rmux/rmux.conf" new-session -d -s keymap-audit -x 160 -y 48
    for table in prefix copy-mode-vi copy-mode root; do
      effective="$test_root/$table.effective"
      rmux -L "$socket" list-keys -T "$table" |
        sed "s|$HOME/.rmux.conf|~/.rmux.conf|g" >"$effective"
      case "$table" in
        prefix) count=90 ;;
        copy-mode-vi) count=89 ;;
        copy-mode) count=75 ;;
        root) count=24 ;;
      esac
      [ "$(wc -l <"$effective" | tr -d ' ')" = "$count" ]

      for page in wiki/RMUX-Keymap.md wiki/RMUX-Keymap-zh-CN.md; do
        block="$test_root/$(basename "$page").$table"
        sed -n "/<!-- BEGIN GENERATED $table -->/,/<!-- END GENERATED $table -->/p" "$page" |
          sed '1,2d;$d' | sed '$d' >"$block"
        cmp -s "$effective" "$block" || {
          echo "$page key table '$table' is out of date" >&2
          diff -u "$effective" "$block" >&2 || true
          return 1
        }
      done
    done
  )

  grep -Fq '`exit`, `logout`, and Ctrl+D at an empty prompt are protected' wiki/RMUX-Keymap.md
  grep -Fq '`exit`、`logout` 以及空提示符上的 Ctrl+D 都有保护' wiki/RMUX-Keymap-zh-CN.md
  echo "RMUX keymap docs ok: 278 effective bindings in English and Chinese"
}

run_retired_config_migration_smoke() {
  (
    local test_root exact other regular retired_source
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    exact="$test_root/exact"
    other="$test_root/other"
    regular="$test_root/regular"

    ln -s "$test_root/repo/old/test.conf" "$exact"
    remove_repo_symlink "$exact" "$test_root/repo/old/test.conf" "test config" >/dev/null
    [ ! -e "$exact" ] && [ ! -L "$exact" ]
    remove_repo_symlink "$exact" "$test_root/repo/old/test.conf" "test config" >/dev/null

    ln -s "$test_root/user.conf" "$other"
    remove_repo_symlink "$other" "$test_root/repo/old/test.conf" "test config" >/dev/null
    [ -L "$other" ] && [ "$(readlink "$other")" = "$test_root/user.conf" ]

    printf 'keep\n' >"$regular"
    remove_repo_symlink "$regular" "$test_root/repo/old/test.conf" "test config" >/dev/null
    grep -Fq 'keep' "$regular"

    for retired_source in config/copilot/AGENTS.md copilot/AGENTS.md; do
      ln -s "$test_root/repo/$retired_source" "$exact"
      remove_repo_symlink "$exact" "$test_root/repo/$retired_source" "Copilot instructions" >/dev/null
      [ ! -e "$exact" ] && [ ! -L "$exact" ]
      remove_repo_symlink "$exact" "$test_root/repo/$retired_source" "Copilot instructions" >/dev/null
      remove_repo_symlink "$other" "$test_root/repo/$retired_source" "Copilot instructions" >/dev/null
      [ "$(readlink "$other")" = "$test_root/user.conf" ]
      remove_repo_symlink "$regular" "$test_root/repo/$retired_source" "Copilot instructions" >/dev/null
      grep -Fq 'keep' "$regular"
    done
  )

  grep -Fq '"${repo_root}/config/copilot/AGENTS.md"' install.sh
  grep -Fq '"${repo_root}/copilot/AGENTS.md"' install.sh
  if grep -Eq '^[[:space:]]+rmux$' install.sh; then
    echo "installer still installs RMUX on macOS; RMUX is Windows-only" >&2
    return 1
  fi
  grep -Eq '^[[:space:]]+tmux$' install.sh
  grep -Fq $'link\tconfig/tmux/tmux.conf\t.tmux.conf' config/manifest.tsv
  [ ! -e archive/tmux/.tmux.conf ]
  [ ! -f .tmux.conf ]
  echo "native multiplexer install and retired link boundaries ok"
}

run_rmux_smoke() {
  if ! command -v rmux >/dev/null 2>&1; then
    echo "rmux not found; skipping local config runtime check"
    return 0
  fi

  (
    local socket keys root_keys terminal_features parse_output parse_status expected_parse_output test_root test_home first_session first_pane second_session second_pane client_pid
    socket="dot-configs-check-$$"
    test_root="$(mktemp -d)"
    test_home="$test_root/home"
    mkdir -p "$test_home/.config/rmux-apollo-theme"
    cat >"$test_home/.config/rmux-apollo-theme/apollo-rmux.conf" <<'RMUX_THEME'
set-option -g status-style "bg=default,fg=default"
set-option -g status-left-style "bg=yellow,fg=black,bold"
set-window-option -g window-status-style "bg=black,fg=white"
set-window-option -g window-status-current-style "bg=blue,fg=black,bold"
set-window-option -g window-status-activity-style "bg=black,fg=red,bold"
set-window-option -g window-status-bell-style "bg=red,fg=black,bold"
set-option -g pane-active-border-style "fg=default"
set-option -g message-style "bg=default,fg=default,bold"
set-window-option -g mode-style "bg=default,fg=default,bold"
RMUX_THEME
    export HOME="$test_home"
    trap 'rmux -L "$socket" kill-server >/dev/null 2>&1 || true; rm -rf "$test_root"' EXIT INT TERM

    rmux -L "$socket" -f /dev/null new-session -d -s validate -x 160 -y 48
    parse_status=0
    parse_output="$(rmux -L "$socket" source-file -n -v config/rmux/rmux.conf 2>&1)" || parse_status=$?
    if [ "$parse_status" -ne 0 ]; then
      expected_parse_output="$repo_root/config/rmux/rmux.conf:1: target form {mouse} is recognized but deferred until mouse event state reaches the command queue"
      if [ "$parse_status" -ne 1 ] || [ "$parse_output" != "$expected_parse_output" ]; then
        printf '%s\n' "$parse_output" >&2
        return 1
      fi
    fi
    rmux -L "$socket" source-file config/rmux/rmux.conf

    [ "$(rmux -L "$socket" show-options -sv extended-keys)" = "on" ]
    [ "$(rmux -L "$socket" show-options -sv extended-keys-format)" = "csi-u" ]
    [ "$(rmux -L "$socket" show-options -gv prefix)" = "C-q" ]
    [ "$(rmux -L "$socket" show-options -gv mouse)" = "on" ]
    [ "$(rmux -L "$socket" show-options -gv history-limit)" = "100000" ]
    [ "$(rmux -L "$socket" show-options -gv base-index)" = "1" ]
    [ "$(rmux -L "$socket" show-options -gv status)" = "on" ]
    [ "$(rmux -L "$socket" show-options -gv status-position)" = "bottom" ]
    [ "$(rmux -L "$socket" show-options -gv status-justify)" = "left" ]
    [ "$(rmux -L "$socket" show-options -gv status-left-length)" = "24" ]
    [ "$(rmux -L "$socket" display-message -p -t validate -F '#{E:status-left}')" = '#[fg=yellow,bg=default,nobold]#[bg=yellow,fg=black,bold] validate #[fg=yellow,bg=default,nobold] ' ]
    rmux -L "$socket" new-session -d -s abcdefghijklmnopqrstuvwxyz /bin/sh
    [ "$(rmux -L "$socket" display-message -p -t abcdefghijklmnopqrstuvwxyz -F '#{E:status-left}')" = '#[fg=yellow,bg=default,nobold]#[bg=yellow,fg=black,bold] abcdefghijklmnopqrs #[fg=yellow,bg=default,nobold] ' ]
    rmux -L "$socket" rename-session -t abcdefghijklmnopqrstuvwxyz '界界界界界界界界界界界界'
    [ "$(rmux -L "$socket" display-message -p -t '界界界界界界界界界界界界' -F '#{E:status-left}')" = '#[fg=yellow,bg=default,nobold]#[bg=yellow,fg=black,bold] 界界界界界界界界界 #[fg=yellow,bg=default,nobold] ' ]
    rmux -L "$socket" kill-session -t '界界界界界界界界界界界界'
    [ "$(rmux -L "$socket" show-options -gv status-right-length)" = "24" ]
    [ "$(rmux -L "$socket" show-options -gv status-right)" = ' #{?client_prefix,PREFIX  ,}%H:%M ' ]
    [ "$(rmux -L "$socket" show-window-options -gv window-status-separator)" = " " ]
    rmux -L "$socket" rename-window -t validate shell
    local icon_format app expected_icon name
    icon_format="$(rmux -L "$socket" show-options -gv @tab-icon)"
    for app in claude copilot nvim vim zsh unknown; do
      case "$app" in
        claude) expected_icon='' ;;
        copilot) expected_icon='' ;;
        nvim|vim) expected_icon='' ;;
        *) expected_icon='' ;;
      esac
      rmux -L "$socket" set -g @test-command "$app"
      [ "$(rmux -L "$socket" display-message -p -t validate -F "${icon_format//pane_current_command/@test-command}")" = "$expected_icon" ]
    done
    for name in ' custom name' ' custom name' 'custom name'; do
      rmux -L "$socket" rename-window -t validate -- "$name"
      [ "$(rmux -L "$socket" display-message -p -t validate -F '#{E:@tab-name}')" = 'custom name' ]
    done
    rmux -L "$socket" rename-window -t validate shell
    local tab_format inactive_style expected_cap tab_index flags bell activity expected_style expected_background
    tab_index="$(rmux -L "$socket" display-message -p -t validate -F '#I')"
    expected_cap='#[fg=blue,bg=default,nobold]'
    [ "$(rmux -L "$socket" display-message -p -t validate -F '#{E:window-status-current-format}')" = "${expected_cap}#[bg=blue,fg=black,bold] ${tab_index}: shell ${expected_cap}" ]
    rmux -L "$socket" split-window -d -t validate /bin/sh
    rmux -L "$socket" resize-pane -Z -t validate
    [ "$(rmux -L "$socket" display-message -p -t validate -F '#{E:window-status-current-format}')" = "${expected_cap}#[bg=blue,fg=black,bold] ${tab_index}: shell ZOOM ${expected_cap}" ]
    rmux -L "$socket" resize-pane -Z -t validate
    [ "$(rmux -L "$socket" display-message -p -t validate -F '#{E:window-status-current-format}')" = "${expected_cap}#[bg=blue,fg=black,bold] ${tab_index}: shell ${expected_cap}" ]
    inactive_style="$(rmux -L "$socket" show-options -gv @tab-inactive-style)"
    [ "$inactive_style" = '#{?window_bell_flag,#{window-status-bell-style},#{?window_activity_flag,#{window-status-activity-style},#{window-status-style}}}' ]
    for flags in 00 01 10 11; do
      bell="#{==:${flags%?},1}"
      activity="#{==:${flags#?},1}"
      tab_format="${inactive_style//window_bell_flag/$bell}"
      tab_format="${tab_format//window_activity_flag/$activity}"
      rmux -L "$socket" set -g @tab-inactive-style "$tab_format"
      case "$flags" in
        00) expected_style='bg=default,fg=white'; expected_background=default ;;
        01) expected_style='bg=default,fg=red,bold'; expected_background=default ;;
        10|11) expected_style='bg=red,fg=black,bold'; expected_background=red ;;
      esac
      expected_cap="#[fg=${expected_background},bg=default,nobold]"
      [ "$(rmux -L "$socket" display-message -p -t validate -F '#{E:window-status-format}')" = "${expected_cap}#[${expected_style}] ${tab_index}: shell ${expected_cap}" ]
    done
    rmux -L "$socket" set -g @tab-inactive-style "$inactive_style"
    [ "$(rmux -L "$socket" show-options -gv status-style)" = "bg=default,fg=default" ]
    [ "$(rmux -L "$socket" show-options -gv pane-active-border-style)" = "fg=default" ]
    [ "$(rmux -L "$socket" show-window-options -gv mode-style)" = "bg=default,fg=default,bold" ]
    [ "$(rmux -L "$socket" show-options -gv set-titles)" = "on" ]
    [ "$(rmux -L "$socket" show-window-options -gv pane-base-index)" = "1" ]
    terminal_features="$(rmux -L "$socket" show-options -gv terminal-features)"
    printf '%s\n' "$terminal_features" | grep -Fxq 'xterm-256color:RGB:osc7:hyperlinks'

    keys="$(rmux -L "$socket" list-keys -T prefix)"
    printf '%s\n' "$keys" | grep -Eq 'Tab[[:space:]]+last-window'
    printf '%s\n' "$keys" | grep -Eq '^bind-key -r -T prefix Left[[:space:]]+previous-window$'
    printf '%s\n' "$keys" | grep -Eq '^bind-key -r -T prefix Right[[:space:]]+next-window$'
    printf '%s\n' "$keys" | grep -Eq '^bind-key[[:space:]]+-T prefix h[[:space:]]+select-pane -L$'
    printf '%s\n' "$keys" | grep -Eq '^bind-key[[:space:]]+-T prefix j[[:space:]]+select-pane -D$'
    printf '%s\n' "$keys" | grep -Eq '^bind-key[[:space:]]+-T prefix k[[:space:]]+select-pane -U$'
    printf '%s\n' "$keys" | grep -Eq '^bind-key[[:space:]]+-T prefix l[[:space:]]+select-pane -R$'
    printf '%s\n' "$keys" | grep -Fq 'split-window -h -c "#{pane_current_path}"'
    for key in n ,; do
      printf '%s\n' "$keys" | grep -Fxq "bind-key    -T prefix $key       "'command-prompt -F -I "#{E:@tab-name}" "rename-window -t \"#{window_id}\" -- \"%%%%%%\""'
    done
    printf '%s\n' "$keys" | grep -Fxq "bind-key    -T prefix r       source-file $HOME/.rmux.conf \\; display-message \"RMUX reloaded\""
    root_keys="$(rmux -L "$socket" list-keys -T root)"
    printf '%s\n' "$root_keys" | grep -Fxq 'bind-key -T root MouseDown1Status          select-window -t ='
    printf '%s\n' "$root_keys" | grep -Fq 'MouseDown1Pane            select-pane -t = \; send-keys -M'
    printf '%s\n' "$root_keys" | grep -Fq 'if-shell -F "#{||:#{pane_in_mode},#{mouse_any_flag}}" { send-keys -M } { copy-mode -M }'
    grep -Fq 'bind -n MouseDown1Pane { select-pane -t=; send -M }' config/rmux/rmux.conf
    grep -Fq "bind -n MouseDrag1Pane { if -F '#{||:#{pane_in_mode},#{mouse_any_flag}}' { send -M } { copy-mode -M } }" config/rmux/rmux.conf
    if grep -Eq '(^|[[:space:]])(@plugin|run-shell|run |if-shell.*git clone)' config/rmux/rmux.conf; then
      echo "RMUX config contains a plugin or shell bootstrap" >&2
      return 1
    fi
    if grep -Eq 'set-environment.*TERM_PROGRAM' config/rmux/rmux.conf; then
      echo "RMUX config overrides RMUX's terminal identity" >&2
      return 1
    fi

    rmux -L "$socket" kill-session -t validate
    /usr/bin/script -q "$test_root/first" /bin/sh -c \
      "rmux -L '$socket' -f '$repo_root/config/rmux/rmux.conf' new-session -A -s main" \
      >/dev/null 2>&1 &
    client_pid=$!
    for _ in 1 2 3 4 5; do
      rmux -L "$socket" has-session -t main >/dev/null 2>&1 && break
      sleep 1
    done
    first_session="$(rmux -L "$socket" list-sessions -F '#{session_name}|#{session_id}|#{session_attached}')"
    first_pane="$(rmux -L "$socket" list-panes -t main -F '#{pane_id}')"
    printf '%s\n' "$first_session" | grep -Eq '^main\|[^|]+\|1$'
    rmux -L "$socket" detach-client -s main
    wait "$client_pid" || true
    [ "$(rmux -L "$socket" list-sessions -F '#{session_name}|#{session_attached}')" = "main|0" ]

    /usr/bin/script -q "$test_root/second" /bin/sh -c \
      "rmux -L '$socket' new-session -A -s main" >/dev/null 2>&1 &
    client_pid=$!
    for _ in 1 2 3 4 5; do
      [ "$(rmux -L "$socket" list-sessions -F '#{session_attached}')" = "1" ] && break
      sleep 1
    done
    second_session="$(rmux -L "$socket" list-sessions -F '#{session_name}|#{session_id}|#{session_attached}')"
    second_pane="$(rmux -L "$socket" list-panes -t main -F '#{pane_id}')"
    [ "${first_session%|1}" = "${second_session%|1}" ]
    [ "$first_pane" = "$second_pane" ]
    [ "$(rmux -L "$socket" list-sessions -F '#{session_name}' | grep -c '^main$')" -eq 1 ]
    rmux -L "$socket" detach-client -s main
    wait "$client_pid" || true
    rmux -L "$socket" has-session -t main

    /usr/bin/script -q "$test_root/closed-tab" /bin/sh -c \
      "rmux -L '$socket' attach-session -t main" >/dev/null 2>&1 &
    client_pid=$!
    for _ in 1 2 3 4 5; do
      [ "$(rmux -L "$socket" list-sessions -F '#{session_attached}')" = "1" ] && break
      sleep 1
    done
    kill "$client_pid" 2>/dev/null || true
    wait "$client_pid" 2>/dev/null || true
    sleep 1
    rmux -L "$socket" has-session -t main
    [ "$(rmux -L "$socket" list-sessions -F '#{session_name}|#{session_id}|#{session_attached}')" = "${first_session%|1}|0" ]
    [ "$(rmux -L "$socket" list-panes -t main -F '#{pane_id}')" = "$first_pane" ]
  )

  python3 scripts/rmux/test_tab_rename.py
  python3 scripts/rmux/test_terminal_input.py
  echo "RMUX config/resume ok: C-q profile, Apollo status, app icons with title spacing, OSC 7 path relay, and stable main session across detach"
}

run_tmux_smoke() {
  python3 -B scripts/tmux/test_helpers.py
  bash -n scripts/tmux/tmux-store
  if [ "$(uname -s)" = "Darwin" ] && command -v tmux >/dev/null 2>&1; then
    TMUX_STORE_RUNTIME_TESTS=1 python3 -B -m unittest discover -s scripts/tmux -p 'test_store.py' -v
  else
    python3 -B -m unittest discover -s scripts/tmux -p 'test_store.py' -v
  fi
  if ! command -v tmux >/dev/null 2>&1; then
    if [ "${CI:-}" = "true" ]; then
      echo "tmux is required for CI runtime checks" >&2
      return 1
    fi
    echo "tmux not found; skipping local native runtime check"
    return 0
  fi
  python3 -B scripts/tmux/test_profile.py
}

run_apollo_smoke() {
  local test_root fixtures fake_bin test_home lock bad_lock first_current curl_count_before curl_count_after out

  [ -f scripts/apollo-releases.tsv ]
  [ -f scripts/apollo-theme.sh ]
  [ ! -d themes/apollo ]
  grep -Fq 'theme = "apollo"' config/sonicterm/sonicterm.toml
  grep -Fq 'apollo-rmux.conf' config/rmux/rmux.conf
  grep -Fq 'apollo.tmux' config/tmux/tmux.conf
  grep -Fq 'EZA_CONFIG_DIR' config/zsh/custom.zsh
  if grep -En '^[[:space:]]*((export|typeset)[[:space:]]+)?ZSH_THEME=' config/zsh/*.zsh; then
    echo "managed zsh helpers must leave theme selection to .zshrc" >&2
    return 1
  fi
  grep -Fq 'FAST_WORK_DIR' config/zsh/custom.zsh
  grep -Fq $'link\tconfig/zsh/themes/apollo.zsh-theme\t.oh-my-zsh/custom/themes/apollo.zsh-theme' config/manifest.tsv
  jq -e '.theme == "custom:apollo" and .env.CLAUDE_CODE_TMUX_TRUECOLOR == "1"' \
    config/claude/settings.json >/dev/null
  jq -e '.theme == "default"' config/copilot/settings.json >/dev/null

  if grep -En '#[0-9a-fA-F]{6}|38;2;|48;2;' \
      config/claude/statusline.sh \
      config/copilot/statusline.sh \
      config/zsh/themes/apollo.zsh-theme || \
      grep -En '#[0-9a-fA-F]{6}|38;2;|48;2;' config/rmux/rmux.conf config/tmux/tmux.conf; then
    echo "tracked active theme consumers contain embedded palette colors" >&2
    return 1
  fi

  test_root="$(mktemp -d)"
  trap 'rm -rf "${test_root:-}"' RETURN
  fixtures="$test_root/fixtures"
  fake_bin="$test_root/bin"
  test_home="$test_root/home"
  lock="$test_root/releases.tsv"
  bad_lock="$test_root/releases-bad.tsv"
  mkdir -p "$fixtures" "$fake_bin" "$test_home/.claude" "$test_home/.sonicterm/themes"

  python3 - "$fixtures/palette.json" <<'PY'
import json
import sys

color = lambda value: f"#{value:06x}"
colors = {
    "background": color(1),
    "surface": color(2),
    "surfaceHover": color(3),
    "selection": color(4),
    "foreground": color(5),
    "foregroundSecondary": color(6),
    "foregroundInactive": color(7),
    "foregroundBright": color(8),
    "accent": color(9),
    "danger": color(10),
    "success": color(11),
    "info": color(12),
    "magenta": color(13),
    "cyan": color(14),
    "ansiBrightBlack": color(15),
}
palette = {
    "schemaVersion": 1,
    "id": "apollo",
    "name": "Apollo",
    "appearance": "dark",
    "colors": colors,
    "roles": {
        "canvas": "{colors.background}",
        "textPrimary": "{colors.foreground}",
        "textSecondary": "{colors.foregroundSecondary}",
        "textInactive": "{colors.foregroundInactive}",
        "focus": "{colors.accent}",
        "error": "{colors.danger}",
        "warning": "{colors.accent}",
        "success": "{colors.success}",
        "information": "{colors.info}",
    },
    "terminal": {
        "foreground": colors["foreground"],
        "background": colors["background"],
        "cursor": colors["accent"],
        "cursorText": colors["background"],
        "selection": {"color": colors["selection"], "alpha": 0.5, "foregroundMode": "preserve"},
        "ansi": [color(value) for value in range(16, 24)],
        "bright": [color(value) for value in range(24, 32)],
    },
}
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(palette, handle, separators=(",", ":"))
    handle.write("\n")
PY
  printf 'name = "Apollo"\n' >"$fixtures/apollo.toml"
  printf 'set-option -g status-style "bg=default,fg=default"\n' >"$fixtures/apollo-rmux.conf"
  printf 'set-option -g status-style "bg=default,fg=default"\n' >"$fixtures/apollo.tmux"
  printf 'colourful: true\n' >"$fixtures/theme.yml"

  {
    printf '# id\tkind\trepository\ttag\tartifact\n'
    printf 'palette\traw\texample/apollo-theme\tv1.0.0\tpalette/apollo.json\n'
    printf 'sonicterm\trelease\texample/apollo-theme\tsonicterm-v1.0.0\tapollo.toml\n'
    printf 'rmux\trelease\texample/apollo-theme\trmux-v1.0.0\tapollo-rmux.conf\n'
    printf 'tmux\trelease\texample/apollo-theme\ttmux-v1.0.0\tapollo.tmux\n'
    printf 'eza\trelease\texample/apollo-theme\teza-v1.0.0\ttheme.yml\n'
  } >"$lock"

  cat >"$fake_bin/curl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
url=""
out=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift 2 ;;
    http*) url=$1; shift ;;
    *) shift ;;
  esac
done
printf '%s\n' "$url" >>"$APOLLO_TEST_CURL_LOG"
case "$url" in
  */palette/apollo.json) source_file="$APOLLO_TEST_FIXTURES/palette.json" ;;
  */apollo.toml) source_file="$APOLLO_TEST_FIXTURES/apollo.toml" ;;
  */apollo-rmux.conf) source_file="$APOLLO_TEST_FIXTURES/apollo-rmux.conf" ;;
  */apollo.tmux) source_file="$APOLLO_TEST_FIXTURES/apollo.tmux" ;;
  */theme.yml) source_file="$APOLLO_TEST_FIXTURES/theme.yml" ;;
  *) exit 22 ;;
esac
cp "$source_file" "$out"
SH
  chmod +x "$fake_bin/curl"
  printf '{"keep":true}\n' >"$test_home/.claude.json"
  printf 'user theme\n' >"$test_home/.sonicterm/themes/apollo.toml"

  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_RELEASES_FILE="$lock"
    export APOLLO_ROOT="$test_home/.local/share/dot-configs/apollo"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_validate_lock "$APOLLO_RELEASES_FILE"
    install_apollo_themes >/dev/null
  )
  [ -L "$test_home/.local/share/dot-configs/apollo/current" ]
  first_current="$(readlink "$test_home/.local/share/dot-configs/apollo/current")"
  mkdir -p "$test_root/blocked-home"
  printf 'blocked\n' >"$test_root/blocked-home/.sonicterm"
  printf 'adapter-v2\n' >"$test_root/adapter-v2"
  if (
    export HOME="$test_root/blocked-home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_RELEASES_FILE="$lock"
    export APOLLO_ROOT="$test_home/.local/share/dot-configs/apollo"
    export APOLLO_THEME_SCRIPT="$test_root/adapter-v2"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null 2>&1; then
    echo "Apollo activation unexpectedly succeeded with a blocked consumer path" >&2
    return 1
  fi
  [ "$(readlink "$test_home/.local/share/dot-configs/apollo/current")" = "$first_current" ]

  mkdir -p "$test_home/.local/share/dot-configs/apollo/sets/switch-test"
  (
    export HOME="$test_home"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_switch_current "$test_home/.local/share/dot-configs/apollo" "sets/switch-test"
  )
  [ "$(readlink "$test_home/.local/share/dot-configs/apollo/current")" = "sets/switch-test" ]
  (
    export HOME="$test_home"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_switch_current "$test_home/.local/share/dot-configs/apollo" "$first_current"
  )
  [ "$(readlink "$test_home/.local/share/dot-configs/apollo/current")" = "$first_current" ]
  [ -L "$test_home/.sonicterm/themes/apollo.toml" ]
  [ -z "$(find "$test_home" -name '*.bak.*' -print)" ]
  [ -L "$test_home/.config/rmux-apollo-theme/apollo-rmux.conf" ]
  [ -L "$test_home/.config/tmux-apollo-theme/apollo.tmux" ]
  cmp -s "$fixtures/apollo.tmux" "$test_home/.config/tmux-apollo-theme/apollo.tmux"
  [ -L "$test_home/.config/eza-apollo-theme/theme.yml" ]
  [ -L "$test_home/.claude/themes/apollo.json" ]
  jq -e '.keep == true and .theme == "custom:apollo"' "$test_home/.claude.json" >/dev/null
  jq -e '
    .name == "Apollo" and
    .base == "dark-ansi" and
    (.overrides | type == "object") and
    .overrides.diffAdded == "#000004" and
    .overrides.diffRemoved == "#000003" and
    .overrides.diffAddedDimmed == "#000003" and
    .overrides.diffRemovedDimmed == "#000002" and
    .overrides.diffAddedWord == "#000005" and
    .overrides.diffRemovedWord == "#000004" and
    .overrides.diffAdded != .overrides.success and
    .overrides.diffRemoved != .overrides.error
  ' "$test_home/.claude/themes/apollo.json" >/dev/null
  bash -n "$test_home/.local/share/dot-configs/apollo/current/generated/statusline-colors.sh"
  zsh -n "$test_home/.local/share/dot-configs/apollo/current/generated/zsh-colors.zsh"

  curl_count_before="$(wc -l <"$test_root/curl.log" | tr -d ' ')"
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_RELEASES_FILE="$lock"
    export APOLLO_ROOT="$test_home/.local/share/dot-configs/apollo"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  )
  curl_count_after="$(wc -l <"$test_root/curl.log" | tr -d ' ')"
  [ "$curl_count_before" = "$curl_count_after" ]
  [ "$first_current" = "$(readlink "$test_home/.local/share/dot-configs/apollo/current")" ]
  [ -z "$(find "$test_home" -name '*.bak.*' -print)" ]

  # The lock pins tags only: a sixth (checksum) column is rejected.
  awk -F '\t' 'BEGIN { OFS="\t" } $1 == "palette" { $6 = "0000000000000000000000000000000000000000000000000000000000000000" } { print }' \
    "$lock" >"$bad_lock"
  if (
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_validate_lock "$bad_lock"
  ) >/dev/null 2>&1; then
    echo "Apollo lock validator accepted a checksum column" >&2
    return 1
  fi

  # A set whose files changed on disk fails validation (checked on the active
  # set, before a tag bump prunes it).
  apollo_set_file="$test_home/.local/share/dot-configs/apollo/$first_current/sonicterm/apollo.toml"
  cp "$apollo_set_file" "$test_root/set-file.bak"
  printf 'name = "Apollo\n' >"$apollo_set_file"
  if (
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_validate_bundle "$test_home/.local/share/dot-configs/apollo/$first_current" "$lock"
  ) >/dev/null 2>&1; then
    echo "Apollo bundle validation accepted a modified file" >&2
    return 1
  fi
  cp "$test_root/set-file.bak" "$apollo_set_file"

  # Bumping a tag downloads that release again; the cache is keyed by tag.
  awk -F '\t' 'BEGIN { OFS="\t" } $1 == "tmux" { $4 = "tmux-v1.0.1" } { print }' "$lock" >"$test_root/bumped.tsv"
  curl_count_before="$(wc -l <"$test_root/curl.log" | tr -d ' ')"
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_RELEASES_FILE="$test_root/bumped.tsv"
    export APOLLO_ROOT="$test_home/.local/share/dot-configs/apollo"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null
  [ "$(tail -n +$((curl_count_before + 1)) "$test_root/curl.log")" = "https://github.com/example/apollo-theme/releases/download/tmux-v1.0.1/apollo.tmux" ] || {
    echo "Apollo tag bump did not download exactly the bumped release" >&2
    return 1
  }
  [ "$(readlink "$test_home/.local/share/dot-configs/apollo/current")" != "$first_current" ]
  [ ! -e "$test_home/.local/share/dot-configs/apollo/$first_current" ] || {
    echo "Apollo kept the previous set after a tag bump" >&2
    return 1
  }
  # A cached download that no longer matches its download-time record is
  # fetched again, and a set whose files changed is not reused.
  apollo_blob="$(find "$test_home/.local/share/dot-configs/apollo/blobs" -path '*sonicterm-v1.0.0*' -name apollo.toml -type f | head -n 1)"
  [ -n "$apollo_blob" ]
  printf 'name = "Apollo\n' >"$apollo_blob"
  awk -F '\t' 'BEGIN { OFS="\t" } $1 == "rmux" { $4 = "rmux-v1.0.1" } { print }' "$lock" >"$test_root/bumped2.tsv"
  curl_count_before="$(wc -l <"$test_root/curl.log" | tr -d ' ')"
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_RELEASES_FILE="$test_root/bumped2.tsv"
    export APOLLO_ROOT="$test_home/.local/share/dot-configs/apollo"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null
  tail -n +$((curl_count_before + 1)) "$test_root/curl.log" | grep -Fxq 'https://github.com/example/apollo-theme/releases/download/sonicterm-v1.0.0/apollo.toml' || {
    echo "Apollo reused a corrupt cached download" >&2
    return 1
  }
  cmp -s "$fixtures/apollo.toml" "$test_home/.local/share/dot-configs/apollo/current/sonicterm/apollo.toml"

  # Distinct artifact paths never share a cache entry.
  (
    export APOLLO_ROOT="$test_root/cache-key"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    a="$(apollo_blob_path example/apollo-theme v1.0.0 palette/apollo.json)"
    b="$(apollo_blob_path example/apollo-theme v1.0.0 palette_apollo.json)"
    [ "$a" != "$b" ]
  ) || { echo "Apollo cache keys collide for distinct artifacts" >&2; return 1; }

  # A trailing empty column still counts as a sixth field.
  awk 'BEGIN { OFS="" } $1 == "palette" { print $0, "\t"; next } { print }' "$lock" >"$test_root/trailing.tsv"
  if (
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_validate_lock "$test_root/trailing.tsv"
  ) >/dev/null 2>&1; then
    echo "Apollo lock validator accepted an empty sixth column" >&2
    return 1
  fi

  # A malformed earlier row cannot hide a trailing sixth column.
  { printf '\t\n'; cat "$test_root/trailing.tsv"; } >"$test_root/trailing2.tsv"
  if (
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_validate_lock "$test_root/trailing2.tsv"
  ) >/dev/null 2>&1; then
    echo "Apollo lock validator accepted a sixth column after an empty-id row" >&2
    return 1
  fi

  # Repository names cannot walk out of the cache root.
  for bad_repo in '../..' 'apollo-theme/..' './apollo-theme' 'apollo-theme/.'; do
    awk -F '\t' -v repo="$bad_repo" 'BEGIN { OFS="\t" } $1 == "sonicterm" { $3 = repo } { print }' "$lock" >"$test_root/repo.tsv"
    if (
      DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
      apollo_validate_lock "$test_root/repo.tsv"
    ) >/dev/null 2>&1; then
      echo "Apollo lock validator accepted repository: $bad_repo" >&2
      return 1
    fi
  done

  # Restore the first set for the switch-back check below.
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_RELEASES_FILE="$lock"
    export APOLLO_ROOT="$test_home/.local/share/dot-configs/apollo"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null
  first_current="$(readlink "$test_home/.local/share/dot-configs/apollo/current")"

  # Each install keeps only what current needs: other sets, legacy flat SHA
  # blobs, tag dirs the lock no longer names, and stray temp files are pruned.
  # Nothing outside the Apollo root is touched.
  apollo_root_dir="$test_home/.local/share/dot-configs/apollo"
  mkdir -p "$apollo_root_dir/sets/0000000000000000000000000000000000000000000000000000000000000000/palette"
  printf 'old\n' >"$apollo_root_dir/blobs/1111111111111111111111111111111111111111111111111111111111111111"
  mkdir -p "$apollo_root_dir/blobs/example/apollo-theme/tmux-v0.0.9"
  printf 'old\n' >"$apollo_root_dir/blobs/example/apollo-theme/tmux-v0.0.9/apollo.tmux"
  printf 'partial\n' >"$apollo_root_dir/blobs/example/apollo-theme/eza-v1.0.0/theme.yml.AbC123"
  printf 'keep\n' >"$test_home/.local/share/dot-configs/outside-apollo"
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_RELEASES_FILE="$lock"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null
  apollo_kept_sets="$(find "$apollo_root_dir/sets" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')"
  [ "$apollo_kept_sets" = 1 ] || { echo "Apollo kept $apollo_kept_sets sets; want only current" >&2; return 1; }
  [ "sets/$(basename "$(find "$apollo_root_dir/sets" -mindepth 1 -maxdepth 1)")" = "$(readlink "$apollo_root_dir/current")" ]
  [ -z "$(find "$apollo_root_dir/blobs" -maxdepth 1 -type f)" ] || { echo "Apollo kept a legacy flat blob" >&2; return 1; }
  [ ! -e "$apollo_root_dir/blobs/example/apollo-theme/tmux-v0.0.9" ] || { echo "Apollo kept a tag dir not in the lock" >&2; return 1; }
  [ -z "$(find "$apollo_root_dir/blobs" -name '*.??????' ! -name '*.sha256')" ] || { echo "Apollo kept a stray temp download" >&2; return 1; }
  [ -s "$apollo_root_dir/blobs/example/apollo-theme/eza-v1.0.0/theme.yml" ]
  [ -f "$test_home/.local/share/dot-configs/outside-apollo" ] || { echo "Apollo prune touched a file outside its root" >&2; return 1; }
  cmp -s "$fixtures/apollo.tmux" "$test_home/.config/tmux-apollo-theme/apollo.tmux"
  first_current="$(readlink "$apollo_root_dir/current")"

  # Switching back to the original lock rebuilds from cached downloads without
  # downloading (the previous set itself was pruned).
  curl_count_before="$(wc -l <"$test_root/curl.log" | tr -d ' ')"
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_RELEASES_FILE="$lock"
    export APOLLO_ROOT="$test_home/.local/share/dot-configs/apollo"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null
  [ "$(wc -l <"$test_root/curl.log" | tr -d ' ')" = "$curl_count_before" ]
  [ "$(readlink "$test_home/.local/share/dot-configs/apollo/current")" = "$first_current" ]

  # A set whose files the user edited (through the `current` links) is kept on
  # the next switch, not pruned.
  apollo_edited_set="$(readlink "$apollo_root_dir/current")"
  printf '# my tweak\n' >>"$apollo_root_dir/$apollo_edited_set/tmux/apollo.tmux"
  awk -F '\t' 'BEGIN { OFS="\t" } $1 == "eza" { $4 = "eza-v1.0.2" } { print }' "$lock" >"$test_root/bumped3.tsv"
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_RELEASES_FILE="$test_root/bumped3.tsv"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >"$test_root/edited.out"
  [ -d "$apollo_root_dir/$apollo_edited_set" ] || { echo "Apollo pruned a set with user edits" >&2; return 1; }
  grep -q 'kept' "$test_root/edited.out" || { echo "Apollo did not report the kept edited set" >&2; return 1; }
  rm -rf -- "$apollo_root_dir/$apollo_edited_set"
  # Return to the original lock for the checks below.
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_RELEASES_FILE="$lock"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null
  first_current="$(readlink "$apollo_root_dir/current")"

  # Installs are serialized by a kernel lock: while a live process holds it, a
  # second install changes nothing; the lock dies with its holder.
  apollo_before="$(readlink "$apollo_root_dir/current")"
  : >"$apollo_root_dir/.install.flock"
  perl -MFcntl=:flock -e 'open(my $f, ">>", $ARGV[0]) or die; flock($f, LOCK_EX) or die; sleep 300' \
    "$apollo_root_dir/.install.flock" &
  apollo_holder=$!
  sleep 1
  if (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    export APOLLO_LOCK_WAIT=1
    export APOLLO_RELEASES_FILE="$test_root/bumped.tsv"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null 2>&1; then
    kill "$apollo_holder" 2>/dev/null
    echo "Apollo install ran while another install held the lock" >&2
    return 1
  fi
  [ "$(readlink "$apollo_root_dir/current")" = "$apollo_before" ]
  kill -9 "$apollo_holder" 2>/dev/null; wait "$apollo_holder" 2>/dev/null || true
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    export APOLLO_LOCK_WAIT=1
    export APOLLO_RELEASES_FILE="$lock"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null || { echo "Apollo install stayed blocked after the lock holder died" >&2; return 1; }

  # A generated file edited through its consumer link marks its set as edited.
  apollo_gen_set="$(readlink "$apollo_root_dir/current")"
  cp "$apollo_root_dir/$apollo_gen_set/generated/claude/apollo.json" "$test_root/gen.bak"
  printf ' ' >>"$test_home/.claude/themes/apollo.json"
  if (
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_set_unmodified "$apollo_root_dir/$apollo_gen_set"
  ); then
    echo "Apollo edit guard missed an edited generated file" >&2
    return 1
  fi
  cp "$test_root/gen.bak" "$apollo_root_dir/$apollo_gen_set/generated/claude/apollo.json"

  # Prune never follows a symlinked sets/ or blobs/ out of the root.
  apollo_link_root="$test_root/link-root"
  mkdir -p "$apollo_link_root" "$test_root/outside/active" "$test_root/outside/user-project"
  : >"$test_root/outside/active/.complete"
  printf 'notes\n' >"$test_root/outside/user-project/notes"
  ln -s "$test_root/outside" "$apollo_link_root/sets"
  ln -s sets/active "$apollo_link_root/current"
  (
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_prune "$apollo_link_root" "$lock"
  ) >/dev/null 2>&1 || true
  [ -f "$test_root/outside/user-project/notes" ] || { echo "Apollo prune followed a symlinked sets/ out of its root" >&2; return 1; }

  # A failed publish of a new set leaves the working activation untouched.
  apollo_before="$(readlink "$apollo_root_dir/current")"
  mkdir -p "$fake_bin/failmv"
  printf '#!/bin/bash\ncase "$*" in *sets/.*) exit 1 ;; esac\nexec /bin/mv "$@"\n' >"$fake_bin/failmv/mv"
  chmod +x "$fake_bin/failmv/mv"
  awk -F '\t' 'BEGIN { OFS="\t" } $1 == "eza" { $4 = "eza-v1.0.3" } { print }' "$lock" >"$test_root/bumped4.tsv"
  if (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    export APOLLO_LOCK_WAIT=1
    export PATH="$fake_bin/failmv:$PATH"
    export APOLLO_RELEASES_FILE="$test_root/bumped4.tsv"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null 2>&1; then
    echo "Apollo install reported success after failing to publish its set" >&2
    return 1
  fi
  [ "$(readlink "$apollo_root_dir/current")" = "$apollo_before" ] || { echo "Apollo switched to a set it failed to publish" >&2; return 1; }
  [ -d "$apollo_root_dir/$apollo_before" ]

  # Sets built before every file was recorded list only the five downloads.
  # An unedited one is still pruned; one with an edited generated file is kept.
  apollo_cur="$(readlink "$apollo_root_dir/current")"
  for apollo_old in 1111111111111111111111111111111111111111111111111111111111111111 2222222222222222222222222222222222222222222222222222222222222222; do
    cp -R "$apollo_root_dir/$apollo_cur" "$apollo_root_dir/sets/$apollo_old"
    grep -E '  (palette|sonicterm|rmux|tmux|eza)/' "$apollo_root_dir/$apollo_cur/SHA256SUMS" \
      >"$apollo_root_dir/sets/$apollo_old/SHA256SUMS"
  done
  printf ' ' >>"$apollo_root_dir/sets/2222222222222222222222222222222222222222222222222222222222222222/generated/claude/apollo.json"
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    export APOLLO_LOCK_WAIT=1
    export APOLLO_RELEASES_FILE="$lock"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_prune "$apollo_root_dir" "$lock"
  ) >/dev/null
  [ ! -e "$apollo_root_dir/sets/1111111111111111111111111111111111111111111111111111111111111111" ] || { echo "Apollo kept an unedited old-format set" >&2; return 1; }
  [ -d "$apollo_root_dir/sets/2222222222222222222222222222222222222222222222222222222222222222" ] || { echo "Apollo pruned an old-format set with an edited generated file" >&2; return 1; }
  rm -rf -- "$apollo_root_dir/sets/2222222222222222222222222222222222222222222222222222222222222222"
  # An extra file under generated/ that the build never writes is user work.
  apollo_cur="$(readlink "$apollo_root_dir/current")"
  cp -R "$apollo_root_dir/$apollo_cur" "$apollo_root_dir/sets/3333333333333333333333333333333333333333333333333333333333333333"
  grep -E '  (palette|sonicterm|rmux|tmux|eza)/' "$apollo_root_dir/$apollo_cur/SHA256SUMS" \
    >"$apollo_root_dir/sets/3333333333333333333333333333333333333333333333333333333333333333/SHA256SUMS"
  printf 'my notes\n' >"$apollo_root_dir/sets/3333333333333333333333333333333333333333333333333333333333333333/generated/notes.txt"
  (
    export HOME="$test_home"
    export APOLLO_ROOT="$apollo_root_dir"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    apollo_prune "$apollo_root_dir" "$lock"
  ) >/dev/null
  [ -f "$apollo_root_dir/sets/3333333333333333333333333333333333333333333333333333333333333333/generated/notes.txt" ] || {
    echo "Apollo pruned a set holding an extra file under generated/" >&2
    return 1
  }
  rm -rf -- "$apollo_root_dir/sets/3333333333333333333333333333333333333333333333333333333333333333"

  # A directory lock left by the previous lock format: removed when its owner
  # is gone, honored while its owner lives.
  apollo_flock_inode="$(ls -i "$apollo_root_dir/.install.flock" | awk '{print $1}')"
  mkdir "$apollo_root_dir/.install.lock"
  sleep 300 &
  apollo_holder=$!
  printf '%s\n' "$apollo_holder" >"$apollo_root_dir/.install.lock/pid"
  if (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    export APOLLO_LOCK_WAIT=1
    export APOLLO_RELEASES_FILE="$lock"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null 2>&1; then
    kill "$apollo_holder" 2>/dev/null
    echo "Apollo install ignored a live old-format directory lock" >&2
    return 1
  fi
  kill -9 "$apollo_holder" 2>/dev/null; wait "$apollo_holder" 2>/dev/null || true
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    export APOLLO_LOCK_WAIT=1
    export APOLLO_RELEASES_FILE="$lock"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null 2>&1 || { echo "Apollo install stayed blocked by a dead old-format directory lock" >&2; return 1; }
  [ ! -e "$apollo_root_dir/.install.lock" ] || { echo "Apollo did not remove the old-format directory lock" >&2; return 1; }
  # An empty file there (an interim lock format) is removed too.
  : >"$apollo_root_dir/.install.lock"
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    export APOLLO_RELEASES_FILE="$lock"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null
  [ ! -e "$apollo_root_dir/.install.lock" ] || { echo "Apollo left an empty old lock file" >&2; return 1; }
  # The kernel lock file is never unlinked, so concurrent installs always
  # contend for the same inode (unlinking it let two installs both win).
  [ "$(ls -i "$apollo_root_dir/.install.flock" | awk '{print $1}')" = "$apollo_flock_inode" ] || {
    echo "Apollo replaced its lock file; concurrent installs could both acquire it" >&2
    return 1
  }

  # Two installs that both find a dead old-format lock still run one at a time.
  mkdir "$apollo_root_dir/.install.lock"
  printf '999999\n' >"$apollo_root_dir/.install.lock/pid"
  for apollo_n in 1 2; do
    (
      export HOME="$test_home"
      export PATH="$fake_bin:$PATH"
      export APOLLO_ROOT="$apollo_root_dir"
      export APOLLO_TEST_FIXTURES="$fixtures"
      export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
      export APOLLO_SKIP_FSH=1
      export APOLLO_LOCK_WAIT=30
      export APOLLO_RELEASES_FILE="$([ "$apollo_n" = 1 ] && echo "$lock" || echo "$test_root/bumped.tsv")"
      DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
      install_apollo_themes
    ) >"$test_root/race-$apollo_n.out" 2>&1 &
  done
  wait
  apollo_now="$(readlink "$apollo_root_dir/current")"
  [ -d "$apollo_root_dir/$apollo_now" ] && [ -f "$apollo_root_dir/$apollo_now/.complete" ] || {
    echo "Apollo concurrent installs left current dangling" >&2
    return 1
  }
  (
    export HOME="$test_home"
    export PATH="$fake_bin:$PATH"
    export APOLLO_ROOT="$apollo_root_dir"
    export APOLLO_TEST_FIXTURES="$fixtures"
    export APOLLO_TEST_CURL_LOG="$test_root/curl.log"
    export APOLLO_SKIP_FSH=1
    export APOLLO_RELEASES_FILE="$lock"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    install_apollo_themes
  ) >/dev/null

  # App tags are bound to their own row: <id>-vX.Y.Z. The palette keeps vX.Y.Z.
  local tag_case tag_lock
  for tag_case in 'tmux v1.0.0' 'tmux rmux-v1.0.0' 'tmux tmux-v1' 'palette palette-v1.0.0'; do
    tag_lock="$test_root/tag-case.tsv"
    awk -F '\t' -v id="${tag_case%% *}" -v tag="${tag_case#* }" \
      'BEGIN { OFS="\t" } $1 == id { $4 = tag } { print }' "$lock" >"$tag_lock"
    if (
      DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
      apollo_validate_lock "$tag_lock"
    ) >/dev/null 2>&1; then
      echo "Apollo lock validator accepted tag case: $tag_case" >&2
      return 1
    fi
  done
  apollo_validate_lock_real="$(DOT_CONFIGS_INSTALL_LIB_ONLY=1 bash -c 'source install.sh; apollo_validate_lock scripts/apollo-releases.tsv && echo ok' 2>&1)"
  [ "$apollo_validate_lock_real" = ok ] || {
    echo "Apollo lock validator rejected scripts/apollo-releases.tsv: $apollo_validate_lock_real" >&2
    return 1
  }
  [ "$first_current" = "$(readlink "$test_home/.local/share/dot-configs/apollo/current")" ]

  out="$(printf '{}' | HOME="$test_home" bash config/claude/statusline.sh)"
  printf '%s' "$out" | grep -q $'\033\[38;2;'
  out="$(printf '{}' | HOME="$test_home" CLAUDE_STATUSLINE_NO_COLOR=1 bash config/claude/statusline.sh)"
  if printf '%s' "$out" | grep -q $'\033\['; then
    echo "Claude no-color status line still emits ANSI escapes" >&2
    return 1
  fi

  local colors_file payload old_home pct code rows out_icons
  colors_file="$test_home/.local/share/dot-configs/apollo/current/generated/statusline-colors.sh"
  grep -Fq "C_FG_BRIGHT=" "$colors_file" || {
    echo "generated statusline colors are missing C_FG_BRIGHT" >&2
    return 1
  }
  (
    # shellcheck disable=SC1090
    . "$colors_file"
    [ "$C_FG_BRIGHT" = "$(printf '\033[38;2;0;0;8m')" ] || {
      echo "C_FG_BRIGHT was not generated from foregroundBright" >&2
      exit 1
    }
    [ "$C_FG" = "$(printf '\033[38;2;0;0;5m')" ]
    [ "$C_FG_DIM" = "$(printf '\033[38;2;0;0;7m')" ]
  )

  # Labels use the muted inactive foreground; Copilot values keep the bright role.
  payload='{"model":{"display_name":"Claude Sonnet 4.5 (max)"},"workspace":{"current_dir":"'"$test_home"'"},"context_window":{"used_percentage":50,"context_window_size":100000}}'
  out="$(printf '%s' "$payload" | HOME="$test_home" \
    COPILOT_STATUSLINE_NO_ICONS=1 \
    COPILOT_STATUSLINE_SEGMENTS='model effort ctx \n path' \
    bash config/copilot/statusline.sh)"
  printf '%s' "$out" | grep -Fq $'\033[38;2;0;0;7mModel\033[0m \033[38;2;0;0;8mSonnet 4.5\033[0m' || {
    echo "Model segment lost the muted label / bright value styling" >&2
    return 1
  }
  printf '%s' "$out" | grep -Fq $'\033[38;2;0;0;7mEffort\033[0m \033[38;2;0;0;8mmax\033[0m' || {
    echo "Effort segment lost the bright value styling" >&2
    return 1
  }
  printf '%s' "$out" | grep -Fq $'\033[38;2;0;0;7mPath\033[0m \033[38;2;0;0;8m~\033[0m' || {
    echo "Path segment lost the muted label / bright value styling" >&2
    return 1
  }
  # With icons, the icon carries the accent and the label stays muted.
  out_icons="$(printf '%s' "$payload" | HOME="$test_home" \
    COPILOT_STATUSLINE_SEGMENTS='model' bash config/copilot/statusline.sh)"
  printf '%s' "$out_icons" | grep -Fq $'\033[38;2;0;0;14m\xef\x8b\x9b \033[38;2;0;0;7mModel\033[0m' || {
    echo "Model icon lost its aqua accent / muted label" >&2
    return 1
  }
  # Capacity suffix and ordinary separators use the dim foreground, not C_DIM.
  printf '%s' "$out" | grep -Fq $'\033[38;2;0;0;7m of 100k\033[0m' || {
    echo "context capacity is not using the dim foreground role" >&2
    return 1
  }
  printf '%s' "$out" | grep -Fq $'\033[38;2;0;0;7m │ \033[0m' || {
    echo "ordinary separators are not using the dim foreground role" >&2
    return 1
  }
  if printf '%s' "$out" | grep -Fq $'\033[2m'; then
    echo "ordinary status-line row still emits the bare C_DIM attribute" >&2
    return 1
  fi

  # Numeric context boundaries keep green / yellow / red.
  while IFS=' ' read -r pct code; do
    [ -n "$pct" ] || continue
    out="$(printf '{"context_window":{"used_percentage":%s}}' "$pct" | HOME="$test_home" \
      COPILOT_STATUSLINE_NO_ICONS=1 COPILOT_STATUSLINE_SEGMENTS='ctx' \
      bash config/copilot/statusline.sh)"
    printf '%s' "$out" | grep -Fq "$(printf '\033[38;2;0;0;%sm%s%%' "$code" "$pct")" || {
      echo "context color boundary changed at ${pct}%" >&2
      return 1
    }
  done <<'BOUNDS'
49 11
50 9
80 10
BOUNDS

  # Default: a padding row, line 1, and line 2 (the path; no repo here).
  printf '%s' "$payload" | HOME="$test_home" bash config/copilot/statusline.sh \
    >"$test_root/default-line.txt"
  rows="$(tr -dc '\n' <"$test_root/default-line.txt" | wc -c | tr -d ' ')"
  [ "$rows" = "2" ] || {
    echo "default Copilot status line is no longer a padding row plus two lines (separators: $rows)" >&2
    return 1
  }

  # No-color, legacy no-dim, and a missing include all stay plain text.
  for mode in COPILOT_STATUSLINE_NO_COLOR COPILOT_STATUSLINE_NO_DIM; do
    out="$(printf '%s' "$payload" | HOME="$test_home" \
      env "$mode=1" bash config/copilot/statusline.sh)"
    if printf '%s' "$out" | grep -q $'\033\['; then
      echo "$mode=1 still emits ANSI escapes" >&2
      return 1
    fi
    printf '%s' "$out" | grep -Fq 'Sonnet 4.5'
  done
  out="$(printf '%s' "$payload" | HOME="$test_root/blocked-home" bash config/copilot/statusline.sh)"
  if printf '%s' "$out" | grep -q $'\033\['; then
    echo "a missing color include still emits ANSI escapes" >&2
    return 1
  fi

  # An older include without C_FG_BRIGHT falls back to C_FG, never to empty.
  old_home="$test_root/old-include-home"
  mkdir -p "$old_home/.local/share/dot-configs/apollo/current/generated"
  grep -v 'C_FG_BRIGHT=' "$colors_file" \
    >"$old_home/.local/share/dot-configs/apollo/current/generated/statusline-colors.sh"
  out="$(printf '%s' "$payload" | HOME="$old_home" \
    COPILOT_STATUSLINE_NO_ICONS=1 COPILOT_STATUSLINE_SEGMENTS='model' \
    bash config/copilot/statusline.sh)"
  printf '%s' "$out" | grep -Fq $'\033[38;2;0;0;7mModel\033[0m \033[38;2;0;0;5mSonnet 4.5\033[0m' || {
    echo "an older color include did not fall back to C_FG" >&2
    return 1
  }

  # The shared generator must not change Claude's status line.
  if grep -Fq 'C_FG_BRIGHT' config/claude/statusline.sh; then
    echo "Claude status line must not adopt the bright foreground role" >&2
    return 1
  fi
  out="$(printf '{}' | HOME="$test_home" bash config/claude/statusline.sh)"
  if printf '%s' "$out" | grep -Fq $'\033[38;2;0;0;8m'; then
    echo "Claude status line started emitting the bright foreground color" >&2
    return 1
  fi

  rm -rf "$test_root"
  test_root=""
  trap - RETURN
  echo "Apollo release bundle, generated adapters, and safe activation ok"
}

run_shell_update_smoke() {
  python3 -IB scripts/test-uu-progress.py
  bash scripts/test-uu-items.sh
  (
    local test_root origin seed work custom capture out step_rows row summary fake_bin fake_brew test_home claude_dir mine order loc mode live_pid
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    export GIT_AUTHOR_NAME=check GIT_AUTHOR_EMAIL=check@example.com
    export GIT_COMMITTER_NAME=check GIT_COMMITTER_EMAIL=check@example.com
    unset DOT_CONFIGS_DIR HOMEBREW_PREFIX

    # uu: a clone behind its upstream fast-forwards, then runs install.sh with the given options.
    origin="$test_root/origin.git"
    seed="$test_root/seed"
    work="$test_root/work"
    custom="$test_root/home/.oh-my-zsh/custom"
    capture="$test_root/install-args"
    git init -q --bare -b main "$origin"
    git init -q -b main "$seed"
    mkdir -p "$seed/config/zsh" "$custom"
    cp config/zsh/uu.zsh "$seed/config/zsh/uu.zsh"
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >"$UU_CAPTURE"\n' >"$seed/install.sh"
    chmod +x "$seed/install.sh"
    printf 'one\n' >"$seed/notes.txt"
    git -C "$seed" add -A
    git -C "$seed" commit -q -m first
    git -C "$seed" push -q "$origin" main
    git clone -q "$origin" "$work"
    printf 'two\n' >>"$seed/notes.txt"
    git -C "$seed" commit -q -am second
    git -C "$seed" push -q "$origin" main
    ln -s "$work/config/zsh/uu.zsh" "$custom/uu.zsh"

    # uu --firefox reaches install.sh, which then also sets up Firefox.
    out="$(UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu --firefox' _ "$custom/uu.zsh")"
    [ "$(git -C "$work" rev-parse HEAD)" = "$(git -C "$seed" rev-parse HEAD)" ]
    [ "$(cat "$capture")" = "--firefox" ]
    printf '%s\n' "$out" | grep -Fq 'second'
    rm -f "$capture"
    out="$(UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh")"
    printf '%s\n' "$out" | grep -Fq 'already at'
    [ -f "$capture" ]

    # Steps and items stream first; the plugin summary still aggregates only
    # successful results. Log noise stays hidden, including from the failure tail
    # when it is a progress marker. Before logging, ordinary lines pass through.
    cat >"$work/install.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >"$UU_CAPTURE"
echo 'Usage-like line before logging'
ts() { printf '[2026-12-04 10:00:00] %s\n' "$1"; }
[ "${UU_MODE:-}" = early ] && { echo 'install.sh: unknown option: --bogus'; exit 2; }
if [ "${UU_MODE:-}" = nolog ]; then
  echo 'Warning: cannot write install log at /nope/install.log'
else
  ts 'Install log: /tmp/check-install.log'
fi
st() { printf '\n'; ts "Step: $1 @$2"; }
st 'Homebrew packages' 1000
ts "Homebrew formula 'git' is already installed."
st 'npm CLIs and shell' 1002
st 'Links and themes' 1005
st 'pause' 1006
ts 'Firefox: skipped; run uu --firefox or ./install.sh --firefox to set it up.'
ts 'Herdr config: commit or discard local edits in config/herdr, then rerun ./install.sh'
ts 'Herdr config: kept your live keys.json'
st 'Plugins' 1006
ts 'Item: checking | plugin inventory cache'
ts 'Item: current | plugin inventory cache'
[ "${UU_MODE:-}" != stepfail ] || exit 3
ts '+ claude plugin update feature-crew@feature-crew --scope user'
ts 'Item: ok | claude plugin feature-crew@feature-crew'
ts 'Plugin updated: feature-crew@feature-crew 6.4.0 -> 6.5.0 (claude)'
ts 'Plugin updated: feature-crew@feature-crew 6.4.0 -> 6.5.0 (copilot)'
ts 'Plugin current: mermaid-tty@mermaid-tty 1.4.5 (claude)'
ts 'Plugin updated: mermaid-tty@mermaid-tty 1.4.4 -> 1.4.5 (copilot)'
ts 'Plugin current: swift-lsp@claude-plugins-official 1.0.0 (claude)'
ts 'Plugin installed: sample-plugin@sample-plugin 0.5.3 (copilot)'
ts 'Plugin ok: wk (copilot)'
ts 'Plugin current: twin@m 1.0 (claude)'
ts 'Plugin current: twin@m 1.1 (copilot)'
ts "$(printf 'Warning: stray \007bell')"
ts "$(printf 'Warning: claude lsp-x plugin \033[38:2::240:40:40mupdate\033[0m failed')"
# The real helper styles ACTION REQUIRED with red and bold.
RED="$(printf '\033[31m')" BOLD="$(printf '\033[1m')" RESET="$(printf '\033[0m')"
ts "$(printf '%s%sACTION REQUIRED:%s %s' "$RED" "$BOLD" "$RESET" 'add the WakaTime key')"
ts 'Error: a plugin step said no'
if [ "${UU_EXIT:-0}" != 0 ]; then
  for n in $(seq 1 25); do ts "tail line $n"; done
  ts 'Item: failed | feature-crew (copilot)'
  ts 'last line before failure'
  exit "$UU_EXIT"
fi
st 'Background services' 1047
st 'Local hook' 1057
ts 'Step: install tools'
ts 'Step: done'
printf '[2026-12-04 10:00:00] hook says hi with no newline'
st 'done' 1058
ts 'last line before failure'
SH
    chmod +x "$work/install.sh"
    git -C "$work" update-index --assume-unchanged install.sh
    # A commit subject holding an escape code stays plain off a terminal.
    printf 'three\n' >>"$seed/notes.txt"
    git -C "$seed" commit -q -am "$(printf 'red \033[31msubject\033[0m \033]8;;https://x\007link\033]8;;\007')"
    git -C "$seed" push -q "$origin" main
    out="$(UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" 2>&1)"
    printf '%s\n' "$out" | grep -Fq 'red subject link'
    case "$out" in *$'\033'*|*$'\007'*|*$'\r'*) echo "uu printed control codes to a non-terminal: $out" >&2; return 1 ;; esac
    printf '%s\n' "$out" | grep -Fq 'Usage-like line before logging'
    step_rows="$(printf '%s\n' "$out" | sed -n '/^    · Plugins$/,/^    ! Plugins /p')"
    for row in 'checking  plugin inventory cache' \
      'updated  claude plugin feature-crew@feature-crew 6.4.0 → 6.5.0' \
      'installed  copilot plugin sample-plugin@sample-plugin 0.5.3' 'ok  copilot plugin wk' \
      'current  claude plugin swift-lsp@claude-plugins-official 1.0.0'; do
      printf '%s\n' "$step_rows" | grep -Fxq "      $row" || { echo "Missing Plugins step row: $row" >&2; return 1; }
    done
    summary="$(printf '%s\n' "$out" | sed -n '/^==> Plugins$/,/^==> Needs attention$/p')"
    [ "$(printf '%s\n' "$summary" | grep -c 'feature-crew')" -eq 1 ]
    printf '%s\n' "$summary" | grep -Eq '^ +updated +feature-crew +6\.4\.0 → 6\.5\.0 +claude, copilot$'
    # Different results for one plugin stay on separate rows.
    printf '%s\n' "$summary" | grep -Eq '^ +updated +mermaid-tty +1\.4\.4 → 1\.4\.5 +copilot$'
    printf '%s\n' "$summary" | grep -Eq '^ +new +sample-plugin +0\.5\.3 +copilot$'
    printf '%s\n' "$summary" | grep -Eq '^ +ok +wk +copilot$'
    # Up to date counts plugins, not results: mermaid-tty (claude), swift-lsp, twin.
    printf '%s\n' "$summary" | grep -Eq '^ +3 plugins are up to date$'
    if printf '%s\n' "$out" | grep -Fq 'kept your live keys.json'; then
      echo "uu showed a Herdr success as a warning: $out" >&2
      return 1
    fi
    if printf '%s\n' "$summary" | grep -Eq 'swift-lsp|current'; then
      echo "uu listed an unchanged plugin in the bottom summary: $summary" >&2
      return 1
    fi
    printf '%s\n' "$out" | grep -Fq 'Needs attention'
    printf '%s\n' "$out" | grep -Fq 'claude lsp-x plugin update failed'
    printf '%s\n' "$out" | grep -Fq '! Herdr config: commit or discard local edits'
    printf '%s\n' "$out" | grep -Fq 'uu: done 3 warnings'
    # ACTION REQUIRED shows at once; Plugins, then Needs attention, then the result.
    order="$(printf '%s\n' "$out" | grep -o -e 'ACTION REQUIRED' -e '==> Plugins' -e 'Needs attention' -e 'uu: done' | paste -sd'|' -)"
    [ "$order" = 'ACTION REQUIRED|==> Plugins|Needs attention|uu: done' ] || { echo "uu output order: $order" >&2; return 1; }
    printf '%s\n' "$out" | grep -Fq 'ACTION REQUIRED: add the WakaTime key'
    for noise in 'already installed' '+ claude plugin' 'Firefox: skipped' '[2026-' 'Install log:' 'last line before failure'; do
      if printf '%s\n' "$out" | grep -Fq -- "$noise"; then
        echo "uu showed install noise ($noise): $out" >&2
        return 1
      fi
    done
    # Each step leaves a static title followed by its aligned result, even if an
    # alert interrupts it. Compare in order to catch duplicates or stray rows.
    order="$(printf '%s\n' "$out" | grep -E '^    (· |[✔!✘] .* [0-9]+s$)')"
    [ "$order" = "$(printf '    · %s\n    %s %-19s %ss\n' \
      'Homebrew packages' ✔ 'Homebrew packages' 2 'npm CLIs and shell' ✔ 'npm CLIs and shell' 3 \
      'Links and themes' ✔ 'Links and themes' 1 Plugins '!' Plugins 41 \
      'Background services' ✔ 'Background services' 10 'Local hook' ✔ 'Local hook' 1)" ] \
      || { echo "uu step titles/results: $order" >&2; return 1; }
    printf '%s\n' "$out" | grep -Eq '^✘ a plugin step said no$'
    if printf '%s\n' "$out" | grep -Fq -e 'pause' -e 'install tools'; then
      echo "uu showed a pause marker or a hook's look-alike marker: $out" >&2
      return 1
    fi
    if printf '%s\n' "$out" | grep -Eq -e 'Step:|Item:' -e '@10' -e 'hook says hi' -e '^    ✘ '; then
      echo "uu showed a raw step marker or a failure mark: $out" >&2
      return 1
    fi
    order="$(printf '%s\n' "$out" | grep -o -e '==> Install' -e '· Homebrew packages' -e '· Local hook' -e '==> Plugins' | paste -sd'|' -)"
    [ "$order" = '==> Install|· Homebrew packages|· Local hook|==> Plugins' ] || { echo "uu step order: $order" >&2; return 1; }
    # The result comes last.
    printf '%s\n' "$out" | tail -n 2 | head -n 1 | grep -Fq 'uu: done'
    # Without a writable log, routine lines are still hidden.
    out="$(UU_MODE=nolog UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" 2>&1)"
    if printf '%s\n' "$out" | grep -Fq -e 'already installed' -e 'cannot write install log'; then
      echo "uu showed install noise without a log: $out" >&2
      return 1
    fi
    printf '%s\n' "$out" | grep -Fq 'uu: done'
    printf '%s\n' "$out" | grep -Fq 'no install log was written'
    if printf '%s\n' "$out" | grep -Eq '^ +log '; then
      echo "uu named a log that was not written: $out" >&2
      return 1
    fi
    # Check uu's outer style as well as the renderer. The fixture commit subject
    # and warning supply controls that must not reach the user's terminal.
    git -C "$seed" commit -q --allow-empty -m "$(printf 'tty \033]0;untrusted\007subject')"
    git -C "$seed" push -q "$origin" main
    for mode in color NO_COLOR=1 TERM=dumb CI=false; do
      (
        unset CI NO_COLOR
        export TERM=xterm-256color UU_CAPTURE="$capture"
        [ "$mode" = color ] || export "$mode"
        python3 -I -c 'import os, pty, sys; sys.exit(os.waitstatus_to_exitcode(pty.spawn(sys.argv[1:])))' \
          zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" </dev/null
      ) >"$test_root/tty.out"
      python3 -I - "$mode" "$test_root/tty.out" <<'PY'
import re, sys
from pathlib import Path
b = Path(sys.argv[2]).read_bytes().replace(b"\r\n", b"\n")
assert b"uu: done" in b and b"\x07" not in b, b
if sys.argv[1] == "color":
    assert all(s in b for s in (b"\x1b[1m", b"\x1b[3m", b"\x1b[32m", b"tty subject")), b
    assert b"\x1b" not in re.sub(rb"\x1b\[(?:[0-9;]*m|[02]?K)", b"", b), b
else:
    assert b"\r" not in b and b"\x1b" not in b, (sys.argv[1], b)
    assert b"\n      checking  plugin inventory cache\n" in b, (sys.argv[1], b)
PY
    done
    # A failed install.sh makes uu fail and shows only this run's last lines, never
    # an earlier run's log.
    printf 'line from an earlier run\n' >"$test_root/old-install.log"
    if UU_EXIT=3 DOT_CONFIGS_INSTALL_LOG="$test_root/old-install.log" UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" >"$test_root/uu-fail.out" 2>&1; then
      echo "uu succeeded after install.sh failed" >&2
      return 1
    fi
    grep -Fq 'install.sh failed (exit 3)' "$test_root/uu-fail.out"
    grep -Eq "^    ✘ $(printf '%-19s' Plugins) [0-9]+s$" "$test_root/uu-fail.out"
    # The failure tail holds real lines only; markers do not displace log lines.
    if grep -Eq '^(Step: |Item: |$)' "$test_root/uu-fail.out"; then
      echo "uu failure tail shows progress markers or blank lines" >&2
      return 1
    fi
    if UU_MODE=stepfail UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" >"$test_root/uu-stepfail.out" 2>&1; then
      echo "uu succeeded after install.sh failed mid-step" >&2
      return 1
    fi
    grep -Eq "^    ✘ $(printf '%-19s' Plugins) [0-9]+s$" "$test_root/uu-stepfail.out"
    # A short tail still excludes both marker types.
    if grep -Eq '^(Step: |Item: |$)' "$test_root/uu-stepfail.out"; then
      echo "uu failure tail shows progress markers or blank lines" >&2
      return 1
    fi
    grep -Fq "Homebrew formula 'git' is already installed." "$test_root/uu-stepfail.out"
    if grep -Fq 'line from an earlier run' "$test_root/uu-fail.out"; then
      echo "uu replayed an earlier run's log" >&2
      return 1
    fi
    grep -Fq 'last line before failure' "$test_root/uu-fail.out"
    grep -Fq 'tail line 25' "$test_root/uu-fail.out"
    if grep -qx 'tail line 5' "$test_root/uu-fail.out" || [ "$(grep -c 'tail line' "$test_root/uu-fail.out")" -ne 19 ]; then
      echo "uu failure tail is not this run's last 20 lines" >&2
      return 1
    fi
    [ "$(grep -c 'Usage-like line before logging' "$test_root/uu-fail.out")" -eq 1 ]
    if UU_MODE=early UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" >"$test_root/uu-early.out" 2>&1; then
      echo "uu succeeded after an argument error" >&2
      return 1
    fi
    grep -Fq 'install.sh: unknown option: --bogus' "$test_root/uu-early.out"
    grep -Fq 'install.sh failed (exit 2)' "$test_root/uu-early.out"
    if grep -Fq 'full log' "$test_root/uu-early.out"; then
      echo "uu pointed at a log for a run that never logged" >&2
      return 1
    fi
    git -C "$work" update-index --no-assume-unchanged install.sh
    git -C "$work" checkout -q -- install.sh
    # A marker without an epoch times its step by uu's clock at both ends, never
    # by mixing clocks; text that only looks like a marker is not a step.
    printf '%s\n' '[2026-12-04 10:00:00] Install log: x' '[2026-12-04 10:00:00] Step: A @1700000000' \
      '[2026-12-04 10:00:00] Step: B @' '[2026-12-04 10:00:00] Step: C @12x' '[2026-12-04 10:00:00] Step: done @1700000001' >"$test_root/feed2"
    out="$(zsh -f -c 'source "$1"; local B D I R BLUE GREEN YELLOW RED warnings=0 logged=0 logfile=0; local -a tail_lines; _dot_configs_uu_render <"$2"' _ "$custom/uu.zsh" "$test_root/feed2")"
    [ "$out" = "$(printf '    · %s\n    ✔ %-19s 0s\n' A A B B)" ] || { echo "uu step clocks or markers: $out" >&2; return 1; }
    # A step row shows while its step runs, before install.sh says anything else.
    ( printf '[2026-12-04 10:00:00] Install log: x\n[2026-12-04 10:00:00] Step: Plugins @1\n'; sleep 3 ) \
      | zsh -f -c 'source "$1"; local B D I R BLUE GREEN YELLOW RED warnings=0 logged=0 logfile=0; local -a tail_lines; _dot_configs_uu_render' _ "$custom/uu.zsh" >"$test_root/live.out" &
    live_pid=$!
    sleep 1
    grep -Fq '· Plugins' "$test_root/live.out" || { kill "$live_pid" 2>/dev/null; echo "uu buffered the step row" >&2; return 1; }
    wait "$live_pid"
    # Columns line up in the C locale too: the CLI column starts at one offset.
    printf '%s\n' '[2026-12-04 10:00:00] Install log: x' \
      '[2026-12-04 10:00:00] Plugin updated: a@m 1.0 -> 2.0 (claude)' \
      '[2026-12-04 10:00:00] Plugin installed: bb@m 2.0 (copilot)' >"$test_root/feed"
    for loc in C en_US.UTF-8; do
      out="$(LC_ALL=$loc zsh -f -c 'source "$1"; local B D I R BLUE GREEN YELLOW RED warnings=0 logged=0 logfile=0; local -a tail_lines; _dot_configs_uu_render <"$2"' _ "$custom/uu.zsh" "$test_root/feed")"
      # Measure display columns in characters (macOS awk counts bytes).
      [ "$(printf '%s\n' "$out" | python3 -I -c 'import sys; print(len({l.rstrip("\n").rfind(" ") for l in sys.stdin.buffer.read().decode().splitlines() if l.endswith(("claude", "copilot"))}))')" = 1 ] \
        || { echo "uu plugin columns misalign in LC_ALL=$loc: $out" >&2; return 1; }
    done

    # A fork mirror tracks upstream; uu pushes the fast-forward to the fork without forcing.
    local fork fwork
    fork="$test_root/fork.git"
    fwork="$test_root/fwork"
    git clone -q --bare "$origin" "$fork"
    git clone -q "$fork" "$fwork"
    git -C "$fwork" remote add upstream "$origin"
    git -C "$fwork" fetch -q upstream
    git -C "$fwork" branch -q --set-upstream-to=upstream/main main
    printf 'fork-sync\n' >>"$seed/notes.txt"
    git -C "$seed" commit -q -am fork-sync
    git -C "$seed" push -q "$origin" main
    rm -f "$capture"
    out="$(DOT_CONFIGS_DIR="$fwork" UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh")"
    [ "$(git -C "$fwork" rev-parse HEAD)" = "$(git -C "$seed" rev-parse HEAD)" ]
    [ "$(git -C "$fork" rev-parse main)" = "$(git -C "$seed" rev-parse HEAD)" ]
    printf '%s\n' "$out" | grep -Fq 'pushed main to origin'
    [ -f "$capture" ]
    # A diverged fork is never forced: uu warns, still updates the checkout, and installs.
    printf 'fork-only\n' >"$fwork/fork-only.txt"
    git -C "$fwork" add fork-only.txt
    git -C "$fwork" commit -q -m fork-only
    git -C "$fwork" push -q origin main
    git -C "$fwork" reset -q --hard upstream/main
    printf 'after-diverge\n' >>"$seed/notes.txt"
    git -C "$seed" commit -q -am after-diverge
    git -C "$seed" push -q "$origin" main
    local fork_before
    fork_before="$(git -C "$fork" rev-parse main)"
    rm -f "$capture"
    out="$(DOT_CONFIGS_DIR="$fwork" UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" 2>&1)"
    [ "$(git -C "$fwork" rev-parse HEAD)" = "$(git -C "$seed" rev-parse HEAD)" ]
    [ "$(git -C "$fork" rev-parse main)" = "$fork_before" ]
    printf '%s\n' "$out" | grep -Fq 'could not push main to origin'
    printf '%s\n' "$out" | grep -Fq 'rejected'
    [ -f "$capture" ]
    # DOT_CONFIGS_FORK_REMOTE=none turns the push off.
    git -C "$fwork" push -q --force origin upstream/main:main
    printf 'no-push\n' >>"$seed/notes.txt"
    git -C "$seed" commit -q -am no-push
    git -C "$seed" push -q "$origin" main
    fork_before="$(git -C "$fork" rev-parse main)"
    out="$(DOT_CONFIGS_FORK_REMOTE=none DOT_CONFIGS_DIR="$fwork" UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" 2>&1)"
    [ "$(git -C "$fwork" rev-parse HEAD)" = "$(git -C "$seed" rev-parse HEAD)" ]
    [ "$(git -C "$fork" rev-parse main)" = "$fork_before" ]
    if printf '%s\n' "$out" | grep -Fq 'pushed main'; then
      echo "uu pushed with DOT_CONFIGS_FORK_REMOTE=none" >&2
      return 1
    fi
    git -C "$work" pull -q --ff-only

    # uu never runs install.sh from a dirty tree, a detached HEAD, or a branch with no upstream.
    rm -f "$capture"
    printf 'local\n' >>"$work/notes.txt"
    if UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" 2>/dev/null; then
      echo "uu ran from a dirty tree" >&2
      return 1
    fi
    git -C "$work" checkout -q -- notes.txt
    git -C "$work" checkout -q --detach
    if UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" 2>/dev/null; then
      echo "uu ran from a detached HEAD" >&2
      return 1
    fi
    git -C "$work" checkout -q main
    # A local commit plus a new upstream commit cannot fast-forward; uu must not merge.
    printf 'mine\n' >"$work/local.txt"
    git -C "$work" add local.txt
    git -C "$work" commit -q -m mine
    mine="$(git -C "$work" rev-parse HEAD)"
    printf 'four\n' >>"$seed/notes.txt"
    git -C "$seed" commit -q -am fourth
    git -C "$seed" push -q "$origin" main
    if UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" >/dev/null 2>&1; then
      echo "uu ran after the branch diverged" >&2
      return 1
    fi
    # Nothing merged: HEAD is still the local commit.
    [ "$(git -C "$work" rev-parse HEAD)" = "$mine" ]
    git -C "$work" branch -q --unset-upstream
    if UU_CAPTURE="$capture" zsh -f -c 'source "$1"; uu' _ "$custom/uu.zsh" 2>/dev/null; then
      echo "uu ran without an upstream" >&2
      return 1
    fi
    [ ! -e "$capture" ]

    # Homebrew add-ons load from HOMEBREW_PREFIX, so an Intel /usr/local prefix works too.
    fake_brew="$test_root/brew"
    mkdir -p "$fake_brew/bin" "$fake_brew/etc/profile.d" \
      "$fake_brew/opt/zsh-fast-syntax-highlighting/share/zsh-fast-syntax-highlighting"
    printf '#!/bin/sh\n' >"$fake_brew/bin/brew"
    chmod +x "$fake_brew/bin/brew"
    printf 'typeset -g CHECK_AUTOJUMP=1\n' >"$fake_brew/etc/profile.d/autojump.sh"
    printf 'typeset -g CHECK_FSH=1\n' \
      >"$fake_brew/opt/zsh-fast-syntax-highlighting/share/zsh-fast-syntax-highlighting/fast-syntax-highlighting.plugin.zsh"
    HOME="$test_root/home" HOMEBREW_PREFIX="$fake_brew" zsh -f -c '
      source config/zsh/custom.zsh
      [[ "$CHECK_AUTOJUMP" = 1 && "$CHECK_FSH" = 1 && -z "${_dot_configs_brew_prefix+x}" ]]
    '

    # Old Feature-Crew script files go only after Claude Code lists the plugin enabled.
    fake_bin="$test_root/bin"
    test_home="$test_root/fc-home"
    claude_dir="$test_home/.claude"
    mkdir -p "$fake_bin" "$claude_dir/agents" "$claude_dir/skills/fc-review" \
      "$claude_dir/skills/update-settings" "$claude_dir/skills/fc-mine"
    printf '#!/bin/sh\nprintf "%%s\\n" "$CHECK_PLUGINS"\n' >"$fake_bin/claude"
    chmod +x "$fake_bin/claude"
    : >"$claude_dir/agents/fc-pm.md"
    : >"$claude_dir/agents/my-agent.md"
    : >"$claude_dir/feature-crew.sha256"
    (
      export HOME="$test_home" PATH="$fake_bin:$PATH"
      DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
      CHECK_PLUGINS='[{"id":"feature-crew@feature-crew","enabled":false}]' cleanup_legacy_feature_crew >/dev/null
      [ -e "$claude_dir/agents/fc-pm.md" ]
      [ -d "$claude_dir/skills/fc-review" ]
      CHECK_PLUGINS='[{"id":"feature-crew@feature-crew","enabled":true}]' cleanup_legacy_feature_crew >/dev/null
      [ ! -e "$claude_dir/agents/fc-pm.md" ]
      [ ! -e "$claude_dir/skills/fc-review" ]
      [ ! -e "$claude_dir/feature-crew.sha256" ]
      [ -e "$claude_dir/agents/my-agent.md" ]
      [ -d "$claude_dir/skills/update-settings" ]
      [ -d "$claude_dir/skills/fc-mine" ]

      # A linked skills folder belongs to someone else: leave it alone.
      mkdir -p "$test_root/shared-skills/fc-debug"
      rm -rf "$claude_dir/skills"
      ln -s "$test_root/shared-skills" "$claude_dir/skills"
      CHECK_PLUGINS='[{"id":"feature-crew@feature-crew","enabled":true}]' cleanup_legacy_feature_crew >/dev/null
      [ -d "$test_root/shared-skills/fc-debug" ]
    )

    # Each CLI on PATH adds a missing marketplace and plugin, and updates listed ones.
    plugin_bin="$test_root/plugin-bin"
    plugin_log="$test_root/plugin.log"
    mkdir -p "$plugin_bin"
    for cli in claude copilot; do
      cat >"$plugin_bin/$cli" <<EOF
#!/bin/sh
[ "\$*" = "\${CHECK_FAIL:-}" ] && exit 1
case "\$*" in
  "plugin marketplace list --json") printf '%s\n' "\$CHECK_MARKETPLACES" ;;
  "plugin list --json") printf '%s\n' "\$CHECK_PLUGINS" ;;
  *) printf '$cli %s\n' "\$*" >>"$plugin_log" ;;
esac
EOF
      chmod +x "$plugin_bin/$cli"
    done
    plugin_bin_nojq="$test_root/plugin-bin-nojq"
    mkdir -p "$plugin_bin_nojq"
    cp "$plugin_bin/claude" "$plugin_bin/copilot" "$plugin_bin_nojq/"
    ln -s "$(command -v jq)" "$plugin_bin/jq"
    (
      # Only the fakes and system tools: a real claude or copilot must never run here.
      export PATH="$plugin_bin:/usr/bin:/bin"
      DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
      CHECK_MARKETPLACES='[]' CHECK_PLUGINS='[]' \
        ensure_cli_plugin sample-plugin D0n9X1n/sample-plugin >/dev/null
      [ "$(cat "$plugin_log")" = "claude plugin marketplace add D0n9X1n/sample-plugin
claude plugin install sample-plugin@sample-plugin --scope user
copilot plugin marketplace add D0n9X1n/sample-plugin
copilot plugin install sample-plugin@sample-plugin" ]
      : >"$plugin_log"
      CHECK_MARKETPLACES='[{"name":"sample-plugin"}]' \
        CHECK_PLUGINS='[{"id":"sample-plugin@sample-plugin","name":"sample-plugin","marketplace":"sample-plugin","enabled":true,"scope":"user"}]' \
        ensure_cli_plugin sample-plugin D0n9X1n/sample-plugin >/dev/null
      [ "$(cat "$plugin_log")" = "claude plugin marketplace update sample-plugin
claude plugin update sample-plugin@sample-plugin --scope user
copilot plugin marketplace update sample-plugin
copilot plugin update sample-plugin@sample-plugin" ]

      # Claude touches only the user copy: a project or local copy alone means
      # the user copy is still missing.
      : >"$plugin_log"
      CHECK_MARKETPLACES='[{"name":"sample-plugin"}]' \
        CHECK_PLUGINS='[{"id":"sample-plugin@sample-plugin","name":"sample-plugin","marketplace":"sample-plugin","enabled":true,"scope":"local"}]' \
        ensure_cli_plugin sample-plugin D0n9X1n/sample-plugin >/dev/null
      [ "$(sed -n 2p "$plugin_log")" = "claude plugin install sample-plugin@sample-plugin --scope user" ]

      # A failed marketplace refresh still updates the plugin; a failed install
      # only warns and the next CLI still runs.
      : >"$plugin_log"
      CHECK_FAIL='plugin marketplace update sample-plugin' CHECK_MARKETPLACES='[{"name":"sample-plugin"}]' \
        CHECK_PLUGINS='[{"id":"sample-plugin@sample-plugin","name":"sample-plugin","marketplace":"sample-plugin","enabled":true,"scope":"user"}]' \
        ensure_cli_plugin sample-plugin D0n9X1n/sample-plugin >/dev/null
      [ "$(head -1 "$plugin_log")" = "claude plugin update sample-plugin@sample-plugin --scope user" ]
      : >"$plugin_log"
      CHECK_FAIL='plugin install sample-plugin@sample-plugin --scope user' CHECK_MARKETPLACES='[{"name":"sample-plugin"}]' \
        CHECK_PLUGINS='[]' ensure_cli_plugin sample-plugin D0n9X1n/sample-plugin >/dev/null
      [ "$(tail -1 "$plugin_log")" = "copilot plugin install sample-plugin@sample-plugin" ]

      # mermaid-tty is Claude-only: install the user copy with the default theme,
      # and update only a user copy.
      : >"$plugin_log"
      CHECK_MARKETPLACES='[]' CHECK_PLUGINS='[{"id":"mermaid-tty@mermaid-tty","enabled":true,"scope":"local"}]' \
        ensure_mermaid_tty_plugin >/dev/null
      [ "$(sed -n 1,2p "$plugin_log")" = "claude plugin marketplace add D0n9X1n/mermaid-tty
claude plugin install mermaid-tty@mermaid-tty --scope user --config theme=default" ]
      : >"$plugin_log"
      CHECK_MARKETPLACES='[{"name":"mermaid-tty"}]' \
        CHECK_PLUGINS='[{"id":"mermaid-tty@mermaid-tty","enabled":true,"scope":"user"}]' \
        ensure_mermaid_tty_plugin >/dev/null
      [ "$(sed -n 1,2p "$plugin_log")" = "claude plugin marketplace update mermaid-tty
claude plugin update mermaid-tty@mermaid-tty --scope user" ]
      ! grep -q copilot "$plugin_log"

      # A failed plugin update only warns; the next CLI still runs.
      : >"$plugin_log"
      CHECK_FAIL='plugin update sample-plugin@sample-plugin --scope user' CHECK_MARKETPLACES='[{"name":"sample-plugin"}]' \
        CHECK_PLUGINS='[{"id":"sample-plugin@sample-plugin","name":"sample-plugin","marketplace":"sample-plugin","enabled":true,"scope":"user"}]' \
        ensure_cli_plugin sample-plugin D0n9X1n/sample-plugin >/dev/null
      [ "$(tail -1 "$plugin_log")" = "copilot plugin update sample-plugin@sample-plugin" ]

      # A failed marketplace add skips that CLI's install and only warns.
      : >"$plugin_log"
      CHECK_FAIL='plugin marketplace add D0n9X1n/sample-plugin' CHECK_MARKETPLACES='[]' CHECK_PLUGINS='[]' \
        ensure_cli_plugin sample-plugin D0n9X1n/sample-plugin >/dev/null
      [ ! -s "$plugin_log" ]

      # Without jq the step says so and returns 0.
      [ "$(PATH="$plugin_bin_nojq" ensure_cli_plugin sample-plugin D0n9X1n/sample-plugin)" \
        = "sample-plugin plugin: jq not found — skipping plugin setup" ]

      # A missing CLI is skipped; the other one still gets the plugin.
      : >"$plugin_log"
      rm "$plugin_bin/claude"
      hash -r
      CHECK_MARKETPLACES='[]' CHECK_PLUGINS='[]' \
        ensure_cli_plugin feature-crew D0n9X1n/feature-crew >/dev/null
      [ "$(cat "$plugin_log")" = "copilot plugin marketplace add D0n9X1n/feature-crew
copilot plugin install feature-crew@feature-crew" ]
    )
    # uu runs install.sh, which refreshes every Claude marketplace and updates each
    # enabled user plugin; disabled and project or local plugins are left alone.
    (
      export PATH="$plugin_bin:/usr/bin:/bin"
      DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
      : >"$plugin_log"
      cp "$plugin_bin/copilot" "$plugin_bin/claude"
      sed -i.bak 's/copilot %s/claude %s/' "$plugin_bin/claude"
      rm -f "$plugin_bin/claude.bak"
      hash -r
      CHECK_PLUGINS='[{"id":"swift-lsp@claude-plugins-official","enabled":true,"scope":"user"},
        {"id":"claude-code-wakatime@wakatime","enabled":true,"scope":"user"},
        {"id":"off@claude-plugins-official","enabled":false,"scope":"user"},
        {"id":"mine@team","enabled":true,"scope":"project"},
        {"id":"cc-plugin-privacy@builtin","enabled":true,"scope":"user"}]' \
        update_claude_plugins >/dev/null
      [ "$(cat "$plugin_log")" = "claude plugin marketplace update
claude plugin update swift-lsp@claude-plugins-official --scope user
claude plugin update claude-code-wakatime@wakatime --scope user" ]
      set -euo pipefail
      : >"$plugin_log"
      CHECK_FAIL='plugin list --json' update_claude_plugins >/dev/null
      [ "$(cat "$plugin_log")" = "claude plugin marketplace update" ]

      # A separate install: don't carry the preceding fixture's successful
      # Claude commands into the failure/retry cases.
      plugin_ok=""
      : >"$plugin_log"
      CHECK_FAIL='plugin update swift-lsp@claude-plugins-official --scope user' \
        CHECK_PLUGINS='[{"id":"swift-lsp@claude-plugins-official","enabled":true,"scope":"user"},
          {"id":"claude-code-wakatime@wakatime","enabled":true,"scope":"user"}]' \
        update_claude_plugins >/dev/null
      [ "$(cat "$plugin_log")" = "claude plugin marketplace update
claude plugin update claude-code-wakatime@wakatime --scope user" ]
      : >"$plugin_log"
      CHECK_FAIL='plugin marketplace update' CHECK_PLUGINS='[{"id":"swift-lsp@claude-plugins-official","enabled":true,"scope":"user"}]' \
        update_claude_plugins >/dev/null
      [ "$(cat "$plugin_log")" = "claude plugin update swift-lsp@claude-plugins-official --scope user" ]

      # Each successful plugin command yields one result line from the before and
      # after versions; a failed one and @builtin plugins yield none.
      plugin_ok=""
      export CHECK_FAIL='plugin update lsp-x@claude-plugins-official --scope user'
      plugin_cmd claude plugin update feature-crew@feature-crew --scope user >/dev/null
      plugin_cmd claude plugin update swift-lsp@claude-plugins-official --scope user >/dev/null
      plugin_cmd claude plugin update feature-crew@feature-crew --scope user >/dev/null
      plugin_cmd claude plugin install sample-plugin@sample-plugin --scope user >/dev/null
      plugin_cmd copilot plugin install wakatime/copilot-cli-wakatime >/dev/null
      plugin_cmd claude plugin update lsp-x@claude-plugins-official --scope user >/dev/null || true
      unset CHECK_FAIL
      before="$(CHECK_PLUGINS='[{"id":"feature-crew@feature-crew","version":"6.4.0","scope":"user"},
        {"id":"swift-lsp@claude-plugins-official","version":"1.0.0","scope":"user"},
        {"id":"lsp-x@claude-plugins-official","version":"2.0.0","scope":"user"},
        {"id":"cc-plugin-privacy@builtin","version":"1.0.0","scope":"user"}]' plugin_versions claude)"
      after="$(CHECK_PLUGINS='[{"id":"feature-crew@feature-crew","version":"6.5.0","scope":"user"},
        {"id":"swift-lsp@claude-plugins-official","version":"1.0.0","scope":"user"},
        {"id":"sample-plugin@sample-plugin","version":"0.5.3","scope":"user"},
        {"id":"lsp-x@claude-plugins-official","version":"2.0.0","scope":"user"},
        {"id":"cc-plugin-privacy@builtin","version":"1.0.0","scope":"user"}]' plugin_versions claude)"
      after="$after
$(CHECK_PLUGINS='[{"name":"copilot-cli-wakatime","version":"1.0.1","source":"installed","marketplace":""},
        {"name":"computer-use","version":"0.1.0","source":"builtin","marketplace":""}]' plugin_versions copilot)"
      [ "$(report_plugins "$before" "$after")" = "Plugin updated: feature-crew@feature-crew 6.4.0 -> 6.5.0 (claude)
Plugin current: swift-lsp@claude-plugins-official 1.0.0 (claude)
Plugin installed: sample-plugin@sample-plugin 0.5.3 (claude)
Plugin installed: copilot-cli-wakatime 1.0.1 (copilot)" ]

      # The inventory keeps user plugins with a version; built-ins are dropped.
      [ "$(CHECK_PLUGINS='[{"id":"a@m","version":"1","scope":"user"},
        {"id":"p@m","version":"1","scope":"project"},
        {"id":"x@builtin","version":"1","scope":"user"},
        {"id":"nov@m","scope":"user"}]' plugin_versions claude)" = "$(printf 'claude\ta@m\t1\nclaude\tnov@m\t?')" ]
      [ "$(CHECK_PLUGINS='[{"name":"fc","version":"2","source":"installed","marketplace":"fc"},
        {"name":"wk","version":"3","source":"installed","marketplace":""},
        {"name":"nv","source":"installed","marketplace":""},
        {"name":"cu","version":"4","source":"builtin","marketplace":""}]' plugin_versions copilot)" \
        = "$(printf 'copilot\tfc@fc\t2\ncopilot\twk\t3\ncopilot\tnv\t?')" ]
      # An empty or non-list answer is a failed list.
      [ "$(CHECK_PLUGINS='' plugin_versions claude)" = "$(printf 'claude\t!')" ]
      [ "$(CHECK_PLUGINS='{}' plugin_versions copilot)" = "$(printf 'copilot\t!')" ]
      # More than one JSON document is not one list, even when the last is a list.
      [ "$(CHECK_PLUGINS='{"error":"x"}
[]' plugin_versions claude)" = "$(printf 'claude\t!')" ]
      # A failed list makes no version claim for that CLI.
      [ "$(CHECK_FAIL='plugin list --json' plugin_versions claude)" = "$(printf 'claude\t!')" ]
      plugin_ok="$(printf 'claude\tp@m')"$'\n'
      [ "$(report_plugins "$(printf 'claude\t!')" "$(printf 'claude\tp@m\t1.0')")" = "Plugin ok: p@m (claude)" ]
      [ "$(report_plugins "$(printf 'claude\tp@m\t1.0')" "$(printf 'claude\t!')")" = "Plugin ok: p@m (claude)" ]
      [ "$(report_plugins "$(printf 'claude\tp@m\t?')" "$(printf 'claude\tp@m\t2')")" = "Plugin ok: p@m (claude)" ]
      # An empty list (or only built-ins) is "no plugins": a first install says installed.
      before="$(CHECK_PLUGINS='[]' plugin_versions claude)"
      [ -z "$before" ]
      [ -z "$(CHECK_PLUGINS='[{"id":"x@builtin","version":"1","scope":"user"}]' plugin_versions claude)" ]
      [ -z "$(CHECK_PLUGINS='[{"name":"cu","version":"1","source":"builtin","marketplace":""}]' plugin_versions copilot)" ]
      [ "$(report_plugins "$before" "$(printf 'claude\tp@m\t2')")" = "Plugin installed: p@m 2 (claude)" ]
      # An empty version string is "?" too.
      [ "$(CHECK_PLUGINS='[{"id":"e@m","version":"","scope":"user"}]' plugin_versions claude)" = "$(printf 'claude\te@m\t?')" ]
    )
  )
}

# install.sh names its steps for uu in run order, after the WakaTime key check,
# so a key prompt never meets an open step row.
run_install_steps_smoke() {
  local main got
  # The main sequence follows the library-only return.
  main="$(awk 'index($0, "if [ \"${DOT_CONFIGS_INSTALL_LIB_ONLY:-0}\" = \"1\" ]; then") == 1 { n++ } n == 1' install.sh)"
  got="$(printf '%s\n' "$main" | grep -Eo 'install_step ("[^"]+"|[a-z]+)|ensure_wakatime_cfg_api_key' | sed 's/install_step //; s/"//g' | paste -sd'|' -)"
  [ "$got" = 'Homebrew packages|npm CLIs and shell|Lightpanda browser|Links and themes|pause|ensure_wakatime_cfg_api_key|Plugins|Background services|Local hook|done' ] \
    || { echo "install.sh step order: $got" >&2; return 1; }
  (
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    # Exact bytes: a leading and a trailing newline around the marker.
    install_step Plugins | od -An -c | tr -d ' \n' | grep -Eq '^\\nStep:Plugins@[0-9]{9,}\\n$'
    # The Plugins step only reads the key the WakaTime step asked for once.
    prompt_wakatime_api_key() { echo asked >>"$PROMPTS"; return 1; }
    PROMPTS="$(mktemp)"
    ensure_wakatime_cfg_api_key /nonexistent/wakatime.cfg >/dev/null || true
    WAKATIME_NO_PROMPT=1 ensure_wakatime_cfg_api_key /nonexistent/wakatime.cfg >/dev/null || true
    [ "$(wc -l <"$PROMPTS" | tr -d ' ')" = 1 ]
    rm -f "$PROMPTS"
  )
  # Real /dev/tty prompts must own the screen while the user is thinking. Test
  # cask install, WakaTime retry and Local hook, then the fail-closed barriers.
  python3 -I - "$PWD" <<'PY'
import os, pty, re, select, shutil, subprocess, sys, tempfile, time

repo = sys.argv[1]
tmp = tempfile.mkdtemp()
try:
    work = os.path.join(tmp, "work")
    bare = os.path.join(tmp, "origin.git")
    log_path = os.path.join(tmp, "install.log")
    harness = os.path.join(tmp, "run.zsh")
    os.makedirs(os.path.join(work, "local"), exist_ok=True)
    subprocess.run(["git", "init", "-q", "-b", "main", work], check=True)
    subprocess.run(["git", "init", "-q", "--bare", "-b", "main", bare], check=True)

    inst = os.path.join(work, "install.sh")
    with open(inst, "w", encoding="utf-8") as f:
        f.write(
            "#!/bin/bash\n"
            "set -euo pipefail\n"
            f'DOT_CONFIGS_INSTALL_LOG="${{DOT_CONFIGS_INSTALL_LOG:-{log_path}}}"\n'
            f'DOT_CONFIGS_INSTALL_LIB_ONLY=1 source "{repo}/install.sh"\n'
            "setup_logging\n"
            'if [ "${CHECK_CASK:-0}" = 1 ]; then\n'
            '  install_step "Homebrew packages"\n'
            '  echo "Item: installing | brew cask demo"\n'
            '  if uu_sync brew-tty; then\n'
            '    echo "cask install output after sync"\n'
            '    printf "Password: " >/dev/tty\n'
            '    IFS= read -rs answer </dev/tty; printf "\\n" >/dev/tty\n'
            '    echo "Item: installed | brew cask demo"\n'
            '  fi\n'
            'fi\n'
            'install_step "Links and themes"\n'
            'for i in $(seq 1 40); do echo "noise $i"; done\n'
            "install_step pause\n"
            'echo "Item: checking | paused look-alike"\n'
            'key="$(prompt_wakatime_api_key || true)"\n'
            'echo "captured_len=${#key}"\n'
            'install_step "Plugins"\n'
            'install_step "Local hook"\n'
            f'local_root="{work}/local"\n'
            'if uu_sync local-hook; then\n'
            '  run_local_install_hook\n'
            'else\n'
            '  echo "Warning: local install hook skipped: terminal sync did not complete; rerun ./install.sh directly" >&2\n'
            'fi\n'
            'install_step "done"\n'
        )
    os.chmod(inst, 0o755)

    hook = os.path.join(work, "local", "install.sh")
    with open(hook, "w", encoding="utf-8") as f:
        f.write(
            "#!/bin/bash\n"
            "echo 'hook output after sync'\n"
            "echo 'Item: checking | hook look-alike'\n"
            "printf 'Hook confirm: ' >/dev/tty\n"
            "IFS= read -r ans </dev/tty\n"
            'printf \'hook_env=%s:%s\\n\' "${DOT_CONFIGS_UU_SYNC_FD:-unset}" "${DOT_CONFIGS_UU_SYNC_TOKEN:-unset}"\n'
        )
    os.chmod(hook, 0o755)

    git_env = dict(
        os.environ,
        GIT_CONFIG_GLOBAL="/dev/null",
        GIT_CONFIG_NOSYSTEM="1",
        GIT_AUTHOR_NAME="check",
        GIT_AUTHOR_EMAIL="check@example.com",
        GIT_COMMITTER_NAME="check",
        GIT_COMMITTER_EMAIL="check@example.com",
    )
    subprocess.run(["git", "-C", work, "add", "install.sh"], check=True, env=git_env)
    subprocess.run(["git", "-C", work, "commit", "-q", "-m", "init"], check=True, env=git_env)
    subprocess.run(["git", "-C", work, "remote", "add", "origin", bare], check=True, env=git_env)
    subprocess.run(["git", "-C", work, "push", "-q", "-u", "origin", "main"], check=True, env=git_env)

    with open(harness, "w", encoding="utf-8") as f:
        f.write(
            f'source "{repo}/config/zsh/uu.zsh"\n'
            'unset CI NO_COLOR; export TERM=xterm-256color COLUMNS=80 CHECK_CASK=1\n'
            f'DOT_CONFIGS_DIR="{work}" DOT_CONFIGS_INSTALL_LOG="{log_path}" uu\n'
        )

    pid, fd = pty.fork()
    if pid == 0:
        os.execvp("zsh", ["zsh", "-f", harness])

    buf = b""
    # Hold the reply while the producer is silent for several ticks. The actual
    # WakaTime prompt includes SGR; strip only that for matching (not redraws).
    prompts = [(b"Password:", b"p"), (b"WakaTime API key:", b"k1"),
               (b"WakaTime API key again:", b"k2"), (b"WakaTime API key:", b"k2"),
               (b"WakaTime API key again:", b"k2"), (b"Hook confirm:", b"y")]
    snapshots = []
    start = 0
    answer_at = None
    status = None
    deadline = time.time() + 25
    while time.time() < deadline:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            buf += chunk
        else:
            wpid, st = os.waitpid(pid, os.WNOHANG)
            if wpid != 0:
                status = st
                break
        if len(snapshots) < len(prompts):
            prompt, reply = prompts[len(snapshots)]
            if prompt in buf[start:]:
                if answer_at is None:
                    answer_at = time.monotonic() + 1.1
                elif time.monotonic() >= answer_at:
                    snapshots.append(re.sub(rb"\x1b\[[0-9;]*m", b"", buf).decode())
                    os.write(fd, reply + b"\n")
                    start = len(buf)
                    answer_at = None
    else:
        os.kill(pid, 9)
        _, status = os.waitpid(pid, 0)
        raise SystemExit(f"uu PTY sync test timed out: {buf!r}")

    if status is None:
        _, status = os.waitpid(pid, 0)
    try:
        os.close(fd)
    except OSError:
        pass

    rc = os.waitstatus_to_exitcode(status)
    assert rc == 0, f"uu exited {rc}: {buf!r}"
    assert len(snapshots) == len(prompts), f"missing terminal prompt: {buf!r}"
    for (prompt, _), snapshot in zip(prompts, snapshots):
        # Start on an empty row; no erase or redraw after the prompt while the
        # user is waiting. The WakaTime helper itself colors its prompt.
        assert snapshot.rsplit(prompt.decode(), 1)[1] == " ", snapshot
        assert re.sub(r"\x1b\[[02]?K", "", snapshot).splitlines()[-1] == prompt.decode() + " ", snapshot
    before_password, before_key1, _, before_key2, _, before_hook = snapshots
    assert "    · Homebrew packages\r\n" in before_password, before_password
    assert re.search(r"\d+s +[^\r\n]*installing +brew cask demo", before_password), before_password
    assert "      installed  brew cask demo\r\n" in before_key1, before_key1
    closed = re.search(rf"    ✔ {'Links and themes':19} \d+s\r\n", before_key1)
    assert closed, before_key1
    assert "\r" not in before_key1[closed.end():].replace("\r\n", "\n"), before_key1
    assert "ACTION REQUIRED: WakaTime API key missing." in before_key1, before_key1
    assert "ACTION REQUIRED: WakaTime API key entries did not match; try again." in before_key2, before_key2
    assert before_hook.endswith("    · Local hook\r\nHook confirm: "), before_hook
    assert b"look-alike" not in buf, buf
    log_text = open(log_path, encoding="utf-8").read()
    assert "hook_env=unset:unset" in log_text, log_text
    assert "captured_len=2" in log_text, log_text

    # Fail-closed timeout: when the renderer never acks, uu_sync returns 1 and
    # neither WakaTime nor Local hook prompts out of order on /dev/tty.
    timeout_harness = os.path.join(tmp, "timeout.zsh")
    timeout_log = os.path.join(tmp, "timeout.log")
    with open(timeout_harness, "w", encoding="utf-8") as f:
        f.write(
            f'source "{repo}/config/zsh/uu.zsh"\n'
            '_dot_configs_uu_render() { while IFS= read -r _l || [[ -n "$_l" ]]; do print -r -- "$_l"; done; }\n'
            f'DOT_CONFIGS_DIR="{work}" DOT_CONFIGS_INSTALL_LOG="{timeout_log}" '
            'DOT_CONFIGS_UU_SYNC_TIMEOUT=1 NO_COLOR=1 uu\n'
        )
    pid, fd = pty.fork()
    if pid == 0:
        os.execvp("zsh", ["zsh", "-f", timeout_harness])
    tbuf = b""
    tstatus = None
    tdeadline = time.time() + 15
    while time.time() < tdeadline:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            tbuf += chunk
        else:
            wpid, st = os.waitpid(pid, os.WNOHANG)
            if wpid != 0:
                tstatus = st
                break
    else:
        os.kill(pid, 9)
        _, tstatus = os.waitpid(pid, 0)
        raise SystemExit("uu PTY timeout test hung")
    if tstatus is None:
        _, tstatus = os.waitpid(pid, 0)
    try:
        os.close(fd)
    except OSError:
        pass
    tout = tbuf.decode("utf-8", "replace")
    assert "WakaTime API key:" not in tout, f"prompted despite sync timeout: {tout!r}"
    assert "Hook confirm:" not in tout, f"ran hook despite sync timeout: {tout!r}"
    assert "WakaTime API key prompt skipped: terminal sync did not complete." in tout, tout
    assert "Warning: local install hook skipped: terminal sync did not complete" in tout, tout

    # Fail-closed when mkfifo fails: rendered path still suppresses /dev/tty prompts.
    bad_bin = os.path.join(tmp, "bad-bin")
    os.makedirs(bad_bin, exist_ok=True)
    bad_mkfifo = os.path.join(bad_bin, "mkfifo")
    with open(bad_mkfifo, "w", encoding="utf-8") as f:
        f.write("#!/bin/sh\nexit 1\n")
    os.chmod(bad_mkfifo, 0o755)
    mkfifo_harness = os.path.join(tmp, "mkfifo-fail.zsh")
    mkfifo_log = os.path.join(tmp, "mkfifo-fail.log")
    with open(mkfifo_harness, "w", encoding="utf-8") as f:
        f.write(
            f'export PATH="{bad_bin}:$PATH"\n'
            f'source "{repo}/config/zsh/uu.zsh"\n'
            'functions[_orig_render]=$functions[_dot_configs_uu_render]\n'
            '_dot_configs_uu_render() { sleep 1; _orig_render; }\n'
            f'DOT_CONFIGS_DIR="{work}" DOT_CONFIGS_INSTALL_LOG="{mkfifo_log}" NO_COLOR=1 uu\n'
        )
    pid, fd = pty.fork()
    if pid == 0:
        os.execvp("zsh", ["zsh", "-f", mkfifo_harness])
    mbuf = b""
    mstatus = None
    mdeadline = time.time() + 15
    while time.time() < mdeadline:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            mbuf += chunk
        else:
            wpid, st = os.waitpid(pid, os.WNOHANG)
            if wpid != 0:
                mstatus = st
                break
    else:
        os.kill(pid, 9)
        _, mstatus = os.waitpid(pid, 0)
        raise SystemExit("uu mkfifo-fail test hung")
    if mstatus is None:
        _, mstatus = os.waitpid(pid, 0)
    try:
        os.close(fd)
    except OSError:
        pass
    mout = mbuf.decode("utf-8", "replace")
    assert "WakaTime API key:" not in mout, f"prompted despite mkfifo failure: {mout!r}"
    assert "Hook confirm:" not in mout, f"ran hook despite mkfifo failure: {mout!r}"
    assert "WakaTime API key prompt skipped: terminal sync did not complete." in mout, mout
    assert "local install hook skipped: terminal sync did not complete" in mout, mout

    # Immediate EOF on early renderer return through real uu pipeline:
    # uu closes sync_w when _dot_configs_uu_render returns so install.sh does
    # not wait out DOT_CONFIGS_UU_SYNC_TIMEOUT=10.
    early_harness = os.path.join(tmp, "early-exit.zsh")
    early_log = os.path.join(tmp, "early-exit.log")
    with open(early_harness, "w", encoding="utf-8") as f:
        f.write(
            f'source "{repo}/config/zsh/uu.zsh"\n'
            '_dot_configs_uu_render() { local l; while IFS= read -r l; do [[ "$l" == *"Step: sync "* ]] && return 0; done; }\n'
            f'DOT_CONFIGS_DIR="{work}" DOT_CONFIGS_INSTALL_LOG="{early_log}" '
            'DOT_CONFIGS_UU_SYNC_TIMEOUT=10 NO_COLOR=1 uu\n'
        )
    t0 = time.time()
    pid, fd = pty.fork()
    if pid == 0:
        os.execvp("zsh", ["zsh", "-f", early_harness])
    ebuf = b""
    estatus = None
    edeadline = time.time() + 15
    while time.time() < edeadline:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            ebuf += chunk
        else:
            wpid, st = os.waitpid(pid, os.WNOHANG)
            if wpid != 0:
                estatus = st
                break
    else:
        os.kill(pid, 9)
        _, estatus = os.waitpid(pid, 0)
        raise SystemExit("uu early-exit EOF test hung")
    if estatus is None:
        _, estatus = os.waitpid(pid, 0)
    try:
        os.close(fd)
    except OSError:
        pass
    dt = time.time() - t0
    assert dt < 4, f"uu waited {dt:.2f}s instead of closing sync_w on renderer exit"
    early_text = open(early_log, encoding="utf-8").read()
    assert "WakaTime API key:" not in ebuf.decode("utf-8", "replace"), ebuf
    assert "WakaTime API key prompt skipped: terminal sync did not complete." in early_text, early_text

    # Leading-zero timeout (e.g. 08) must not trigger Bash 3.2 octal errors
    # under set -euo pipefail.
    r_fd, w_fd = os.pipe()
    os.set_inheritable(r_fd, True)
    os.close(w_fd)
    t0 = time.time()
    eof_res = subprocess.run(
        [
            "/bin/bash",
            "-c",
            f'set -euo pipefail; DOT_CONFIGS_INSTALL_LIB_ONLY=1 source "{repo}/install.sh"; '
            f'if DOT_CONFIGS_UU_RENDER=1 DOT_CONFIGS_UU_SYNC_FD={r_fd} DOT_CONFIGS_UU_SYNC_TOKEN=tok '
            'DOT_CONFIGS_UU_SYNC_TIMEOUT=08 uu_sync local-hook; then echo unexpected; else echo branch_ok; fi; '
            'echo reached_done',
        ],
        pass_fds=(r_fd,),
        capture_output=True,
        text=True,
        timeout=10,
    )
    os.close(r_fd)
    assert eof_res.returncode == 0, eof_res
    assert "branch_ok" in eof_res.stdout and "reached_done" in eof_res.stdout, eof_res.stdout
    assert time.time() - t0 < 5, "uu_sync did not exit promptly on EOF"
finally:
    shutil.rmtree(tmp, ignore_errors=True)
PY
  echo "install.sh steps ok: named in order with PTY sync before prompts"
}

# A fork or private overlay validates its local/manifest.tsv here and may add
# its own checks in local/check.sh. Upstream has no overlay, so this is a no-op.
run_local_checks() {
  (
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    validate_local_overlay
    if [ -f "$local_root/check.sh" ]; then
      echo "local checks: $local_root/check.sh"
      DOT_CONFIGS_LOCAL="$local_root" bash "$local_root/check.sh"
    fi
  )
}

run_local_overlay_smoke() {
  (
    local test_root overlay home custom out origin seed work
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    overlay="$test_root/overlay"
    home="$test_root/home"
    custom="$home/.oh-my-zsh/custom"
    mkdir -p "$overlay/zsh" "$overlay/config" "$custom"
    printf 'alias hi=echo\n' >"$overlay/zsh/aliases.zsh"
    printf 'x\n' >"$overlay/config/tool.conf"
    printf '# type\tsource\tdestination\nlink\tconfig/tool.conf\t.config/tool/tool.conf' >"$overlay/manifest.tsv"
    printf 'echo fork-check-ran\n' >"$overlay/check.sh"

    export HOME="$home" DOT_CONFIGS_LOCAL="$overlay"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh

    # A valid overlay links its rows and zsh files; a rerun changes nothing.
    validate_local_overlay
    link_local_overlay >/dev/null
    link_local_overlay >/dev/null
    [ "$(readlink "$home/.config/tool/tool.conf")" = "$overlay/config/tool.conf" ]
    [ "$(readlink "$custom/zzz-local-aliases.zsh")" = "$overlay/zsh/aliases.zsh" ]
    [ -z "$(find "$home" -name '*.bak.*' -print)" ]

    # oh-my-zsh loads zzz-local-* after every upstream helper.
    : >"$custom/zz-tmux.zsh"
    [ "$(zsh -f -c 'files=("$1"/*.zsh); print -r -- "${files[-1]:t}"' _ "$custom")" = "zzz-local-aliases.zsh" ]

    # Rows that are unsafe, clash with upstream, or use reserved names fail.
    for row in \
      $'merge\tconfig/tool.conf\t.config/tool/x.json' \
      $'link\t../escape\t.config/x' \
      $'link\t/etc/hosts\t.config/x' \
      $'link\tconfig/tool.conf\t../x' \
      $'link\tconfig/missing.conf\t.config/x' \
      $'link\tconfig/tool.conf\t.tmux.conf' \
      $'link\tconfig/tool.conf\t.oh-my-zsh/custom/zzz-local-x.zsh' \
      $'link\tconfig/tool.conf\t.config/tool/tool.conf\nlink\tconfig/tool.conf\t.config/tool/tool.conf'; do
      printf '%s\n' "$row" >"$overlay/manifest.tsv"
      if validate_local_overlay 2>/dev/null; then
        echo "local manifest accepted: $row" >&2
        return 1
      fi
    done
    if DOT_CONFIGS_LOCAL=relative/path validate_local_overlay 2>/dev/null; then
      echo "relative DOT_CONFIGS_LOCAL accepted" >&2
      return 1
    fi

    # A removed local zsh file drops its link; a user's own link stays.
    rm -f "$overlay/manifest.tsv" "$overlay/zsh/aliases.zsh"
    ln -s "$test_root/elsewhere.zsh" "$custom/my-link.zsh"
    printf 'mine\n' >"$custom/zzz-local-mine.zsh"
    link_local_overlay >/dev/null
    [ ! -L "$custom/zzz-local-aliases.zsh" ]
    [ -L "$custom/my-link.zsh" ]
    [ -f "$custom/zzz-local-mine.zsh" ]

    # The fork's check hook runs, and its failure fails the check.
    out="$(run_local_checks)"
    printf '%s\n' "$out" | grep -Fq 'fork-check-ran'
    printf 'exit 3\n' >"$overlay/check.sh"
    if run_local_checks >/dev/null 2>&1; then
      echo "failing local check passed" >&2
      return 1
    fi

    # The install hook runs in the overlay folder; its failure only warns.
    printf 'pwd -P >"$DOT_CONFIGS_LOCAL/hook-ran"\nexit 4\n' >"$overlay/install.sh"
    out="$(run_local_install_hook)"
    [ "$(cat "$overlay/hook-ran")" = "$(cd "$overlay" && pwd -P)" ]
    printf '%s\n' "$out" | grep -Fq 'local install hook failed (exit 4)'
    rm -f "$overlay/install.sh" "$overlay/hook-ran"
    [ -z "$(run_local_install_hook)" ]

    # uu also fast-forwards an overlay that is its own Git repo.
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    export GIT_AUTHOR_NAME=check GIT_AUTHOR_EMAIL=check@example.com
    export GIT_COMMITTER_NAME=check GIT_COMMITTER_EMAIL=check@example.com
    unset DOT_CONFIGS_DIR
    for name in main overlay; do
      git init -q --bare -b main "$test_root/$name.git"
      git init -q -b main "$test_root/$name-seed"
    done
    mkdir -p "$test_root/main-seed/config/zsh"
    cp config/zsh/uu.zsh "$test_root/main-seed/config/zsh/uu.zsh"
    printf '#!/usr/bin/env bash\necho installed >"$UU_CAPTURE"\n' >"$test_root/main-seed/install.sh"
    chmod +x "$test_root/main-seed/install.sh"
    printf 'one\n' >"$test_root/overlay-seed/notes.txt"
    for name in main overlay; do
      seed="$test_root/$name-seed"
      git -C "$seed" add -A
      git -C "$seed" commit -q -m first
      git -C "$seed" push -q "$test_root/$name.git" main
      git clone -q "$test_root/$name.git" "$test_root/$name-work"
    done
    work="$test_root/main-work"
    seed="$test_root/overlay-seed"
    printf 'two\n' >>"$seed/notes.txt"
    git -C "$seed" commit -q -am overlay-second
    git -C "$seed" push -q "$test_root/overlay.git" main
    UU_CAPTURE="$test_root/cap" DOT_CONFIGS_LOCAL="$test_root/overlay-work" \
      zsh -f -c 'source "$1"; uu' _ "$work/config/zsh/uu.zsh" >/dev/null
    [ "$(git -C "$test_root/overlay-work" rev-parse HEAD)" = "$(git -C "$seed" rev-parse HEAD)" ]
    [ -f "$test_root/cap" ]

    # A dirty overlay stops uu before either checkout moves.
    rm -f "$test_root/cap"
    printf 'dirty\n' >>"$test_root/overlay-work/notes.txt"
    if UU_CAPTURE="$test_root/cap" DOT_CONFIGS_LOCAL="$test_root/overlay-work" \
        zsh -f -c 'source "$1"; uu' _ "$work/config/zsh/uu.zsh" >/dev/null 2>&1; then
      echo "uu ran with a dirty overlay" >&2
      return 1
    fi
    [ ! -e "$test_root/cap" ]

    # An untracked local/ folder in an upstream clone does not block uu.
    git -C "$test_root/overlay-work" checkout -q -- notes.txt
    mkdir -p "$work/local/zsh"
    printf 'x\n' >"$work/local/zsh/mine.zsh"
    UU_CAPTURE="$test_root/cap" DOT_CONFIGS_LOCAL= \
      zsh -f -c 'unset DOT_CONFIGS_LOCAL; source "$1"; uu' _ "$work/config/zsh/uu.zsh" >/dev/null
    [ -f "$test_root/cap" ]
  )
}

# The active tab style comes from the Apollo theme. ~/.tmux.local.conf and
# ~/.rmux.local.conf load last, so a fork can set any option, such as the
# active tab style, without editing upstream config.
run_mux_local_override_smoke() {
  local engine
  for engine in tmux rmux; do
    if ! command -v "$engine" >/dev/null 2>&1; then
      if [ "${CI:-}" = "true" ] && [ "$(uname -s)" = "Darwin" ]; then
        echo "$engine is required for CI runtime checks" >&2
        return 1
      fi
      echo "$engine not found; skipping local override check"
      continue
    fi
    (
      local test_root socket conf style theme
      test_root="$(mktemp -d)"
      socket="dot-configs-override-$engine-$$"
      trap '"$engine" -L "$socket" kill-server >/dev/null 2>&1 || true; rm -rf "$test_root"' EXIT
      conf="$repo_root/config/$engine/$engine.conf"
      export HOME="$test_root"
      case "$engine" in
        tmux) theme="$test_root/.config/tmux-apollo-theme/apollo.tmux" ;;
        rmux) theme="$test_root/.config/rmux-apollo-theme/apollo-rmux.conf" ;;
      esac
      mkdir -p "${theme%/*}"
      printf 'set-window-option -g window-status-current-style "bg=#83a598,fg=#141617,bold"\n' >"$theme"
      "$engine" -L "$socket" -f "$conf" new-session -d -s override
      style="$("$engine" -L "$socket" show-options -gv window-status-current-style)"
      [ "$style" = 'bg=#83a598,fg=#141617,bold' ] || {
        echo "$engine default active tab style changed: $style" >&2
        return 1
      }
      "$engine" -L "$socket" kill-server
      printf "set -g window-status-current-style 'bg=#89b4fa,fg=#1e1e2e,bold'\n" >"$test_root/.$engine.local.conf"
      "$engine" -L "$socket" -f "$conf" new-session -d -s override
      style="$("$engine" -L "$socket" show-options -gv window-status-current-style)"
      [ "$style" = 'bg=#89b4fa,fg=#1e1e2e,bold' ] || {
        echo "$engine local override did not win: $style" >&2
        return 1
      }
    ) || return 1
  done
}

# custom.zsh loads copilot-relay's own zsh completion after compinit, and
# stays quiet when the relay or compdef is missing.
run_relay_completion_smoke() {
  (
    local test_root
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    mkdir -p "$test_root/bin" "$test_root/home"
    cat >"$test_root/bin/copilot-relay" <<'SH'
#!/bin/sh
[ "$1 $2" = "completion zsh" ] || exit 2
printf '_copilot_relay() { _arguments "1:command:(start stop status)" }\ncompdef _copilot_relay copilot-relay\n'
SH
    chmod +x "$test_root/bin/copilot-relay"
    # With compinit done first, copilot-relay completes through the relay's function.
    HOME="$test_root/home" PATH="$test_root/bin:/usr/bin:/bin" zsh -f -c '
      autoload -Uz compinit && compinit -u -d "$HOME/.zcompdump"
      source config/zsh/custom.zsh >/dev/null 2>&1
      [[ "${_comps[copilot-relay]}" = _copilot_relay ]]
    '
    # Without compdef, or without the relay, nothing is loaded and nothing fails.
    out="$(HOME="$test_root/home" PATH="$test_root/bin:/usr/bin:/bin" zsh -f -c '
      source config/zsh/custom.zsh 2>&1 >/dev/null
      (( ! $+functions[_copilot_relay] ))
    ')"
    [ -z "$out" ]
    HOME="$test_root/home" PATH="/usr/bin:/bin" zsh -f -c '
      autoload -Uz compinit && compinit -u -d "$HOME/.zcompdump"
      source config/zsh/custom.zsh >/dev/null 2>&1
      (( ! $+functions[_copilot_relay] ))
    '
  )
}

# custom.zsh reruns compinit to add Homebrew zsh-completions. Its dump goes to
# the cache folder, never a stray ~/.zcompdump in the home folder.
run_compdump_smoke() {
  (
    local test_root
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    mkdir -p "$test_root/bin" "$test_root/home" "$test_root/brew/share/zsh-completions"
    printf '#!/bin/sh\n[ "$1" = --prefix ] && echo "%s"\n' "$test_root/brew" >"$test_root/bin/brew"
    chmod +x "$test_root/bin/brew"
    # Outside oh-my-zsh, the dump lands in ~/.cache/zsh.
    HOME="$test_root/home" PATH="$test_root/bin:/usr/bin:/bin" zsh -f -c '
      source config/zsh/custom.zsh >/dev/null 2>&1
      [[ -f "$HOME/.cache/zsh/zcompdump-$ZSH_VERSION" ]]
    ' || { echo "compinit dump missing from ~/.cache/zsh" >&2; return 1; }
    # Under oh-my-zsh, it lands in $ZSH_CACHE_DIR.
    mkdir -p "$test_root/omz-cache"
    HOME="$test_root/home" PATH="$test_root/bin:/usr/bin:/bin" ZSH_CACHE_DIR="$test_root/omz-cache" zsh -f -c '
      source config/zsh/custom.zsh >/dev/null 2>&1
      [[ -f "$ZSH_CACHE_DIR/zcompdump-$ZSH_VERSION" ]]
    ' || { echo "compinit dump missing from \$ZSH_CACHE_DIR" >&2; return 1; }
    stray="$(find "$test_root/home" -maxdepth 1 -name '.zcompdump*')"
    [ -z "$stray" ] || { echo "custom.zsh wrote a dump in HOME: $stray" >&2; return 1; }
  )
}

# install.sh links the managed user.js into each Firefox install's default
# profile and keeps oh-my-firefox current in chrome/ without touching local work.
# Each profile below needs exactly one guard to be left alone.
run_firefox_smoke() {
  (
    local test_root base ok_origin seed head p h
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    export HOME="$test_root/home"
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    export GIT_AUTHOR_NAME=check GIT_AUTHOR_EMAIL=check@example.com
    export GIT_COMMITTER_NAME=check GIT_COMMITTER_EMAIL=check@example.com
    base="$HOME/Library/Application Support/Firefox"

    # The managed prefs keep the theme switch on and carry no personal data.
    grep -Fq 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);' config/firefox/user.js
    # Pages use Firefox's own default fonts: user.js sets no font pref and no
    # font-visibility override, and install never edits a profile's prefs.js.
    if grep -Eq "[\"']font\.|fingerprintingProtection" config/firefox/user.js; then
      echo "config/firefox/user.js must not set fonts or the font-visibility override" >&2
      return 1
    fi
    if grep -n 'prefs\.js' install.sh; then
      echo "install.sh must not edit a Firefox profile's prefs.js" >&2
      return 1
    fi
    for p in 'wiki/Firefox.md:## Default fonts' 'wiki/Firefox-zh-CN.md:## 默认字体'; do
      h="${p#*:}"; p="${p%%:*}"
      ! grep -Fq 'Rec Sans Mt.Baker' "$p" && grep -Fqx "$h" "$p" && grep -Fq 'about:config' "$p" \
        && grep -Fq 'font.' "$p" && grep -Fq 'privacy.fingerprintingProtection.overrides' "$p" \
        || { echo "$p must drop the managed fonts and say how to reset saved font prefs" >&2; return 1; }
    done
    if grep -Eiq 'newtabpage\.pinned|identity|sync|token|password|@' config/firefox/user.js; then
      echo "config/firefox/user.js must not carry personal data" >&2
      return 1
    fi

    # A stand-in oh-my-firefox origin with two tracked files.
    ok_origin="$test_root/oh-my-firefox.git"
    seed="$test_root/seed"
    git init -q --bare -b master "$ok_origin"
    git init -q -b master "$seed"
    printf 'a{}\n' >"$seed/userChrome.css"
    printf 'b{}\n' >"$seed/userContent.css"
    git -C "$seed" add -A
    git -C "$seed" commit -q -m one
    git -C "$seed" push -q "$ok_origin" master
    export DOT_CONFIGS_OH_MY_FIREFOX_URL="$ok_origin"

    # ../../outside from the Firefox folder: a real folder outside it.
    mkdir -p "$base/Profiles" "$HOME/Library/outside"
    # new: no chrome/ yet. clean: a clean clone. dirty: a local edit to a file
    # upstream does not change. ahead: a local commit, so only a merge could
    # update it. plain: a hand-made chrome/ inside a repo whose origin is
    # oh-my-firefox. unused: a profile no install uses.
    for p in new clean dirty ahead plain unused; do mkdir -p "$base/Profiles/$p"; done
    git clone -q "$ok_origin" "$base/Profiles/clean/chrome"
    git clone -q "$ok_origin" "$base/Profiles/dirty/chrome"
    printf 'mine\n' >>"$base/Profiles/dirty/chrome/userContent.css"
    git clone -q "$ok_origin" "$base/Profiles/ahead/chrome"
    printf 'local\n' >"$base/Profiles/ahead/chrome/local.css"
    git -C "$base/Profiles/ahead/chrome" add local.css
    git -C "$base/Profiles/ahead/chrome" commit -q -m local
    rmdir "$base/Profiles/plain"
    git clone -q "$ok_origin" "$base/Profiles/plain"
    mkdir -p "$base/Profiles/plain/chrome"
    printf 'hand\n' >"$base/Profiles/plain/chrome/userChrome.css"
    printf 'user_pref("old", 1);\n' >"$base/Profiles/clean/user.js"
    cat >"$base/profiles.ini" <<INI
[Profile0]
Name=unused
IsRelative=1
Path=Profiles/unused
Default=Profiles/unused
[InstallA]
Default=Profiles/new
[InstallB]
Default=Profiles/clean
[InstallC]
Default=Profiles/dirty
[InstallD]
Default=Profiles/ahead
[InstallE]
Default=Profiles/plain
[InstallF]
Default=../../outside
[General]
StartWithLastProfile=1
INI
    printf 'a2{}\n' >"$seed/userChrome.css"
    git -C "$seed" commit -q -am two
    git -C "$seed" push -q "$ok_origin" master
    head="$(git -C "$seed" rev-parse HEAD)"

    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    [ "$(firefox_profiles | sed 's#.*/##' | sort | tr '\n' ' ')" = "ahead clean dirty new plain " ]
    install_firefox_config >/dev/null
    install_firefox_config >/dev/null

    # user.js is linked into every install default; the old file is not kept.
    for p in new clean dirty ahead plain; do
      [ "$(readlink "$base/Profiles/$p/user.js")" = "$repo_root/config/firefox/user.js" ]
    done
    [ ! -e "$base/Profiles/unused/user.js" ]
    [ ! -e "$HOME/Library/outside/user.js" ]
    [ -z "$(find "$base/Profiles/clean" -maxdepth 1 -name 'user.js.bak.*' -print)" ]

    # Missing chrome/ is cloned and a clean clone fast-forwards.
    [ "$(git -C "$base/Profiles/new/chrome" rev-parse HEAD)" = "$head" ]
    [ "$(git -C "$base/Profiles/clean/chrome" rev-parse HEAD)" = "$head" ]
    [ -z "$(find "$base/Profiles" -maxdepth 1 -name '*.clone.*' -print)" ]
    # Local work is never moved: dirty, ahead, and hand-made chrome/ stay put.
    [ "$(git -C "$base/Profiles/dirty/chrome" rev-parse HEAD)" != "$head" ]
    grep -Fq mine "$base/Profiles/dirty/chrome/userContent.css"
    [ "$(git -C "$base/Profiles/ahead/chrome" log -1 --format=%s)" = local ]
    [ "$(git -C "$base/Profiles/ahead/chrome" rev-list --count HEAD)" = 2 ]
    [ "$(cat "$base/Profiles/plain/chrome/userChrome.css")" = hand ]
    [ "$(git -C "$base/Profiles/plain" rev-list --count HEAD)" = 1 ]

    # Without Firefox nothing happens.
    mv "$base" "$test_root/gone"
    [ -z "$(install_firefox_config)" ]
    mv "$test_root/gone" "$base"

    # Plain uu and ./install.sh leave Firefox alone; only --firefox sets it up.
    rm -f "$base/Profiles/new/user.js"
    install_firefox=0
    out="$(install_firefox_step)"
    [ "$out" = "Firefox: skipped; run uu --firefox or ./install.sh --firefox to set it up." ]
    [ ! -e "$base/Profiles/new/user.js" ]
    parse_install_args --firefox
    [ "$install_firefox" = 1 ]
    install_firefox_step >/dev/null
    [ "$(readlink "$base/Profiles/new/user.js")" = "$repo_root/config/firefox/user.js" ]
    install_firefox=0
    parse_install_args
    [ "$install_firefox" = 0 ]

    # Unknown options stop before anything runs; -h prints usage.
    if out="$(bash install.sh --bogus 2>&1)"; then
      echo "install.sh accepted an unknown option" >&2
      return 1
    fi
    printf '%s\n' "$out" | grep -Fq 'install.sh: unknown option: --bogus'
    # The old --all flag is gone; Firefox needs --firefox.
    if bash install.sh --all >/dev/null 2>&1; then
      echo "install.sh still accepts --all" >&2
      return 1
    fi
    printf '%s\n' "$out" | grep -Fq 'Usage: ./install.sh [--firefox]'
    [ ! -e "$HOME/Library/Logs/dot-configs-install.log" ]
    bash install.sh -h | grep -Fq 'Usage: ./install.sh [--firefox]'
  )
}

run_install_backup_smoke() {
  # The installer never makes backups and removes leftover installer
  # backups (<dest>.bak.<digit>...) at every destination it writes.
  if grep -En '\.bak\.\$\{?timestamp|backup_path|link_file_preserving_backups|prune_old_backups' \
      install.sh scripts/apollo-theme.sh; then
    echo "installer still creates or prunes backups" >&2
    return 1
  fi
  (
    local test_root h out
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    export HOME="$test_root/home"
    mkdir -p "$HOME"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    h="$HOME"

    # Exact scope: glob characters and newlines are literal, other names stay.
    : >"$h/tool[1]"; : >"$h/tool[1].bak.1"; : >"$h/tool1.bak.1"
    : >"$h/my file"; : >"$h/my file.bak.1"; : >"$h/file.bak.1"
    : >"$h/a"; : >"$h/a.bak.2"; : >"$h/a.bak.x"; : >"$h/ab.bak.3"; : >"$h/a.bak.4
config"
    mkdir -p "$h/a.bak.5" "$h/nested"; : >"$h/a.bak.5/inner"; : >"$h/nested/a.bak.6"
    ln -s "$h/missing" "$h/a.bak.7"
    mkdir -p "$h/.claude/backups"; : >"$h/.claude/backups/.claude.json.backup.1"; : >"$h/.claude.json.backup"
    remove_backups_of "$h/tool[1]"
    remove_backups_of "$h/a"
    remove_backups_of "$h/my file"
    [ ! -e "$h/my file.bak.1" ]
    [ -e "$h/file.bak.1" ]
    [ ! -e "$h/tool[1].bak.1" ]
    [ -e "$h/tool1.bak.1" ]
    [ ! -e "$h/a.bak.2" ]
    [ ! -e "$h/a.bak.4
config" ]
    [ ! -e "$h/a.bak.5" ]
    [ ! -L "$h/a.bak.7" ]
    [ -e "$h/a.bak.x" ]
    [ -e "$h/ab.bak.3" ]
    [ -e "$h/nested/a.bak.6" ]
    [ -e "$h/.claude/backups/.claude.json.backup.1" ]
    [ -e "$h/.claude.json.backup" ]

    # A HOME whose own name looks like a backup is never matched.
    mkdir -p "$test_root/.tmux.conf.bak.1"
    remove_backups_of "$test_root/.tmux.conf.bak.1/.tmux.conf"
    [ -d "$test_root/.tmux.conf.bak.1" ]

    # A symlinked parent is followed to find the backups.
    : >"$h/b.bak.1"; ln -s "$h" "$test_root/link"
    remove_backups_of "$test_root/link/b"
    [ ! -e "$h/b.bak.1" ]

    # A missing parent is fine; an unreadable one fails.
    remove_backups_of "$test_root/none/x"
    mkdir -p "$test_root/locked"; : >"$test_root/locked/c.bak.1"; chmod 000 "$test_root/locked"
    if remove_backups_of "$test_root/locked/c" 2>/dev/null; then
      chmod 700 "$test_root/locked"; echo "unreadable parent was treated as clean" >&2; exit 1
    fi
    chmod 700 "$test_root/locked"
    # A parent hidden behind an unsearchable folder is not treated as missing.
    mkdir -p "$test_root/locked/nested"; : >"$test_root/locked/nested/e.bak.1"; chmod 600 "$test_root/locked"
    if remove_backups_of "$test_root/locked/nested/e" 2>/dev/null; then
      chmod 700 "$test_root/locked"; echo "unsearchable ancestor was treated as missing" >&2; exit 1
    fi
    chmod 700 "$test_root/locked"
    [ -e "$test_root/locked/nested/e.bak.1" ]
    # A parent whose name ends in a newline keeps it: the folder without the
    # newline is unreadable, so checking it by mistake fails.
    mkdir -p "$test_root/nl
" "$test_root/nl"; chmod 000 "$test_root/nl"; : >"$test_root/nl
/g"; : >"$test_root/nl
/g.bak.1"
    remove_backups_of "$test_root/nl
/g"
    [ ! -e "$test_root/nl
/g.bak.1" ]
    chmod 700 "$test_root/nl"

    # One failed delete fails the call, even when a later delete succeeds.
    : >"$h/d.bak.1"; : >"$h/d.bak.2"
    if (
      n=0
      rm() { n=$((n + 1)); [ "$n" -gt 1 ] && command rm "$@"; [ "$n" -gt 1 ]; }
      remove_backups_of "$h/d"
    ) 2>/dev/null; then
      echo "a failed backup delete was ignored" >&2; exit 1
    fi

    # link_file replaces without a backup and clears old backups, even when the
    # link is already correct. Only real content is reported as replaced.
    mkdir -p "$test_root/src"; : >"$test_root/src/f"
    printf 'user\n' >"$h/f1"; : >"$h/f1.bak.1"
    out="$(link_file "$test_root/src/f" "$h/f1")"
    [ "$out" = "Replaced $h/f1" ]
    [ "$(readlink "$h/f1")" = "$test_root/src/f" ]
    ln -s "$test_root/elsewhere" "$h/f2"
    [ -z "$(link_file "$test_root/src/f" "$h/f2")" ]
    : >"$h/f1.bak.2"
    link_file "$test_root/src/f" "$h/f1" >/dev/null
    mkdir -p "$h/f3"; : >"$h/f3/keep"
    [ "$(link_file "$test_root/src/f" "$h/f3")" = "Replaced $h/f3" ]
    [ -L "$h/f3" ]
    [ -z "$(find "$h" -maxdepth 1 -name 'f[0-9]*.bak.*' -print)" ]
    # A trailing slash on a symlinked folder never deletes the folder it points to.
    mkdir -p "$test_root/precious"; printf 'keep\n' >"$test_root/precious/data"
    ln -s "$test_root/precious" "$h/target"
    if link_file "$test_root/src/f" "$h/target/" >/dev/null 2>&1; then
      echo "link_file accepted a trailing-slash destination" >&2; exit 1
    fi
    grep -Fxq keep "$test_root/precious/data"

    # Rendered plists and MCP files clear old backups and make none.
    mkdir -p "$h/Library/LaunchAgents" "$h/.config/github-copilot"
    printf '__HOME__\n' >"$test_root/t.plist"
    : >"$h/Library/LaunchAgents/x.plist.bak.1"
    render_launchd_template "$test_root/t.plist" "$h/Library/LaunchAgents/x.plist" >/dev/null
    [ ! -e "$h/Library/LaunchAgents/x.plist.bak.1" ]
    printf '{"mcpServers":{"a":{"command":"x"}}}\n' >"$test_root/shared.json"
    : >"$h/.config/github-copilot/mcp.json.bak.1"
    merge_shared_mcp "$test_root/shared.json" >/dev/null
    merge_shared_mcp "$test_root/shared.json" >/dev/null
    jq -e '.mcpServers.a.command == "x"' "$h/.config/github-copilot/mcp.json" >/dev/null
    [ -z "$(find "$h/.config/github-copilot" -name '*.bak.*' -print)" ]

    # Callers stop when backup removal fails, also on their no-op paths.
    remove_backups_of() { return 1; }
    if link_file "$test_root/src/f" "$h/f1" >/dev/null 2>&1; then
      echo "link_file ignored a failed backup removal" >&2; exit 1
    fi
    printf '{"theme":"custom:apollo"}\n' >"$h/.claude.json"
    if apollo_set_claude_theme 2>/dev/null; then
      echo "apollo_set_claude_theme ignored a failed backup removal" >&2; exit 1
    fi
    mkdir -p "$test_root/apollo/current"
    if apollo_link_consumers "$test_root/apollo" >/dev/null 2>&1; then
      echo "apollo_link_consumers ignored a failed backup removal" >&2; exit 1
    fi
    if render_launchd_template "$test_root/t.plist" "$h/Library/LaunchAgents/x.plist" >/dev/null 2>&1; then
      echo "render_launchd_template ignored a failed backup removal" >&2; exit 1
    fi
    # Early-return paths: no shared file, and no Copilot MCP file.
    if merge_shared_mcp "$test_root/absent.json" >/dev/null 2>&1; then
      echo "merge_shared_mcp ignored a failed backup removal" >&2; exit 1
    fi
    rm -f "$h/.config/github-copilot/mcp.json"
    if import_copilot_mcp_into_claude >/dev/null 2>&1; then
      echo "import_copilot_mcp_into_claude ignored a failed backup removal" >&2; exit 1
    fi
  )
  echo "installer makes no backups and clears old ones exactly"
}

run_editors_smoke() {
  python3 - <<'PY'
import json, pathlib, re, tomllib
text = pathlib.Path('config/worms/settings.json').read_text()
text = re.sub(r'^\s*//.*$', '', text, flags=re.M)
text = re.sub(r',(\s*[}\]])', r'\1', text)
worms = json.loads(text)
assert worms['vim_mode'] is True
assert worms['buffer_font_family'] == 'Rec Mono St.Helens'
assert worms['ui_font_family'] == 'Rec Sans Mt.Baker'
assert worms['on_new_window'] == 'empty_tab'
assert 'icon_theme' not in worms, 'the default icon theme needs no setting'
assert worms['toolbar'] == {'breadcrumbs': False, 'quick_actions': False, 'selections_menu': False}, worms.get('toolbar')
assert worms['which_key']['enabled'] is False
assert worms['theme'] == 'Apollo Dark'
assert worms['ui_font_size'] == 13
assert worms['buffer_font_size'] == worms['markdown_preview']['font_size'] == 13
assert worms['auto_install_extensions'] == {'html': True, 'wakatime': True}, worms.get('auto_install_extensions')
# Worms has no AI or collaboration features; their settings must not come back.
for key in ('agent_servers', 'agent_buffer_font_size', 'disable_ai', 'collaboration_panel'):
    assert key not in worms, key
neovide = tomllib.loads(pathlib.Path('config/neovide/config.toml').read_text())
assert neovide == {'fork': True}, neovide
PY
  command -v zsh >/dev/null 2>&1 || return 0
  (
    local test_root
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    mkdir "$test_root/bin"
    : >"$test_root/a.cc"
    : >"$test_root/c:5"
    # nv calls `command nvim`, so the fake must be a file on PATH. Like the
    # real one, it fails to reach a socket that does not exist.
    cat >"$test_root/bin/nvim" <<'FAKE'
#!/bin/sh
printf '%s\n' "$@" >>"$NV_TEST_ROOT/nvim"
[ "$5" = '<Ignore>' ] && [ ! -S "$4" ] && exit 1
exit 0
FAKE
    chmod +x "$test_root/bin/nvim"
    PATH="$test_root/bin:$PATH" NV_TEST_ROOT="$test_root" \
      zsh -f -s -- "$test_root" "$PWD" <<'ZSH'
set -e
t="${1:A}"
open() {
  print -rl -- "$@" >>"$t/open"
  [ "$1" = -n ] && python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$t/s.sock"
  return 0
}
source "$2/config/zsh/nv.zsh"
cd "$t"
export NV_SOCKET="$t/s.sock"
expect() {
  [[ "$(<"$t/$1")" == "$(print -rl -- "${@:2}")" ]] || { print -r -- "nv $1 got:"; cat "$t/$1"; exit 1; } >&2
  : >"$t/$1"
}
probe=(--clean --headless --server "$t/s.sock" --remote-send '<Ignore>')
send=(--clean --headless --server "$t/s.sock" --remote-send)
drop() { print -rn -- "execute 'drop ' . fnameescape('$1')"; }

# Cold start: Neovide starts empty and listening, then gets the file and line.
# The column is dropped.
nv x.cc:9:3
expect open -n -a Neovide --args --chdir "$t" -- --listen "$t/s.sock" -a Neovide
expect nvim $probe $send "<C-\\><C-N>:$(drop "$t/x.cc") | 9<CR>"

# Warm: quotes and < are escaped for Vim.
nv a.cc "it's <b>.cc:4"
expect open -a Neovide
expect nvim $probe $send "<C-\\><C-N>:$(drop "$t/a.cc") | $(drop "$t/it''s <lt>b>.cc") | 4<CR>"

# An existing file whose name ends in :N is not split.
nv c:5
expect nvim $probe $send "<C-\\><C-N>:$(drop "$t/c:5")<CR>"
expect open -a Neovide

# No files: only bring the window forward.
nv
expect nvim $probe
expect open -a Neovide
ZSH
  )
  echo "Worms, Neovide, and nv ok"
}

# Worms is the default app for text and code files: install.sh hands the tracked type list to
# scripts/worms-defaults.js only on macOS with Worms.app present, and never for an unknown type.
# It also links ~/.local/bin/ww to the launcher inside Worms.app.
run_worms_defaults_smoke() (
  set -euo pipefail
  local t types
  types=scripts/worms-default-types.txt
  [ -f "$types" ] && [ -f scripts/worms-defaults.js ] || { echo "worms defaults: missing $types or scripts/worms-defaults.js" >&2; exit 1; }
  grep -qxF 'link	config/worms/settings.json	.config/worms/settings.json' config/manifest.tsv
  # One uniform type id per line; comments and blanks allowed; no dynamic ids, no duplicates.
  local ids; ids="$(sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$types" | grep -v '^$')"
  ! grep -Ev '^[A-Za-z0-9.-]+$' <<<"$ids" || { echo "worms defaults: a line is not a type id" >&2; exit 1; }
  ! grep -q '^dyn\.' <<<"$ids" || { echo "worms defaults: dynamic ids change per Mac" >&2; exit 1; }
  [ -z "$(sort <<<"$ids" | uniq -d)" ] || { echo "worms defaults: duplicate type ids" >&2; exit 1; }
  for want in public.plain-text net.daringfireball.markdown public.yaml public.json public.source-code public.script public.xml; do
    grep -qxF "$want" <<<"$ids" || { echo "worms defaults: $want is missing" >&2; exit 1; }
  done
  # .ts is MPEG-2 video to macOS, and web pages, CSV and logs keep their own apps.
  for not in public.mpeg-2-transport-stream public.html public.comma-separated-values-text com.apple.log; do
    ! grep -qxF "$not" <<<"$ids" || { echo "worms defaults: $not must not open in Worms" >&2; exit 1; }
  done
  t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
  mkdir -p "$t/bin" "$t/apps/Worms.app/Contents/MacOS" "$t/home"
  printf '#!/bin/sh\n' >"$t/apps/Worms.app/Contents/MacOS/cli"; chmod +x "$t/apps/Worms.app/Contents/MacOS/cli"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"$WORMS_TEST_LOG"\n' >"$t/bin/osascript"; chmod +x "$t/bin/osascript"
  (
    export PATH="$t/bin:$PATH" WORMS_TEST_LOG="$t/log"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    repo_root="$(pwd -P)"
    is_macos() { return 0; }
    WORMS_APP_ROOTS="$t/apps" set_worms_defaults >/dev/null
    [ "$(sed -n 1,5p "$t/log" | tr '\n' ' ')" = "-l JavaScript $repo_root/scripts/worms-defaults.js org.worms.editor apply " ] \
      || { echo "worms defaults: wrong osascript call: $(head -5 "$t/log" | tr '\n' ' ')" >&2; exit 1; }
    [ "$(tail -n +6 "$t/log")" = "$ids" ] || { echo "worms defaults: the type list was not passed as is" >&2; exit 1; }
    rm -f "$t/log"
    WORMS_APP_ROOTS="$t/none" set_worms_defaults >/dev/null; [ ! -e "$t/log" ] || { echo "worms defaults: ran without Worms.app" >&2; exit 1; }
    SKIP_WORMS_DEFAULTS=1 WORMS_APP_ROOTS="$t/apps" set_worms_defaults >/dev/null; [ ! -e "$t/log" ] || { echo "worms defaults: ran with SKIP_WORMS_DEFAULTS=1" >&2; exit 1; }
    # ww: linked to the bundled launcher, kept when already right, and a real file is never replaced.
    HOME="$t/home" WORMS_APP_ROOTS="$t/apps" link_worms_launcher
    [ "$(readlink -n "$t/home/.local/bin/ww")" = "$t/apps/Worms.app/Contents/MacOS/cli" ] || { echo "worms defaults: ww was not linked" >&2; exit 1; }
    HOME="$t/home" WORMS_APP_ROOTS="$t/apps" link_worms_launcher
    [ "$(readlink -n "$t/home/.local/bin/ww")" = "$t/apps/Worms.app/Contents/MacOS/cli" ] || { echo "worms defaults: ww link changed on rerun" >&2; exit 1; }
    # A link left by an older Worms.app is moved to the current one; anyone else's link stays.
    ln -sfn "$t/old/Worms.app/Contents/MacOS/cli" "$t/home/.local/bin/ww"
    HOME="$t/home" WORMS_APP_ROOTS="$t/apps" link_worms_launcher
    [ "$(readlink -n "$t/home/.local/bin/ww")" = "$t/apps/Worms.app/Contents/MacOS/cli" ] || { echo "worms defaults: an older Worms ww link was not updated" >&2; exit 1; }
    ln -sfn /usr/bin/true "$t/home/.local/bin/ww"
    HOME="$t/home" WORMS_APP_ROOTS="$t/apps" link_worms_launcher 2>/dev/null
    [ "$(readlink -n "$t/home/.local/bin/ww")" = /usr/bin/true ] || { echo "worms defaults: replaced another tool's ww link" >&2; exit 1; }
    rm "$t/home/.local/bin/ww"; printf 'mine\n' >"$t/home/.local/bin/ww"
    HOME="$t/home" WORMS_APP_ROOTS="$t/apps" link_worms_launcher 2>/dev/null
    [ "$(cat "$t/home/.local/bin/ww")" = mine ] || { echo "worms defaults: replaced a ww that was not a link" >&2; exit 1; }
    rm "$t/home/.local/bin/ww"
    HOME="$t/home" WORMS_APP_ROOTS="$t/none" link_worms_launcher; [ ! -e "$t/home/.local/bin/ww" ] || { echo "worms defaults: linked ww without Worms.app" >&2; exit 1; }
    is_macos() { return 1; }
    WORMS_APP_ROOTS="$t/apps" set_worms_defaults >/dev/null; [ ! -e "$t/log" ] || { echo "worms defaults: ran off macOS" >&2; exit 1; }
    HOME="$t/home" WORMS_APP_ROOTS="$t/apps" link_worms_launcher; [ ! -e "$t/home/.local/bin/ww" ] || { echo "worms defaults: linked ww off macOS" >&2; exit 1; }
  )
  grep -qx 'set_worms_defaults' install.sh || { echo "worms defaults: install.sh does not run set_worms_defaults" >&2; exit 1; }
  grep -qx 'link_worms_launcher' install.sh || { echo "worms defaults: install.sh does not run link_worms_launcher" >&2; exit 1; }
  grep -q '^remove_repo_symlink "${HOME}/.config/[a-z]*/settings.json"' install.sh || { echo "worms defaults: install.sh does not remove the previous editor settings link" >&2; exit 1; }
  echo "worms defaults: ok"
)

# copy rows: installed as files (Herdr does not load mod glyphs through links), never backed up,
# removed with their row only while their bytes are still what was installed.
run_herdr_copy_smoke() {
  (
    set -euo pipefail
    local t d state src mode ino out
    t="$(mktemp -d)"
    [ -n "$t" ] && [ -d "$t" ] || exit 1
    trap 'rm -rf "$t"' EXIT
    export HOME="$t/home"
    mkdir -p "$HOME"
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    repo_root="$t/repo"
    manifest="$repo_root/config/manifest.tsv"
    src="$repo_root/config/herdr/mods/m"
    mkdir -p "$src"
    git -C "$repo_root" init -q
    printf 'a\n' >"$src/a.js"
    printf 'b\n' >"$src/b.svg"
    printf 'c\n' >"$src/c.png"
    printf 'copy\tconfig/herdr/mods/m/%s\t.config/herdr-app/mods/m/%s\n' a.js a.js b.svg b.svg c.png c.png >"$manifest"
    state="$HOME/.local/state/dot-configs/copy-manifest"
    d="$HOME/.config/herdr-app/mods/m"
    fail() { echo "herdr copy: $*" >&2; exit 1; }
    sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1"; else sha256sum "$1"; fi | cut -c1-64; }

    # Fresh copy: regular files, mode 0644, bytes equal, one state line each.
    copy_manifest_files >/dev/null
    for f in a.js b.svg c.png; do
      [ -f "$d/$f" ] && [ ! -L "$d/$f" ] || fail "fresh: $f is not a regular file"
      cmp -s "$src/$f" "$d/$f" || fail "fresh: $f bytes differ"
      mode="$(stat -f %Lp "$d/$f" 2>/dev/null || stat -c %a "$d/$f")"
      [ "$mode" = 644 ] || fail "fresh: $f mode $mode"
      grep -qxF "$(sha "$src/$f")  $d/$f" "$state" || fail "fresh: no state line for $f"
    done
    # Equal bytes: skipped (same inode).
    ino="$(ls -i "$d/a.js" | awk '{print $1}')"
    copy_manifest_files >/dev/null
    [ "$(ls -i "$d/a.js" | awk '{print $1}')" = "$ino" ] || fail "equal: a.js was rewritten"
    # A link into this repo at a copy destination: replaced by the copy.
    rm "$d/a.js"; ln -s "$src/a.js" "$d/a.js"
    copy_manifest_files >/dev/null
    [ -f "$d/a.js" ] && [ ! -L "$d/a.js" ] || fail "symlink into the repo was not replaced"
    # A link outside this repo: left alone, with a warning.
    printf 'other\n' >"$t/other.svg"; rm "$d/b.svg"; ln -s "$t/other.svg" "$d/b.svg"
    out="$(copy_manifest_files 2>&1)" || true
    [ -L "$d/b.svg" ] && [ "$(readlink "$d/b.svg")" = "$t/other.svg" ] || fail "a link outside the repo was replaced"
    grep -q 'outside this repo' <<<"$out" || fail "no warning for a link outside the repo"
    [ "$(cat "$t/other.svg")" = other ] || fail "the outside link's target changed"
    rm "$d/b.svg"; copy_manifest_files >/dev/null
    # Offline: a row whose source is missing keeps its copy and its state.
    mv "$src/c.png" "$t/c.png.away"
    copy_manifest_files >/dev/null 2>&1 || true
    [ -f "$d/c.png" ] || fail "offline: c.png was removed"
    grep -q "  $d/c.png\$" "$state" || fail "offline: c.png lost its state"
    mv "$t/c.png.away" "$src/c.png"
    # A removed row whose source is still in the checkout (offline, before its update): kept and tracked.
    grep -v 'mods/m/a.js' "$manifest" >"$t/m" && mv "$t/m" "$manifest"
    copy_manifest_files >/dev/null
    [ -e "$d/a.js" ] && grep -q "  $d/a.js\$" "$state" || fail "offline: a mod of the old checkout was removed"
    # A removed row whose copy is unchanged: deleted, and its state line dropped.
    rm "$src/a.js"
    copy_manifest_files >/dev/null
    [ ! -e "$d/a.js" ] || fail "removed source: an unchanged copy stayed"
    ! grep -q "  $d/a.js\$" "$state" || fail "removed source: state line stayed"
    # A removed row whose copy was edited: kept, and no longer tracked.
    printf 'mine\n' >"$d/b.svg"
    grep -v 'mods/m/b.svg' "$manifest" >"$t/m" && mv "$t/m" "$manifest"; rm "$src/b.svg"
    out="$(copy_manifest_files 2>&1)"
    [ "$(cat "$d/b.svg")" = mine ] || fail "removed source: an edited copy was changed"
    ! grep -q "  $d/b.svg\$" "$state" || fail "removed source: an edited copy is still tracked"
    grep -q "Kept $d/b.svg" <<<"$out" || fail "removed source: no note for the kept file"
    # Never a backup.
    [ -z "$(find "$HOME" -name '*.bak*' -print)" ] || fail "a .bak file was made"
    echo "herdr copy: ok"
  )
}

# Fixture for install.sh's Herdr steps: a bare herdr-config remote with commits p1, p2 (themes only)
# and p3 (user/settings.json) whose main starts at p1, a bare superproject whose submodule follows
# main (gitlink p1), and a temp HOME. Tests advance main with herdr_advance. Prints the dir.
herdr_fixture() {
  local t="$1" h s
  h="$t/herdr-src"; s="$t/super-src"
  git init -q -b main "$h"
  mkdir -p "$h/layouts" "$h/themes" "$h/user" "$h/mods/m" "$h/data"
  printf 'l1\n' >"$h/layouts/x.json"; printf 't1\n' >"$h/themes/x.json"
  printf '{"zoom":1}\n' >"$h/user/settings.json"; printf 'm\n' >"$h/mods/m/a.js"
  printf '{"global":{"cmd-w":"tab.close","cmd-alt-l":"layout.switch","cmd-x":"app.quit"}}\n' >"$h/data/herdr-default-keys.json"
  printf '{"global":{"cmd-w":"pane.close","cmd-x":null}}\n' >"$h/user/keys.overrides.json"
  jq -S -s '.[0] * .[1] | walk(if type == "object" then with_entries(select(.value != null)) else . end)' \
    "$h/data/herdr-default-keys.json" "$h/user/keys.overrides.json" >"$h/user/keys.json"
  git -C "$h" add -A && git -C "$h" commit -qm p1 && git -C "$h" tag p1
  printf 't2\n' >"$h/themes/x.json"; printf 'm2\n' >"$h/mods/m/a.js"; git -C "$h" commit -qam p2 && git -C "$h" tag p2
  printf '{"zoom":2}\n' >"$h/user/settings.json"; git -C "$h" commit -qam p3 && git -C "$h" tag p3
  git -C "$h" rm -rq user && git -C "$h" commit -qm p4 && git -C "$h" tag p4
  git -C "$h" reset -q --hard p1
  git clone -q --bare "$h" "$t/herdr.git"
  git init -q -b main "$s"
  mkdir -p "$s/config"; printf 'readme\n' >"$s/README.md"; printf 'cfg\n' >"$s/config/plain.txt"
  printf 'link\t%s\t%s\n' config/plain.txt .plain \
    config/herdr/layouts/x.json .config/herdr-app/layouts/x.json \
    config/herdr/themes/x.json .config/herdr-app/themes/x.json \
    config/herdr/user/settings.json .config/herdr-app/settings.json \
    config/herdr/user/keys.json .config/herdr-app/keys.json >"$s/config/manifest.tsv"
  printf 'copy\tconfig/herdr/mods/m/a.js\t.config/herdr-app/mods/m/a.js\n' >>"$s/config/manifest.tsv"
  git -C "$s" submodule add -q -b main "file://$t/herdr.git" config/herdr
  git -C "$s" config -f .gitmodules submodule.config/herdr.ignore all
  git -C "$s" add -A && git -C "$s" commit -qm super
  git clone -q --bare "$s" "$t/super.git"
}
# herdr_advance <dir> <tag>: herdr-config's main moves to <tag>, as an upstream push would.
herdr_advance() { git -C "$1/herdr.git" update-ref refs/heads/main "$(git -C "$1/herdr.git" rev-parse "$2^{commit}")"; }

# install.sh's Herdr steps on fixtures: offline skip, repeat, dirty edit carried, conflict, uu.
run_herdr_install_smoke() {
  (
    set -euo pipefail
    local t r out p1 p2 p3 before after
    t="$(mktemp -d)"
    [ -n "$t" ] && [ -d "$t" ] || exit 1
    trap 'rm -rf "$t"' EXIT
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t.invalid \
      GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t.invalid
    export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
    local wt; wt="$(pwd -P)"
    herdr_fixture "$t"
    p1="$(git -C "$t/herdr.git" rev-parse p1)"; p2="$(git -C "$t/herdr.git" rev-parse p2)"; p3="$(git -C "$t/herdr.git" rev-parse p3)"
    fail() { echo "herdr install: $*" >&2; exit 1; }
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    run() { # run <repo> <home>: the Herdr part of an install
      repo_root="$1"; manifest="$1/config/manifest.tsv"; export HOME="$2"; mkdir -p "$HOME"
      herdr_install_prepare; validate_manifest; link_manifest_files; copy_manifest_files; herdr_install_report
    }
    listing() { find "$1" -print | LC_ALL=C sort | while IFS= read -r p; do
      if [ -d "$p" ] && [ ! -L "$p" ]; then echo "D $p"; else ls -lid -- "$p"; fi; done; }

    # (a) Offline: only Herdr rows are skipped, with exactly one warning.
    git clone -q "$t/super.git" "$t/r1"
    git -C "$t/r1" config submodule.config/herdr.url file:///nonexistent
    out="$(run "$t/r1" "$t/h1" 2>&1)"
    [ "$(grep -c '^Herdr config:' <<<"$out")" = 1 ] || fail "offline: want one Herdr warning, got: $out"
    [ "$(readlink "$t/h1/.plain")" = "$t/r1/config/plain.txt" ] || fail "offline: the plain row was not linked"
    [ ! -e "$t/h1/.config/herdr-app" ] && [ ! -L "$t/h1/.config/herdr-app/settings.json" ] || fail "offline: a Herdr row was installed"

    # (b) Repeat: a second online install changes nothing.
    git clone -q "$t/super.git" "$t/r2"
    run "$t/r2" "$t/h2" >/dev/null 2>&1
    [ "$(git -C "$t/r2/config/herdr" rev-parse HEAD)" = "$p1" ] || fail "repeat: not at p1"
    [ "$(cat "$t/h2/.config/herdr-app/settings.json")" = '{"zoom":1}' ] || fail "repeat: settings not linked"
    [ -f "$t/h2/.config/herdr-app/mods/m/a.js" ] && [ ! -L "$t/h2/.config/herdr-app/mods/m/a.js" ] || fail "repeat: mod not copied"
    before="$(listing "$t/h2")"
    out="$(run "$t/r2" "$t/h2" 2>&1)"
    after="$(listing "$t/h2")"
    [ "$before" = "$after" ] || { diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") >&2 || true; fail "repeat: the second install changed HOME"; }
    ! grep -q '^Herdr config:' <<<"$out" || fail "repeat: unexpected warning: $out"

    # (c) main advances to p2: the install follows it with no superproject commit, and a dirty,
    #     non-conflicting edit survives.
    git clone -q "$t/super.git" "$t/r3"
    run "$t/r3" "$t/h3" >/dev/null 2>&1
    printf '{"zoom":1.2}\n' >"$t/r3/config/herdr/user/settings.json"
    herdr_advance "$t" p2
    out="$(run "$t/r3" "$t/h3" 2>&1)"
    [ "$(git -C "$t/r3/config/herdr" rev-parse HEAD)" = "$p2" ] || fail "dirty: HEAD is not p2: $out"
    [ "$(cat "$t/h3/.config/herdr-app/settings.json")" = '{"zoom":1.2}' ] || fail "dirty: the edit was lost"
    [ "$(cat "$t/h3/.config/herdr-app/themes/x.json")" = t2 ] || fail "dirty: p2's theme is not linked"
    [ "$(cat "$t/h3/.config/herdr-app/mods/m/a.js")" = m2 ] || fail "dirty: p2's mod was not copied"

    # (d) main advances to p3 against a conflicting edit: the message, the checkout kept, the links resolve.
    herdr_advance "$t" p3
    out="$(run "$t/r3" "$t/h3" 2>&1)"
    grep -qxF 'Herdr config: commit or discard local edits in config/herdr, then rerun ./install.sh' <<<"$out" \
      || fail "conflict: no message: $out"
    [ "$(git -C "$t/r3/config/herdr" rev-parse HEAD)" = "$p2" ] || fail "conflict: HEAD moved"
    for l in settings.json themes/x.json layouts/x.json; do
      [ -e "$t/h3/.config/herdr-app/$l" ] || fail "conflict: $l does not resolve"
    done
    [ "$(cat "$t/h3/.config/herdr-app/settings.json")" = '{"zoom":1.2}' ] || fail "conflict: the edit was lost"

    # (f) Offline with a checkout ahead of the gitlink (r3 is at p2, the gitlink is p1): one notice, the
    #     checkout and the live edit kept (never rolled back to the gitlink), Herdr and other rows installed.
    git -C "$t/r3/config/herdr" checkout -q -- user/settings.json 2>/dev/null || true
    git -C "$t/r3/config/herdr" checkout -q "$p2"
    printf '{"zoom":1.2}\n' >"$t/r3/config/herdr/user/settings.json"
    git -C "$t/r3/config/herdr" remote set-url origin file:///nonexistent
    out="$(run "$t/r3" "$t/h3" 2>&1)"
    [ "$(grep -c '^Herdr config:' <<<"$out")" = 1 ] && grep -q '^Herdr config: could not update config/herdr (.*); kept the current checkout\.$' <<<"$out" \
      || fail "offline ahead: want one could-not-update notice, got: $out"
    [ "$(git -C "$t/r3/config/herdr" rev-parse HEAD)" = "$p2" ] || fail "offline ahead: HEAD moved"
    [ "$(cat "$t/h3/.config/herdr-app/settings.json")" = '{"zoom":1.2}' ] || fail "offline ahead: the live value changed"
    [ "$(cat "$t/h3/.config/herdr-app/mods/m/a.js")" = m2 ] || fail "offline ahead: the mod copy changed"
    [ "$(readlink "$t/h3/.plain")" = "$t/r3/config/plain.txt" ] || fail "offline ahead: other rows not installed"
    git -C "$t/r3/config/herdr" remote set-url origin "file://$t/herdr.git"

    # (g) The moved checkout is not a superproject change: git status is clean and add -A stages nothing.
    [ -z "$(git -C "$t/r3" status --porcelain)" ] || fail "status: the moved submodule shows: $(git -C "$t/r3" status --porcelain)"
    git -C "$t/r3" add -A
    [ "$(git -C "$t/r3" ls-files -s config/herdr | awk '{print $2}')" = "$p1" ] || fail "add -A staged the moved gitlink"
    git -C "$t/r3" commit -qam probe >/dev/null 2>&1 || true
    [ "$(git -C "$t/r3" rev-parse HEAD:config/herdr)" = "$p1" ] || fail "commit -a recorded the moved gitlink"

    # (e) uu's ready check ignores the submodule, and still refuses another tracked edit.
    zsh -c 'source "$1/config/zsh/uu.zsh"; _dot_configs_uu_ready "$2"' _ "$wt" "$t/r3" 2>/dev/null \
      || fail "uu: refused a repo whose only change is the submodule"
    printf 'x\n' >>"$t/r3/README.md"
    ! zsh -c 'source "$1/config/zsh/uu.zsh"; _dot_configs_uu_ready "$2"' _ "$wt" "$t/r3" 2>/dev/null \
      || fail "uu: accepted a repo with a tracked edit"
    echo "herdr install: ok"
  )
}

# install.sh keeps live Herdr values: settings.json and keys.json are read before the submodule
# step and written into config/herdr/user/ when they differ. No seed folder, no backup.
run_herdr_seed_smoke() {
  (
    set -euo pipefail
    local t out
    t="$(mktemp -d)"
    [ -n "$t" ] && [ -d "$t" ] || exit 1
    trap 'chmod -R u+rw "$t" 2>/dev/null; rm -rf "$t"' EXIT
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t.invalid \
      GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t.invalid
    export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
    export TMPDIR="$t/tmp"; mkdir -p "$TMPDIR"
    herdr_fixture "$t"
    fail() { echo "herdr seed: $*" >&2; exit 1; }
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    run() {
      repo_root="$1"; manifest="$1/config/manifest.tsv"; export HOME="$2"; mkdir -p "$HOME"
      herdr_install_prepare; validate_manifest; link_manifest_files; copy_manifest_files; herdr_install_report
    }
    live() { printf '%s\n' "$1/.config/herdr-app/$2"; }
    linked() { [ -L "$(live "$1" "$2")" ] && [ "$(readlink "$(live "$1" "$2")")" = "$3/config/herdr/user/$2" ]; }
    new() { git clone -q "$t/super.git" "$t/r$1"; mkdir -p "$t/h$1/.config/herdr-app"; }

    # A live regular settings.json at zoom 1.2 stays 1.2, now through the link.
    new 1; printf '{"zoom":1.2}\n' >"$(live "$t/h1" settings.json)"
    run "$t/r1" "$t/h1" >/dev/null 2>&1
    linked "$t/h1" settings.json "$t/r1" || fail "regular settings: not linked"
    [ "$(cat "$(live "$t/h1" settings.json)")" = '{"zoom":1.2}' ] || fail "regular settings: zoom 1.2 lost"
    # A live settings.json linked to an older checkout keeps its value too.
    new 2; mkdir -p "$t/old"; printf '{"zoom":1.2}\n' >"$t/old/settings.json"
    ln -s "$t/old/settings.json" "$(live "$t/h2" settings.json)"
    run "$t/r2" "$t/h2" >/dev/null 2>&1
    linked "$t/h2" settings.json "$t/r2" || fail "linked settings: not relinked"
    [ "$(cat "$(live "$t/h2" settings.json)")" = '{"zoom":1.2}' ] || fail "linked settings: zoom 1.2 lost"
    [ "$(cat "$t/old/settings.json")" = '{"zoom":1.2}' ] || fail "linked settings: the old target changed"
    # Live keys equal to Herdr's defaults: the tracked keymap wins.
    new 3; cp "$t/r3/config/herdr/data/herdr-default-keys.json" "$(live "$t/h3" keys.json)" 2>/dev/null \
      || cp "$t/herdr-src/data/herdr-default-keys.json" "$(live "$t/h3" keys.json)"
    run "$t/r3" "$t/h3" >/dev/null 2>&1
    linked "$t/h3" keys.json "$t/r3" || fail "default keys: not linked"
    cmp -s "$(live "$t/h3" keys.json)" "$t/herdr-src/user/keys.json" || fail "default keys: the keymap was replaced"
    # Live custom regular keys: the overrides merge over them (cmd-w becomes pane.close; nulls drop).
    new 4; printf '{"global":{"cmd-w":"tab.close","cmd-k":"mine","cmd-x":"app.quit"}}\n' >"$(live "$t/h4" keys.json)"
    run "$t/r4" "$t/h4" >/dev/null 2>&1
    linked "$t/h4" keys.json "$t/r4" || fail "custom keys: not linked"
    [ "$(jq -c -S . "$(live "$t/h4" keys.json)")" = '{"global":{"cmd-k":"mine","cmd-w":"pane.close"}}' ] \
      || fail "custom keys: got $(jq -c . "$(live "$t/h4" keys.json)")"
    # A linked keys.json with a rebinding keeps it across an install.
    new 5; run "$t/r5" "$t/h5" >/dev/null 2>&1
    jq '.global["cmd-alt-l"] = "app.help"' "$(live "$t/h5" keys.json)" >"$t/k" && cat "$t/k" >"$(live "$t/h5" keys.json)"
    run "$t/r5" "$t/h5" >/dev/null 2>&1
    [ "$(jq -r '.global["cmd-alt-l"]' "$(live "$t/h5" keys.json)")" = app.help ] || fail "linked keys: the rebinding was lost"
    # A linked file nobody edited follows an update; an edited one does not.
    new 7; run "$t/r7" "$t/h7" >/dev/null 2>&1; new 8; run "$t/r8" "$t/h8" >/dev/null 2>&1; printf '{"zoom":7}\n' >"$(live "$t/h8" settings.json)"
    herdr_advance "$t" p3; run "$t/r7" "$t/h7" >/dev/null 2>&1; run "$t/r8" "$t/h8" >/dev/null 2>&1
    [ "$(cat "$(live "$t/h7" settings.json)")" = '{"zoom":2}' ] || fail "unedited settings: the update was undone"
    [ "$(cat "$(live "$t/h8" settings.json)")" = '{"zoom":7}' ] || fail "edited settings: the update won"
    # An older install.sh wrote the old keymap back over a newer one: it still counts as unedited.
    git -C "$t/herdr-src" checkout -q p3; cp "$t/herdr-src/user/keys.json" "$t/k.old"; jq -c '.global["cmd-9"] = "tab.select:9"' "$t/k.old" >"$t/herdr-src/user/keys.json"; cp "$t/herdr-src/user/keys.json" "$t/k.new"
    git -C "$t/herdr-src" commit -qam p5; git -C "$t/herdr-src" push -q "$t/herdr.git" HEAD:refs/heads/main
    run "$t/r7" "$t/h7" >/dev/null 2>&1; cat "$t/k.old" >"$(live "$t/h7" keys.json)"; run "$t/r7" "$t/h7" >/dev/null 2>&1
    cmp -s "$(live "$t/h7" keys.json)" "$t/k.new" || fail "a restored old keymap was kept: $(cat "$(live "$t/h7" keys.json)")"
    # Something staged there is not thrown away.
    printf '{"zoom":9}\n' >"$t/r7/config/herdr/user/settings.json"; git -C "$t/r7/config/herdr" add user/settings.json
    git -C "$t/r7/config/herdr" show HEAD:user/settings.json >"$t/r7/config/herdr/user/settings.json"; run "$t/r7" "$t/h7" >/dev/null 2>&1
    [ "$(git -C "$t/r7/config/herdr" show :user/settings.json)" = '{"zoom":9}' ] || fail "a staged settings.json was lost"
    # A file that cannot be read: its link is skipped and the file is left as it was.
    new 6; printf '{"zoom":3}\n' >"$(live "$t/h6" settings.json)"; chmod 000 "$(live "$t/h6" settings.json)"
    out="$(run "$t/r6" "$t/h6" 2>&1)"
    chmod 644 "$(live "$t/h6" settings.json)"
    [ ! -L "$(live "$t/h6" settings.json)" ] && [ "$(cat "$(live "$t/h6" settings.json)")" = '{"zoom":3}' ] \
      || fail "unreadable settings: it was replaced"
    grep -q 'could not read' <<<"$out" || fail "unreadable settings: no message"
    # No seed folder, no temp file, no backup.
    [ -z "$(find "$TMPDIR" -mindepth 1 -print)" ] || fail "a temp file or seed folder was left: $(find "$TMPDIR" -mindepth 1 | head -3)"
    [ -z "$(find "$t" -name '*.bak*' -print)" ] || fail "a .bak file was made"
    echo "herdr seed: ok"
  )
}

# A Herdr failure never stops the install: a Herdr row that cannot be linked (here a regular file
# blocks ~/.config/herdr-app/layouts) gives one warning, and later rows and steps still run under
# set -e. herdr_step runs a Herdr step so its failure warns and the install goes on.
run_herdr_link_fail_smoke() (
  set -euo pipefail
  local t r h rc
  t="$(mktemp -d)"
  [ -n "$t" ] && [ -d "$t" ] || exit 1
  trap 'rm -rf "$t"' EXIT
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t.invalid \
    GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t.invalid
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
  export TMPDIR="$t/tmp"; mkdir -p "$TMPDIR"
  herdr_fixture "$t"
  fail() { echo "herdr link fail: $*" >&2; exit 1; }
  DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
  r="$t/r1"; h="$t/h1"
  git clone -q "$t/super.git" "$r"; git -C "$r" submodule update -q --init
  printf 'later\n' >"$r/config/later.txt"; printf 'link\tconfig/later.txt\t.later\n' >>"$r/config/manifest.tsv"
  mkdir -p "$h/.config/herdr-app"; printf 'blocker\n' >"$h/.config/herdr-app/layouts"
  # Errexit is off inside $(...), so run the steps in a plain subshell with set -e, as main runs them.
  set +e
  (
    set -e
    repo_root="$r"; manifest="$r/config/manifest.tsv"; export HOME="$h"
    herdr_step herdr_install_prepare
    validate_manifest
    link_manifest_files
    herdr_step copy_manifest_files
    herdr_step herdr_install_report
    echo "LATER STEP RAN"
  ) >"$t/log" 2>&1
  rc=$?
  set -e
  [ "$rc" = 0 ] || fail "the install stopped (exit $rc): $(tail -3 "$t/log")"
  [ "$(grep -c '^Warning: Herdr config: could not link' "$t/log" || true)" = 1 ] || fail "want one warning, got: $(cat "$t/log")"
  [ "$(readlink "$h/.later")" = "$r/config/later.txt" ] || fail "a later non-Herdr row was not linked"
  grep -qx 'LATER STEP RAN' "$t/log" || fail "a later step did not run"
  [ -f "$h/.config/herdr-app/layouts" ] && [ "$(cat "$h/.config/herdr-app/layouts")" = blocker ] || fail "the blocking file changed"
  [ -L "$h/.config/herdr-app/themes/x.json" ] && [ -L "$h/.config/herdr-app/settings.json" ] || fail "other Herdr rows were not linked"
  # herdr_step: a failing Herdr step warns once and the install goes on, under set -e.
  set +e
  ( set -e; broken_step() { return 3; }; herdr_step broken_step; echo "AFTER" ) >"$t/log2" 2>&1
  rc=$?
  set -e
  [ "$rc" = 0 ] && grep -qx AFTER "$t/log2" || fail "herdr_step: a failed step stopped the install"
  [ "$(grep -c '^Warning: Herdr:' "$t/log2" || true)" = 1 ] || fail "herdr_step: want one warning, got: $(cat "$t/log2")"
  echo "herdr link fail: ok"
)

# copy rows write and delete only inside ~/.config/herdr-app/mods/, physically: a linked mod folder or
# mods folder is refused and nothing outside is touched; a copy-manifest entry outside that folder is
# ignored and never deleted, even when its sha matches.
run_herdr_copy_boundary_smoke() (
  set -euo pipefail
  local t d state src out
  t="$(mktemp -d)"
  [ -n "$t" ] && [ -d "$t" ] || exit 1
  trap 'rm -rf "$t"' EXIT
  export HOME="$t/home"; mkdir -p "$HOME"
  DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
  repo_root="$t/repo"; manifest="$repo_root/config/manifest.tsv"
  src="$repo_root/config/herdr/mods/m"; mkdir -p "$src"; git -C "$repo_root" init -q
  printf 'new\n' >"$src/a.js"
  printf 'copy\tconfig/herdr/mods/m/a.js\t.config/herdr-app/mods/m/a.js\n' >"$manifest"
  state="$HOME/.local/state/dot-configs/copy-manifest"
  d="$HOME/.config/herdr-app/mods"
  fail() { echo "herdr copy boundary: $*" >&2; exit 1; }
  sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1"; else sha256sum "$1"; fi | cut -c1-64; }

  # 1. A mod folder that links to a folder outside: refused, and the outside file is untouched.
  mkdir -p "$t/outside" "$d"; printf 'theirs\n' >"$t/outside/a.js"; ln -s "$t/outside" "$d/m"
  out="$(copy_manifest_files 2>&1)" || true
  [ "$(cat "$t/outside/a.js")" = theirs ] || fail "linked mod folder: the outside file was overwritten"
  grep -q 'not inside ~/.config/herdr-app/mods' <<<"$out" || fail "linked mod folder: no warning: $out"
  ! grep -q "  $d/m/a.js\$" "$state" 2>/dev/null || fail "linked mod folder: the copy was recorded"
  # 2. The mods folder itself links outside: nothing is written there.
  rm "$d/m"; rmdir "$d"; mkdir -p "$t/outmods"; ln -s "$t/outmods" "$d"
  copy_manifest_files >/dev/null 2>&1 || true
  [ -z "$(find "$t/outmods" -mindepth 1 -print)" ] || fail "linked mods folder: a copy was written through it"
  rm "$d"; mkdir -p "$d"
  # 3. Forged state entries with matching shas: one outside, one inside mods through a linked folder.
  printf 'victim\n' >"$t/victim.txt"; mkdir -p "$t/outside2"; printf 'v2\n' >"$t/outside2/f.js"; ln -s "$t/outside2" "$d/x"
  mkdir -p "$(dirname "$state")"
  printf '%s  %s\n' "$(sha "$t/victim.txt")" "$t/victim.txt" "$(sha "$t/outside2/f.js")" "$d/x/f.js" >"$state"
  out="$(copy_manifest_files 2>&1)" || true
  [ -f "$t/victim.txt" ] || fail "forged entry outside: the file was deleted"
  [ -f "$t/outside2/f.js" ] || fail "forged entry through a linked folder: the file was deleted"
  [ "$(grep -c 'Ignored a copy-manifest entry' <<<"$out" || true)" = 2 ] || fail "forged entries: want two warnings, got: $out"
  ! grep -qE 'victim\.txt|/x/f\.js' "$state" || fail "forged entries stayed in the state file"
  [ -f "$d/m/a.js" ] && [ ! -L "$d/m/a.js" ] && [ "$(cat "$d/m/a.js")" = new ] || fail "the normal copy did not run"
  echo "herdr copy boundary: ok"
)

# A failed adoption never costs a live value: when the live settings.json or keys.json cannot be kept
# in config/herdr/user/ (a write error, no temp folder, keys that are not JSON), that destination is
# not linked and the live file stays byte-identical; the rest of the install goes on.
run_herdr_adopt_smoke() (
  set -euo pipefail
  local t out
  t="$(mktemp -d)"
  [ -n "$t" ] && [ -d "$t" ] || exit 1
  trap 'chmod -R u+rwx "$t" 2>/dev/null; rm -rf "$t"' EXIT
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t.invalid \
    GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t.invalid
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
  export TMPDIR="$t/tmp"; mkdir -p "$TMPDIR"
  herdr_fixture "$t"
  fail() { echo "herdr adopt: $*" >&2; exit 1; }
  DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
  run() {
    repo_root="$1"; manifest="$1/config/manifest.tsv"; export HOME="$2"; mkdir -p "$HOME"
    herdr_install_prepare; validate_manifest; link_manifest_files; copy_manifest_files; herdr_install_report
  }
  live() { printf '%s\n' "$1/.config/herdr-app/$2"; }
  kept() { local p; p="$(live "$1" "$2")"; [ -f "$p" ] && [ ! -L "$p" ] && [ "$(cat "$p")" = "$3" ]; }
  rest() { # the rest of the install still ran: a non-Herdr link and another Herdr link exist
    [ "$(readlink "$2/.plain")" = "$1/config/plain.txt" ] && [ -L "$(live "$2" themes/x.json)" ]; }
  warns() { grep -c "could not keep your live $2" <<<"$1" || true; }
  new() { git clone -q "$t/super.git" "$t/r$1"; git -C "$t/r$1" submodule update -q --init; mkdir -p "$t/h$1/.config/herdr-app"; }

  # 1. The write into config/herdr/user/ is denied.
  new 1; printf '{"zoom":9}\n' >"$(live "$t/h1" settings.json)"
  chmod 444 "$t/r1/config/herdr/user/settings.json"; chmod 555 "$t/r1/config/herdr/user"
  out="$(run "$t/r1" "$t/h1" 2>&1)" || fail "write denied: the install stopped: $out"
  chmod 755 "$t/r1/config/herdr/user"
  kept "$t/h1" settings.json '{"zoom":9}' || fail "write denied: the live settings.json was replaced"
  [ "$(warns "$out" settings.json)" = 1 ] || fail "write denied: want one warning, got: $out"
  rest "$t/r1" "$t/h1" || fail "write denied: the rest of the install did not run"

  # 2. No temp folder can be made.
  new 2; printf '{"zoom":9}\n' >"$(live "$t/h2" settings.json)"; printf '{"global":{"cmd-k":"mine"}}\n' >"$(live "$t/h2" keys.json)"
  out="$(TMPDIR="$t/no/such/dir" run "$t/r2" "$t/h2" 2>&1)" || fail "no temp folder: the install stopped: $out"
  kept "$t/h2" settings.json '{"zoom":9}' || fail "no temp folder: the live settings.json was replaced"
  kept "$t/h2" keys.json '{"global":{"cmd-k":"mine"}}' || fail "no temp folder: the live keys.json was replaced"
  [ "$(warns "$out" settings.json)" = 1 ] && [ "$(warns "$out" keys.json)" = 1 ] || fail "no temp folder: want one warning each, got: $out"
  rest "$t/r2" "$t/h2" || fail "no temp folder: the rest of the install did not run"

  # 3. Live keys.json is not JSON.
  new 3; printf '{not json\n' >"$(live "$t/h3" keys.json)"
  out="$(run "$t/r3" "$t/h3" 2>&1)" || fail "bad keys: the install stopped: $out"
  kept "$t/h3" keys.json '{not json' || fail "bad keys: the live keys.json was replaced"
  [ "$(warns "$out" keys.json)" = 1 ] || fail "bad keys: want one warning, got: $out"
  [ -L "$(live "$t/h3" settings.json)" ] || fail "bad keys: settings.json was not linked"
  rest "$t/r3" "$t/h3" || fail "bad keys: the rest of the install did not run"

  # 4. Live keys.json is a link to a file that is not JSON (no merge step runs for a link).
  new 4; mkdir -p "$t/old4"; printf '{not json\n' >"$t/old4/keys.json"; ln -s "$t/old4/keys.json" "$(live "$t/h4" keys.json)"
  out="$(run "$t/r4" "$t/h4" 2>&1)" || fail "bad linked keys: the install stopped: $out"
  [ "$(readlink "$(live "$t/h4" keys.json)")" = "$t/old4/keys.json" ] || fail "bad linked keys: the live link was replaced"
  [ "$(cat "$t/old4/keys.json")" = '{not json' ] || fail "bad linked keys: its target changed"
  [ "$(warns "$out" keys.json)" = 1 ] || fail "bad linked keys: want one warning, got: $out"
  cmp -s "$t/r4/config/herdr/user/keys.json" "$t/herdr-src/user/keys.json" || fail "bad linked keys: bad JSON was adopted"
  rest "$t/r4" "$t/h4" || fail "bad linked keys: the rest of the install did not run"

  # 5. Capture fails while live settings.json links into the submodule and main advances:
  #    the submodule must stay put, so the live bytes do not change behind the link.
  new 5; ln -s "$t/r5/config/herdr/user/settings.json" "$(live "$t/h5" settings.json)"
  herdr_advance "$t" p3
  out="$(TMPDIR="$t/no/such/dir" run "$t/r5" "$t/h5" 2>&1)" || fail "capture failed: the install stopped: $out"
  [ "$(cat "$(live "$t/h5" settings.json)")" = '{"zoom":1}' ] || fail "capture failed: the live settings changed to $(cat "$(live "$t/h5" settings.json)")"
  [ "$(git -C "$t/r5/config/herdr" rev-parse HEAD)" = "$(git -C "$t/herdr.git" rev-parse p1)" ] || fail "capture failed: the submodule advanced"
  [ "$(grep -c 'left config/herdr at its current checkout' <<<"$out" || true)" = 1 ] || fail "capture failed: want one hold warning, got: $out"
  rest "$t/r5" "$t/h5" || fail "capture failed: the rest of the install did not run"

  # 6. One live file cannot be read (keys.json) while settings.json links into the submodule and the
  #    main advances: the submodule stays put, and the unreadable file is left alone.
  new 6; ln -s "$t/r6/config/herdr/user/settings.json" "$(live "$t/h6" settings.json)"
  printf '{"global":{}}\n' >"$(live "$t/h6" keys.json)"; chmod 000 "$(live "$t/h6" keys.json)"
  herdr_advance "$t" p3
  out="$(run "$t/r6" "$t/h6" 2>&1)" || fail "unreadable keys: the install stopped: $out"
  chmod 644 "$(live "$t/h6" keys.json)"
  [ "$(cat "$(live "$t/h6" settings.json)")" = '{"zoom":1}' ] || fail "unreadable keys: the live settings changed to $(cat "$(live "$t/h6" settings.json)")"
  [ "$(git -C "$t/r6/config/herdr" rev-parse HEAD)" = "$(git -C "$t/herdr.git" rev-parse p1)" ] || fail "unreadable keys: the submodule advanced"
  kept "$t/h6" keys.json '{"global":{}}' || fail "unreadable keys: the live keys.json was replaced"
  [ "$(grep -c 'left config/herdr at its current checkout' <<<"$out" || true)" = 1 ] || fail "unreadable keys: want one hold warning, got: $out"
  rest "$t/r6" "$t/h6" || fail "unreadable keys: the rest of the install did not run"
  # 7. main drops user/: live settings.json and keys.json link into the submodule. The checkout must not
  #    move, or both live links would dangle; one hold line, and the live bytes stay.
  herdr_advance "$t" p4
  new 7; run "$t/r7" "$t/h7" >/dev/null 2>&1 || true
  git -C "$t/r7/config/herdr" checkout -q p1 2>/dev/null || true
  out="$(run "$t/r7" "$t/h7" 2>&1)" || fail "no user/: the install stopped: $out"
  [ "$(git -C "$t/r7/config/herdr" rev-parse HEAD)" = "$(git -C "$t/herdr.git" rev-parse p1)" ] || fail "no user/: the checkout moved to a main without user/"
  [ "$(cat "$(live "$t/h7" settings.json)")" = '{"zoom":1}' ] && [ -s "$(live "$t/h7" keys.json)" ] || fail "no user/: a live file was lost"
  [ "$(grep -c "main has no user/" <<<"$out" || true)" = 1 ] || fail "no user/: want one hold line, got: $out"
  herdr_advance "$t" p1

  # 8. Writing a live value back fails part-way: the captured value is kept in a folder the warning names.
  new 8; printf '{"zoom":8}\n' >"$(live "$t/h8" settings.json)"
  out="$(cat() { if [ "${2:-}" = "" ] && [ "${1:-}" != "" ] && [ "${1#*herdr-live}" != "$1" ]; then printf 'partial'; return 1; fi; command cat "$@"; }
         run "$t/r8" "$t/h8" 2>&1)" || fail "write fails: the install stopped: $out"
  local kept; kept="$(sed -n 's/.*your live values are kept in \(.*\)\.$/\1/p' <<<"$out" | head -1)"
  [ -n "$kept" ] && [ "$(command cat "$kept/settings.json" 2>/dev/null)" = '{"zoom":8}' ] || fail "write fails: the captured value was not kept: $out"
  rm -rf -- "$kept"
  echo "herdr adopt: ok"
)

# install.sh never installs Herdr: Apollo.app (a renamed copy, installed by hand) replaced it. It puts
# the Apollo Dock icon back on Apollo.app when re-signing or a copy removed it, and only warns on failure.
run_herdr_app_smoke() (
  set -euo pipefail
  local t out
  t="$(mktemp -d)"
  [ -n "$t" ] && [ -d "$t" ] || exit 1
  trap 'rm -rf "$t"' EXIT
  export HOME="$t/home"; mkdir -p "$HOME" "$t/bin" "$t/apps" "$t/repo/config/herdr/scripts"
  DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
  fail() { echo "herdr app: $*" >&2; exit 1; }
  is_macos() { return 0; }
  export APOLLO_APP_ROOTS="$t/apps"
  ! declare -F ensure_herdr >/dev/null || fail "install.sh still defines ensure_herdr"
  reset() { rm -f "$t/icon.log" "$t/check.ok" "$t/apply.fail"; }

  # Dock icon: a stub set-app-icon.sh that logs its arguments.
  repo_root="$t/repo"
  printf '#!/bin/sh\necho "$*" >>"%s/icon.log"\ncase "$*" in --check*) [ -f "%s/check.ok" ] ;; *) [ ! -f "%s/apply.fail" ] ;; esac\n' \
    "$t" "$t" "$t" >"$t/repo/config/herdr/scripts/set-app-icon.sh"; chmod +x "$t/repo/config/herdr/scripts/set-app-icon.sh"
  reset; apollo_dock_icon >/dev/null 2>&1; [ ! -s "$t/icon.log" ] || fail "no Apollo.app, yet the icon script ran"
  mkdir -p "$t/apps/Herdr.app"
  reset; apollo_dock_icon >/dev/null 2>&1; [ ! -s "$t/icon.log" ] || fail "only Herdr.app, yet the icon script ran"
  mkdir -p "$t/apps/Apollo.app"
  reset; out="$(apollo_dock_icon 2>&1)"
  [ "$(cat "$t/icon.log")" = "--check --app $t/apps/Apollo.app"$'\n'"--app $t/apps/Apollo.app" ] || fail "no custom icon: not applied ($(cat "$t/icon.log"))"
  reset; touch "$t/check.ok"; apollo_dock_icon >/dev/null 2>&1
  [ "$(cat "$t/icon.log")" = "--check --app $t/apps/Apollo.app" ] || fail "the icon was applied although it is set"
  reset; touch "$t/apply.fail"; out="$(apollo_dock_icon 2>&1)" || fail "an icon failure stopped the install"
  grep -q '^Warning:' <<<"$out" || fail "an icon failure gave no warning"
  reset; is_macos() { return 1; }; apollo_dock_icon >/dev/null 2>&1; [ ! -s "$t/icon.log" ] || fail "the icon script ran off macOS"
  echo "herdr app: ok"
)

# Herdr TUI (~/.config/herdr/config.toml): generated from the theme the Herdr app
# uses, linked only where nothing else is, never written through a link or alias.
# herdr_mux_prefix CONF: the prefix the last active `set -g prefix` line in a tmux or RMUX config sets.
herdr_mux_prefix() {
  # -o sets only an unset option, so it never overrides an earlier prefix.
  awk '($1 == "set" || $1 == "set-option") { i = 2; o = 0; while (i <= NF && $i ~ /^-/) { if ($i ~ /o/) o = 1; i++ }
         if ($i == "prefix" && !(o && p != "")) p = $(i + 1) }
       END { print p }' "$1"
}

run_herdr_tui_smoke() (
  set -euo pipefail
  local t out ino L D S F want
  t="$(mktemp -d)"
  [ -n "$t" ] && [ -d "$t" ] || exit 1
  trap 'rm -rf "$t"' EXIT
  fail() { echo "herdr tui: $*" >&2; exit 1; }
  DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
  real_repo="$repo_root"
  repo_root="$t/repo"; mkdir -p "$repo_root/config/herdr/themes"
  cp "$real_repo/config/herdr/themes/apollo.json" "$repo_root/config/herdr/themes/apollo.json"
  theme="$repo_root/config/herdr/themes/apollo.json"
  mkdir -p "$t/bin"
  stub() { printf '%s\n' '#!/usr/bin/env bash' 'printf "%s|%s\n" "${HERDR_CONFIG_PATH:-}" "$*" >>"$HERDR_STUB_LOG"' "$@" >"$t/bin/herdr"; chmod +x "$t/bin/herdr"; }
  export PATH="$t/bin:$PATH" HERDR_STUB_LOG="$t/herdr.log"
  unset HERDR_CONFIG_PATH
  fresh() { rm -rf "$t/home"; mkdir -p "$t/home"; export HOME="$t/home"
    L="$HOME/.config/herdr"; D="$L/config.toml"; S="$HOME/.local/state/dot-configs/herdr"; F="$S/config.toml"
    stub; : >"$HERDR_STUB_LOG"; }
  calls() { cat "$HERDR_STUB_LOG"; }
  warnings() { grep -c '^Warning:' <<<"$1" || true; }

  # (1) The generator: colors come from the app theme, nothing else; strict hex.
  fresh; mkdir -p "$t/gen"
  herdr_tui_generate "$theme" "$t/gen/config.toml" || fail "the generator failed on the app theme"
  python3 -I - "$t/gen/config.toml" "$theme" <<'PYT'
import json, re, sys, tomllib
cfg = tomllib.load(open(sys.argv[1], "rb"))
th = json.load(open(sys.argv[2]))
c, a = th["colors"], th["ansi"]
want = {"accent": c["accent"], "panel_bg": c["chrome"], "sidebar_bg": c["chrome"],
        "active_row_bg": c["surface"], "selection_bg": c["selected"], "surface0": c["selected"],
        "surface1": c["hover"], "surface_dim": c["surface"], "overlay0": c["dim"], "overlay1": c["muted"],
        "text": c["foreground"], "subtext0": c["muted"], "mauve": a[5], "green": c["done"],
        "yellow": c["working"], "peach": c["accent"], "red": c["blocked"], "blue": a[4], "teal": a[6]}
assert cfg["theme"]["custom"] == want, (cfg["theme"]["custom"], want)
assert cfg["onboarding"] is False
assert cfg["theme"]["name"] == "gruvbox" and cfg["theme"]["auto_switch"] is False
ui = cfg["ui"]
assert ui == {"status_indicators": "dots", "tab_bar_position": "bottom", "pane_outer_borders": False,
              "pane_gaps": False, "tab_bar_right": [{"type": "zoom"}, {"type": "datetime", "format": "%H:%M"}],
              "sidebar_start_collapsed": True, "sidebar_collapsed_mode": "hidden",
              "prompt_new_tab_name": False}, ui
# The tmux / RMUX keymap (wiki/Herdr.md): prefix C-q, the same keys as config/tmux/tmux.conf.
keys = {"prefix": "ctrl+q", "reload_config": "prefix+r", "resize_mode": "prefix+shift+r",
        "split_vertical": "prefix+|", "split_horizontal": "prefix+minus", "copy_mode": ["prefix+v", "prefix+["],
        "rename_tab": ["prefix+n", "prefix+,"], "next_tab": "prefix+right", "previous_tab": ["prefix+left", "prefix+p"],
        "last_pane": ["prefix+tab", "prefix+;"], "cycle_pane_next": "prefix+o",
        "open_notification_target": "prefix+shift+o",
        "resize_pane_left": "prefix+H", "resize_pane_down": "prefix+J", "resize_pane_up": "prefix+K",
        "resize_pane_right": "prefix+L", "swap_pane_left": "prefix+alt+h", "swap_pane_down": "prefix+alt+j",
        "swap_pane_up": "prefix+alt+k", "swap_pane_right": "prefix+alt+l", "detach": "prefix+d",
        "close_tab": ["prefix+&", "prefix+shift+x"], "rename_workspace": ["prefix+$", "prefix+shift+w"],
        "workspace_picker": ["prefix+w", "prefix+s"], "settings": "prefix+shift+s"}
assert cfg["keys"] == keys, cfg["keys"]
# apollo (the herdr fork that changes only the UX) reads its new keys from [apollo.ui] in this same
# file; stock herdr ignores the whole [apollo] table and keeps every other setting.
ap = cfg["apollo"]
assert set(ap) == {"ui"}, ap
u = ap["ui"]
assert u["host_hyperlinks"] == "always" and u["link_detect"] == "urls_and_paths" and u["host_cwd"] == "osc7", u
assert u["tab_label"] == " {icon} {name}{zoom} " and u["tab_zoom_text"] == " ZOOM", u
assert u["tab_caps"] == ["", ""] and u["tab_separator"] == " " and u["tab_bar_new_tab_button"] is False, u
assert u["tab_bar_left"] == [{"type": "session", "pad": 1, "fg": c["chrome"], "bg": c["accent"], "bold": True}], u
assert u["tab_bar_right"] == [{"type": "prefix", "text": "PREFIX", "fg": c["muted"], "bg": c["chrome"]},
                              {"type": "datetime", "format": "%H:%M", "pad": 1, "fg": c["muted"], "bg": c["chrome"]}], u
assert u["tab_icons"] == {"claude": "", "copilot": "", "default": ""}, u
st = u["tab_style"]
assert st == {"active": {"fg": c["chrome"], "bg": a[4], "bold": True}, "inactive": {"fg": c["dim"], "bg": c["chrome"]},
              "activity": {"fg": c["blocked"], "bg": c["chrome"], "bold": True},
              "bell": {"fg": c["chrome"], "bg": c["blocked"], "bold": True}}, st
assert set(u) == {"host_hyperlinks", "link_detect", "host_cwd", "tab_label", "tab_zoom_text", "tab_caps", "tab_separator",
                  "tab_bar_new_tab_button", "tab_bar_left", "tab_bar_right", "tab_icons", "tab_style"}, set(u)
# Nothing apollo adds lives inside herdr's own tables, where stock herdr would reject it.
assert not any(k.startswith("apollo") or k.startswith("tab_style") or k == "host_hyperlinks" for k in cfg["ui"]), cfg["ui"]
assert set(cfg) == {"onboarding", "ui", "keys", "theme", "apollo"} and set(cfg["theme"]) == {"name", "auto_switch", "custom"}
PYT
  # The herdr prefix is the tmux and RMUX prefix.
  for f in config/tmux/tmux.conf config/rmux/rmux.conf; do
    [ "$(herdr_mux_prefix "$real_repo/$f")" = C-q ] || fail "$f no longer uses prefix C-q; update the Herdr TUI keymap with it"
  done
  printf '%s\n' 'set -g prefix C-q' 'set -go prefix C-a' >"$t/gen/mux.conf"
  [ "$(herdr_mux_prefix "$t/gen/mux.conf")" = C-q ] || fail "the prefix check let -o override the prefix"
  for last in 'set -g prefix C-a' 'set-option -g prefix C-a' 'set -gq prefix C-a'; do
    printf '%s\n' 'set -g prefix C-q' '# set -g prefix C-b' "$last" >"$t/gen/mux.conf"
    [ "$(herdr_mux_prefix "$t/gen/mux.conf")" = C-a ] || fail "the prefix check missed: $last"
  done
  # (1b) Settings-owned values (Herdr's Settings screen writes these through the link) come from LIVE,
  # read as TOML: CRLF, comments, spacing and a header comment do not hide a value.
  printf '%s\r\n' 'onboarding = false' '' '[ui]' 'status_indicators = "symbols"' 'tab_bar_position = "top"' \
    '' '[theme] # mine' '  name="nord"   # base' 'auto_switch = true' '' '[ui.sound]' 'enabled = false' \
    '' '[ui.toast]' 'delivery = "terminal"' '' '[keys]' 'prefix = "ctrl+a"' >"$t/gen/live.toml"
  herdr_tui_generate "$theme" "$t/gen/kept.toml" "$t/gen/live.toml" || fail "the generator refused valid Settings values"
  python3 -I - "$t/gen/kept.toml" <<'PYT'
import sys, tomllib
cfg = tomllib.load(open(sys.argv[1], "rb"))
assert cfg["ui"]["status_indicators"] == "symbols" and cfg["theme"]["name"] == "nord", cfg
assert cfg["theme"]["auto_switch"] is True, cfg
assert cfg["ui"]["sound"] == {"enabled": False} and cfg["ui"]["toast"] == {"delivery": "terminal"}, cfg
# Only the Settings values are kept: the repo still owns the layout and the keymap.
assert cfg["ui"]["tab_bar_position"] == "bottom" and cfg["keys"]["prefix"] == "ctrl+q", cfg
PYT
  # A look-alike line inside a multiline string is not a value.
  printf '%s\n' '[ui]' 'note = """' '[ui.sound]' 'enabled = true' '"""' '[ui.sound]' 'enabled = false' >"$t/gen/live.toml"
  herdr_tui_generate "$theme" "$t/gen/kept.toml" "$t/gen/live.toml" || fail "the generator refused a multiline string"
  python3 -I -c 'import sys, tomllib; assert tomllib.load(open(sys.argv[1], "rb"))["ui"]["sound"] == {"enabled": False}' \
    "$t/gen/kept.toml" || fail "a value inside a string was read as a Setting"
  # Settings values are optional: no sound or toast line in LIVE writes no [ui.sound] or [ui.toast].
  printf '%s\n' '[ui]' 'status_indicators = "dots"' >"$t/gen/live.toml"
  herdr_tui_generate "$theme" "$t/gen/kept.toml" "$t/gen/live.toml" || fail "the generator refused a partial LIVE"
  ! grep -Eq '^\[ui\.(sound|toast)\]' "$t/gen/kept.toml" || fail "the generator invented a sound or toast section"
  # A value outside the set Herdr's Settings screen writes, or a LIVE that is not TOML: refuse, OUT untouched.
  printf 'keep\n' >"$t/gen/config.toml"
  for bad in indicator theme auto sound toast twice broken array; do
    case "$bad" in
      indicator) printf '%s\n' '[ui]' 'status_indicators = "stars"' ;;
      theme) printf '%s\n' '[theme]' 'name = "my-own"' ;;
      auto) printf '%s\n' '[theme]' 'auto_switch = "yes"' ;;
      sound) printf '%s\n' '[ui.sound]' 'enabled = "true"' ;;
      toast) printf '%s\n' '[ui.toast]' 'delivery = "popup"' ;;
      twice) printf '%s\n' '[ui]' 'status_indicators = "dots"' 'status_indicators = "symbols"' ;;
      broken) printf '%s\n' '[ui' 'status_indicators = "dots"' ;;
      array) printf '%s\n' '[[ui.sound]]' 'enabled = false' ;;
    esac >"$t/gen/live.toml"
    ! herdr_tui_generate "$theme" "$t/gen/config.toml" "$t/gen/live.toml" 2>/dev/null \
      || fail "the generator accepted a bad Settings value ($bad)"
    [ "$(cat "$t/gen/config.toml")" = keep ] || fail "a refused Settings value ($bad) changed the output"
  done
  # An unreadable LIVE is not an absent one.
  printf '%s\n' '[theme]' 'name = "nord"' >"$t/gen/live.toml"; chmod 000 "$t/gen/live.toml"
  if [ ! -r "$t/gen/live.toml" ]; then
    ! herdr_tui_generate "$theme" "$t/gen/config.toml" "$t/gen/live.toml" 2>/dev/null || fail "the generator read past an unreadable LIVE"
  fi
  chmod 644 "$t/gen/live.toml"
  # A failed write in the middle of the file fails the generator (no partial config).
  printf '%s\n' '[ui.sound]' 'enabled = false' >"$t/gen/live.toml"
  ( printf() { return 1; }; ! herdr_tui_generate "$theme" "$t/gen/part.toml" "$t/gen/live.toml" ) \
    || fail "the generator hid a failed write"
  sed -n '/^herdr_tui_generate()/,/^}/p' install.sh | grep -Eiq '#[0-9a-f]{3,8}\b' && fail "the generator holds a color literal"
  printf 'keep\n' >"$t/gen/config.toml"
  for bad in missing word newline multi; do
    case "$bad" in
      multi) { echo '{}'; cat "$theme"; } ;;
      missing) jq 'del(.colors.hover)' "$theme" ;;
      word) jq '.colors.hover = "grey"' "$theme" ;;
      newline) jq '.colors.hover = "#112233\n"' "$theme" ;;
    esac >"$t/bad.json"
    ! herdr_tui_generate "$t/bad.json" "$t/gen/config.toml" 2>/dev/null || fail "the generator accepted a $bad color"
    [ "$(cat "$t/gen/config.toml")" = keep ] || fail "a failed generation ($bad) changed the output"
  done

  # (2) A fresh install: state file + link, checked then reloaded; a rerun calls herdr zero times.
  fresh
  out="$(herdr_tui_install 2>&1)" || fail "install failed: $out"
  [ -f "$F" ] && [ ! -L "$F" ] && [ "$(readlink "$D")" = "$F" ] || fail "fresh install did not link $D to $F"
  [ "$(stat -f '%Lp' "$F" 2>/dev/null || stat -c '%a' "$F")" = 644 ] || fail "the state file is not 0644"
  [ "$(calls | sed 's#^.*/\.config\.toml\.[^|]*|#TMP|#')" = "TMP|config check"$'\n'"|server reload-config" ] \
    || fail "fresh install calls: $(calls)"
  : >"$HERDR_STUB_LOG"; ino="$(ls -i "$F" | awk '{print $1}')"
  out="$(herdr_tui_install 2>&1)"
  [ ! -s "$HERDR_STUB_LOG" ] && [ -z "$out" ] && [ "$(ls -i "$F" | awk '{print $1}')" = "$ino" ] \
    || fail "an unchanged rerun rewrote, reloaded or printed: $out $(calls)"
  # A theme change regenerates and reloads through the same link.
  jq '.colors.hover = "#010203"' "$theme" >"$t/th" && mv "$t/th" "$theme"
  : >"$HERDR_STUB_LOG"; herdr_tui_install >/dev/null 2>&1
  grep -q '"#010203"' "$F" && [ "$(wc -l <"$HERDR_STUB_LOG" | tr -d ' ')" = 2 ] || fail "a theme change was not applied: $(calls)"
  cp "$real_repo/config/herdr/themes/apollo.json" "$theme"

  # (3) Anything already at DEST is kept byte for byte, one warning, zero herdr calls, no state written.
  for kind in file comments fifo foreign relative newline folder; do
    fresh; mkdir -p "$L"
    case "$kind" in
      file) printf 'onboarding = false\n[ui]\nstatus_indicators = "symbols"\n' >"$D" ;;
      comments) printf '# my keys\n' >"$D" ;;
      fifo) mkfifo "$D" ;;
      foreign) ln -s "$t/elsewhere.toml" "$D" ;;
      relative) mkdir -p "$S"; printf 'mine = true\n' >"$F"; ln -s ../../.local/state/dot-configs/herdr/config.toml "$D" ;;
      newline) mkdir -p "$S"; printf 'mine = true\n' >"$F"
        # macOS ln drops a trailing newline from the target; os.symlink keeps it.
        python3 -I -c 'import os, sys; os.symlink(sys.argv[1] + "\n", sys.argv[2])' "$F" "$D" ;;
      folder) mkdir "$D" ;;
    esac
    [ -f "$D" ] && cat "$D" >"$t/before" || : >"$t/before"
    out="$(herdr_tui_install 2>&1)" || fail "$kind: install failed"
    case "$kind" in
      file|comments) [ -f "$D" ] && [ ! -L "$D" ] && cmp -s "$D" "$t/before" ;;
      fifo) [ -p "$D" ] ;;
      foreign) [ "$(readlink "$D")" = "$t/elsewhere.toml" ] ;;
      relative) [ "$(readlink "$D")" = ../../.local/state/dot-configs/herdr/config.toml ] && [ "$(cat "$F")" = 'mine = true' ] ;;
      newline) [ "$(readlink -n "$D"; echo x)" = "$F"$'\n'x ] && [ "$(cat "$F")" = 'mine = true' ] ;;
      folder) [ -d "$D" ] && [ -z "$(ls -A "$D")" ] ;;
    esac || fail "$kind: DEST or its target changed"
    [ "$(warnings "$out")" = 1 ] && grep -q "kept $D" <<<"$out" || fail "$kind: expected one kept warning: $out"
    [ ! -s "$HERDR_STUB_LOG" ] || fail "$kind: called herdr"
    case "$kind" in relative|newline) ;; *) [ ! -e "$F" ] || fail "$kind: wrote the state file" ;; esac
  done

  # (4) Aliased folders: the user's bytes survive, one warning, no state, no herdr call.
  for kind in live-to-state state-to-live dangling-live config-to-state state-file-link state-file-folder; do
    fresh
    case "$kind" in
      live-to-state) mkdir -p "$S" "$HOME/.config"; printf 'mine = 1\n' >"$S/config.toml"; ln -s "$S" "$L" ;;
      state-to-live) mkdir -p "$L" "$(dirname "$S")"; printf 'mine = 1\n' >"$D"; ln -s "$L" "$S" ;;
      dangling-live) mkdir -p "$HOME/.config"; ln -s "$S" "$L" ;;
      config-to-state) mkdir -p "$HOME/.local/state/dot-configs/herdr"; printf 'mine = 1\n' >"$HOME/.local/state/dot-configs/herdr/config.toml"
        ln -s "$HOME/.local/state/dot-configs" "$HOME/.config" ;;
      state-file-link) mkdir -p "$S" "$L"; ln -s "$t/target.toml" "$F"; printf 'mine = 1\n' >"$t/target.toml" ;;
      state-file-folder) mkdir -p "$F" "$L" ;;
    esac
    { find "$HOME" -print; [ ! -e "$t/target.toml" ] || echo "$t/target.toml"; } | LC_ALL=C sort | while IFS= read -r p; do
      if [ -L "$p" ]; then echo "L $p $(readlink "$p")"; elif [ -f "$p" ]; then echo "F $p $(cat "$p")"; else echo "D $p"; fi
    done >"$t/tree.before"
    out="$(herdr_tui_install 2>&1)" || fail "$kind: install failed"
    { find "$HOME" -print; [ ! -e "$t/target.toml" ] || echo "$t/target.toml"; } | LC_ALL=C sort | while IFS= read -r p; do
      if [ -L "$p" ]; then echo "L $p $(readlink "$p")"; elif [ -f "$p" ]; then echo "F $p $(cat "$p")"; else echo "D $p"; fi
    done >"$t/tree.after"
    cmp -s "$t/tree.before" "$t/tree.after" || fail "$kind: HOME changed: $(diff "$t/tree.before" "$t/tree.after")"
    [ "$(warnings "$out")" = 1 ] || fail "$kind: expected one warning: $out"
    [ ! -s "$HERDR_STUB_LOG" ] || fail "$kind: called herdr"
    rm -f "$t/target.toml"
  done

  # (4c) A linked folder whose physical path differs only by a trailing newline is still a link.
  fresh; mkdir -p "$HOME/.local/state/dot-configs/herdr"$'\n' "$HOME/.config"
  ln -s "$HOME/.local/state/dot-configs/herdr"$'\n' "$S"
  out="$(herdr_tui_install 2>&1)"
  [ ! -e "$HOME/.local/state/dot-configs/herdr"$'\n'/config.toml ] && [ ! -e "$D" ] && [ ! -L "$D" ] && [ "$(warnings "$out")" = 1 ] \
    || fail "a newline-named link target was accepted: $out"
  [ ! -s "$HERDR_STUB_LOG" ] || fail "newline alias: called herdr"
  # (4d) DEST turns into a foreign link while install runs: no herdr call, one warning, the link stays.
  fresh
  mv() { command mv "$@"; mkdir -p "$L"; command ln -s "$t/foreign.toml" "$D"; }
  out="$(herdr_tui_install 2>&1)"; unset -f mv
  [ "$(readlink "$D")" = "$t/foreign.toml" ] && ! grep -q -e "^$D|" -e reload-config "$HERDR_STUB_LOG" && [ "$(warnings "$out")" = 1 ] \
    || fail "a DEST that changed during install was checked or reloaded: $(calls) / $out"
  # (4f) Fixing the mode never touches another name for the same file (a hard link keeps its mode).
  fresh; herdr_tui_install >/dev/null 2>&1; chmod 600 "$F"; command ln "$F" "$t/backup.toml"; : >"$HERDR_STUB_LOG"
  herdr_tui_install >/dev/null 2>&1
  [ "$(stat -f '%Lp' "$t/backup.toml" 2>/dev/null || stat -c '%a' "$t/backup.toml")" = 600 ] || fail "a hard link to the state file had its mode changed"
  [ "$(stat -f '%Lp' "$F" 2>/dev/null || stat -c '%a' "$F")" = 644 ] && [ ! -s "$HERDR_STUB_LOG" ] || fail "hard link: state not 0644, or reloaded"
  rm -f "$t/backup.toml"
  # (4g) A mode that cannot be fixed warns (macOS: a locked file).
  if command -v chflags >/dev/null 2>&1; then
    fresh; herdr_tui_install >/dev/null 2>&1; chmod 666 "$F"; chflags uchg "$F"
    out="$(herdr_tui_install 2>&1)"; chflags nouchg "$F"
    [ "$(warnings "$out")" = 1 ] || fail "a locked state file was not reported: $out"
  fi
  # (4e) An unchanged state file converges to 0644.
  fresh; herdr_tui_install >/dev/null 2>&1; chmod 666 "$F"; : >"$HERDR_STUB_LOG"
  herdr_tui_install >/dev/null 2>&1
  [ "$(stat -f '%Lp' "$F" 2>/dev/null || stat -c '%a' "$F")" = 644 ] || fail "an unchanged state file kept mode $(stat -f '%Lp' "$F")"
  [ ! -s "$HERDR_STUB_LOG" ] || fail "a mode-only fix reloaded Herdr"

  # (4b) A symlinked $HOME is the trusted anchor: the TUI installs, and a copy row under a
  # fresh home is still accepted (copy_dest_ok behavior unchanged).
  rm -rf "$t/realhome" "$t/home"; mkdir -p "$t/realhome"; ln -s "$t/realhome" "$t/home"; export HOME="$t/home"
  L="$HOME/.config/herdr"; D="$L/config.toml"; S="$HOME/.local/state/dot-configs/herdr"; F="$S/config.toml"; stub; : >"$HERDR_STUB_LOG"
  out="$(herdr_tui_install 2>&1)"
  [ "$(readlink "$D")" = "$F" ] && [ -f "$F" ] || fail "a symlinked HOME was refused: $out"
  copy_dest_ok "$HOME/.config/herdr-app/mods/apollo-tabs/main.js" || fail "copy_dest_ok refused a copy row under a symlinked HOME"
  rm -f "$t/home"

  # (5) Missing or broken theme: one warning; an existing state file, link and server stay as they are.
  fresh; herdr_tui_install >/dev/null 2>&1; cp "$F" "$t/state.before"; : >"$HERDR_STUB_LOG"
  jq '.colors.hover = "nope"' "$real_repo/config/herdr/themes/apollo.json" >"$theme"
  out="$(herdr_tui_install 2>&1)" || fail "a broken theme failed the install"
  [ "$(warnings "$out")" = 1 ] && cmp -s "$F" "$t/state.before" && [ "$(readlink "$D")" = "$F" ] && [ ! -s "$HERDR_STUB_LOG" ] \
    || fail "a broken theme changed state or called herdr: $out"
  rm -f "$theme"
  out="$(herdr_tui_install 2>&1)" || fail "a missing theme failed the install"
  [ "$(warnings "$out")" = 1 ] && cmp -s "$F" "$t/state.before" || fail "a missing theme changed state: $out"
  cp "$real_repo/config/herdr/themes/apollo.json" "$theme"

  # (5b) A Settings change in the live file survives install, and only that change: one rewrite, one reload.
  fresh; herdr_tui_install >/dev/null 2>&1
  sed -i.tmp 's/^status_indicators = "dots"$/status_indicators = "symbols"/' "$F"; rm -f "$F.tmp"
  : >"$HERDR_STUB_LOG"; out="$(herdr_tui_install 2>&1)"
  grep -qx 'status_indicators = "symbols"' "$F" && [ ! -s "$HERDR_STUB_LOG" ] && [ -z "$out" ] \
    || fail "a Settings change was reverted, or reloaded for nothing: $(calls) / $out"
  # A refused Settings value keeps the live file, warns once, calls herdr zero times.
  sed -i.tmp 's/^status_indicators = "symbols"$/status_indicators = "stars"/' "$F"; rm -f "$F.tmp"
  cp "$F" "$t/state.before"; : >"$HERDR_STUB_LOG"; out="$(herdr_tui_install 2>&1)" || fail "a bad Settings value failed install"
  cmp -s "$F" "$t/state.before" && [ "$(warnings "$out")" = 1 ] && [ ! -s "$HERDR_STUB_LOG" ] \
    || fail "a bad Settings value changed state or called herdr: $(calls) / $out"

  # (5c) A Settings save while install runs is kept, not replaced; the next run picks it up.
  fresh; herdr_tui_install >/dev/null 2>&1
  jq '.colors.hover = "#010203"' "$theme" >"$t/th" && mv "$t/th" "$theme"
  stub '[ "$1" = config ] && printf "%s\n" "" "[ui.sound]" "enabled = false" >>"$HOME/.config/herdr/config.toml"; exit 0'
  : >"$HERDR_STUB_LOG"; out="$(herdr_tui_install 2>&1)"
  grep -qx 'enabled = false' "$F" && [ "$(warnings "$out")" = 1 ] && ! grep -q reload-config "$HERDR_STUB_LOG" \
    || fail "a Settings save during install was lost: $out"
  stub; out="$(herdr_tui_install 2>&1)"
  grep -q '"#010203"' "$F" && grep -qx 'enabled = false' "$F" || fail "the next run lost the save or the theme: $out"
  cp "$real_repo/config/herdr/themes/apollo.json" "$theme"
  # The generated file comes from the same snapshot install compares: a save made after the snapshot
  # and undone before the compare is never mixed in.
  fresh; herdr_tui_install >/dev/null 2>&1
  sed -i.tmp 's/^name = "gruvbox"$/name = "nord"/' "$F"; rm -f "$F.tmp"
  jq '.colors.hover = "#010203"' "$theme" >"$t/th" && mv "$t/th" "$theme"
  eval "herdr_tui_generate_real() $(declare -f herdr_tui_generate | tail -n +2)"
  herdr_tui_generate() { sed -i.tmp 's/^name = "nord"$/name = "vesper"/' "$F"; rm -f "$F.tmp"; herdr_tui_generate_real "$@"; }
  stub '[ "$1" = config ] && sed -i.tmp "s/^name = \"vesper\"$/name = \"nord\"/" "$HOME/.local/state/dot-configs/herdr/config.toml" && rm -f "$HOME/.local/state/dot-configs/herdr/config.toml.tmp"; exit 0'
  out="$(herdr_tui_install 2>&1)"
  eval "herdr_tui_generate() $(declare -f herdr_tui_generate_real | tail -n +2)"; unset -f herdr_tui_generate_real; stub
  grep -qx 'name = "nord"' "$F" && grep -q '"#010203"' "$F" || fail "a save outside the snapshot leaked in: $(grep '^name' "$F") / $out"
  cp "$real_repo/config/herdr/themes/apollo.json" "$theme"
  # New bytes are always checked, even if the live file briefly matches the new config while install runs.
  fresh; herdr_tui_install >/dev/null 2>&1; chmod 600 "$F"
  jq '.colors.hover = "#010203"' "$theme" >"$t/th" && mv "$t/th" "$theme"
  : >"$HERDR_STUB_LOG"; herdr_tui_install >/dev/null 2>&1
  grep -q '"#010203"' "$F" && grep -q '|config check' "$HERDR_STUB_LOG" || fail "new bytes were installed without a check: $(calls)"
  cp "$real_repo/config/herdr/themes/apollo.json" "$theme"
  # An unreadable state file is kept: one warning, no herdr call.
  fresh; herdr_tui_install >/dev/null 2>&1; chmod 000 "$F"
  if [ ! -r "$F" ]; then
    : >"$HERDR_STUB_LOG"; out="$(herdr_tui_install 2>&1)"
    [ "$(warnings "$out")" = 1 ] && [ ! -s "$HERDR_STUB_LOG" ] || fail "an unreadable state file was replaced: $(calls) / $out"
  fi
  chmod 644 "$F"
  # Herdr's own state (the saved sidebar choice) is never touched.
  fresh; mkdir -p "$HOME/.local/state/herdr/client-shell"
  printf '{"sidebar_collapsed":false}\n' >"$HOME/.local/state/herdr/client-shell/local-0.json"
  herdr_tui_install >/dev/null 2>&1; herdr_tui_install >/dev/null 2>&1
  [ "$(cat "$HOME/.local/state/herdr/client-shell/local-0.json")" = '{"sidebar_collapsed":false}' ] \
    && [ "$(find "$HOME/.local/state/herdr" | wc -l | tr -d ' ')" = 3 ] || fail "install touched Herdr's own state"

  # (5d) The check accepts exactly stock herdr's one [apollo] report: anything else blocks the new bytes.
  for case in apollo-only other-too; do
    fresh; herdr_tui_install >/dev/null 2>&1; cp "$F" "$t/state.before"
    jq '.colors.hover = "#010203"' "$theme" >"$t/th" && mv "$t/th" "$theme"
    if [ "$case" = apollo-only ]; then
      stub 'if [ "$1" = config ]; then printf "%s\n" "config: issues found" "unknown config section [apollo]; ignoring section"; exit 1; fi; exit 0'
    else
      stub 'if [ "$1" = config ]; then printf "%s\n" "config: issues found" "unknown config section [apollo]; ignoring section" "unknown config key ui.x; ignoring key"; exit 1; fi; exit 0'
    fi
    : >"$HERDR_STUB_LOG"; out="$(herdr_tui_install 2>&1)"
    case "$case" in
      apollo-only) grep -q '"#010203"' "$F" && grep -q 'server reload-config' "$HERDR_STUB_LOG" \
        || fail "the [apollo] report alone blocked the config: $out" ;;
      other-too) cmp -s "$F" "$t/state.before" && [ "$(warnings "$out")" = 1 ] \
        || fail "another issue next to [apollo] was accepted: $out" ;;
    esac
    cp "$real_repo/config/herdr/themes/apollo.json" "$theme"
  done
  # (5e) The same report with any exit code but 1 is a real failure, at both checks.
  for code in 2 137; do
    fresh; herdr_tui_install >/dev/null 2>&1; cp "$F" "$t/state.before"
    jq '.colors.hover = "#010203"' "$theme" >"$t/th" && mv "$t/th" "$theme"
    stub "if [ \"\$1\" = config ]; then printf '%s\\n' 'config: issues found' 'unknown config section [apollo]; ignoring section'; exit $code; fi; exit 0"
    : >"$HERDR_STUB_LOG"; out="$(herdr_tui_install 2>&1)"
    cmp -s "$F" "$t/state.before" && ! grep -q 'server reload-config' "$HERDR_STUB_LOG" \
      || fail "the [apollo] report with exit $code replaced the config: $out"
    cp "$real_repo/config/herdr/themes/apollo.json" "$theme"
  done
  # (5f) A recreated link to an unchanged state file goes through the reload check: the [apollo]
  # report alone reloads, and another issue next to it does not.
  for case in apollo-only other-too; do
    stub; fresh; herdr_tui_install >/dev/null 2>&1; rm "$HOME/.config/herdr/config.toml"
    if [ "$case" = apollo-only ]; then
      stub 'if [ "$1" = config ]; then printf "%s\n" "config: issues found" "unknown config section [apollo]; ignoring section"; exit 1; fi; exit 0'
    else
      stub 'if [ "$1" = config ]; then printf "%s\n" "config: issues found" "unknown config section [apollo]; ignoring section" "unknown config key ui.x; ignoring key"; exit 1; fi; exit 0'
    fi
    : >"$HERDR_STUB_LOG"; out="$(herdr_tui_install 2>&1)"
    grep -q '|config check' "$HERDR_STUB_LOG" || fail "a recreated link skipped the reload check: $(calls)"
    case "$case" in
      apollo-only) grep -q 'server reload-config' "$HERDR_STUB_LOG" || fail "the [apollo] report alone blocked the reload: $out" ;;
      other-too) ! grep -q 'server reload-config' "$HERDR_STUB_LOG" && [ "$(warnings "$out")" = 1 ] \
        || fail "another issue next to [apollo] still reloaded: $out" ;;
    esac
  done
  stub

  # (6) Reload rules: a config herdr rejects is never installed (checked before it replaces the old one);
  # failed reload warns; another HERDR_CONFIG_PATH is not reloaded; the same file under another spelling
  # is; no herdr on PATH still links.
  fresh; herdr_tui_install >/dev/null 2>&1; cp "$F" "$t/state.before"
  jq '.colors.hover = "#010203"' "$theme" >"$t/th" && mv "$t/th" "$theme"
  stub '[ "$1" = config ] && exit 1; exit 0'; : >"$HERDR_STUB_LOG"
  out="$(herdr_tui_install 2>&1)" || fail "a failed check failed the install"
  cmp -s "$F" "$t/state.before" && [ "$(warnings "$out")" = 1 ] || fail "a rejected config replaced the old one: $out"
  case "$(calls)" in *"|config check"*) ;; *) fail "the new config was not checked: $(calls)" ;; esac
  case "$(calls)" in *reload-config*) fail "a rejected config was reloaded: $(calls)" ;; esac
  cp "$real_repo/config/herdr/themes/apollo.json" "$theme"
  # A fresh install whose config herdr rejects links nothing.
  fresh; stub '[ "$1" = config ] && exit 1; exit 0'
  out="$(herdr_tui_install 2>&1)" || fail "a failed check failed the install"
  [ ! -e "$F" ] && [ ! -L "$D" ] && [ "$(warnings "$out")" = 1 ] || fail "failed check on a fresh install: $(calls) / $out"
  fresh; stub '[ "$1" = server ] && exit 1; exit 0'
  out="$(herdr_tui_install 2>&1)"; [ "$(warnings "$out")" = 1 ] || fail "a failed reload did not warn once: $out"
  fresh; HERDR_CONFIG_PATH="$t/other.toml" herdr_tui_install >/dev/null 2>&1
  ! grep -q reload-config "$HERDR_STUB_LOG" || fail "reloaded a server using another config: $(calls)"
  fresh; HERDR_CONFIG_PATH="$L/./config.toml" herdr_tui_install >/dev/null 2>&1
  [ "$(wc -l <"$HERDR_STUB_LOG" | tr -d ' ')" = 2 ] || fail "skipped reload for the same file: $(calls)"
  # No herdr: new bytes cannot be checked, so a fresh install links nothing and an existing file stays.
  # Only herdr is missing: the same python3 (with tomllib) and jq stay on PATH.
  mkdir -p "$t/nh"; ln -sf "$(command -v python3)" "$t/nh/python3"; ln -sf "$(command -v jq)" "$t/nh/jq"
  fresh; rm -f "$t/bin/herdr"
  out="$(PATH="$t/nh:/usr/bin:/bin" herdr_tui_install 2>&1)"
  [ ! -e "$F" ] && [ ! -L "$D" ] && [ "$(warnings "$out")" = 1 ] && grep -q 'herdr is not installed' <<<"$out" \
    || fail "no herdr: installed unchecked bytes: $out"
  fresh; herdr_tui_install >/dev/null 2>&1; cp "$F" "$t/state.before"; rm -f "$t/bin/herdr"
  jq '.colors.hover = "#010203"' "$theme" >"$t/th" && mv "$t/th" "$theme"
  out="$(PATH="$t/nh:/usr/bin:/bin" herdr_tui_install 2>&1)"
  cmp -s "$F" "$t/state.before" && [ "$(readlink "$D")" = "$F" ] && [ "$(warnings "$out")" = 1 ] \
    && grep -q 'herdr is not installed' <<<"$out" || fail "no herdr: replaced the config without a check: $out"
  cp "$real_repo/config/herdr/themes/apollo.json" "$theme"

  # (7) A failed ln deletes nothing: a folder that appears with our link inside is reported and kept.
  fresh; stub
  ln() { mkdir -p "$D"; command ln -s "$F" "$D/config.toml"; return 1; }
  out="$(herdr_tui_install 2>&1)"; unset -f ln
  [ -d "$D" ] && [ "$(readlink "$D/config.toml")" = "$F" ] && [ "$(warnings "$out")" = 1 ] || fail "failed ln: $out"
  ! grep -q -e "^$D|" -e reload-config "$HERDR_STUB_LOG" || fail "failed ln: checked or reloaded DEST: $(calls)"

  # (9) Both Wiki pages document the TUI: state path, generator, and every token.
  for w in wiki/Herdr.md wiki/Herdr-zh-CN.md; do
    for k in '## Herdr TUI' '~/.local/state/dot-configs/herdr/config.toml' herdr_tui_generate HERDR_CONFIG_PATH \
        accent peach panel_bg sidebar_bg active_row_bg surface_dim selection_bg surface0 surface1 overlay0 overlay1 \
        subtext0 '`text`' green yellow red blue mauve teal '[apollo.ui]' host_hyperlinks link_detect host_cwd tab_label tab_caps tab_separator tab_bar_left tab_bar_right '[apollo.ui.tab_icons]' '[apollo.ui.tab_style.*]' 'unknown config section [apollo]'; do
      grep -Fq -- "$k" "$real_repo/$w" || fail "$w lacks $k"
    done
  done
  # (8) Order and wiring: after the overlay, through herdr_step; no .bak anywhere.
  [ "$(grep -n -x -e 'link_local_overlay' -e 'herdr_step herdr_tui_install' "$real_repo/install.sh" | cut -d: -f2 | tr '\n' ' ')" \
    = "link_local_overlay herdr_step herdr_tui_install " ] || fail "herdr_tui_install must run once, after link_local_overlay"
  [ -z "$(find "$t" -name '*.bak*' -print)" ] || fail "a .bak file was made"
  echo "herdr tui: ok"
)

# Write-site guard and owner-home preflight. Every rm/rmdir/mv/cp/ln/install -m/redirect/tee -a in
# install.sh must be classified in scripts/install-writes.tsv; scripts/herdr-preflight.sh must refuse
# every unsafe home state and change nothing.
herdr_sites() { awk -f scripts/install-sites.awk "${1:-install.sh}" | cut -f2,3 | LC_ALL=C sort -u; }
herdr_classified() { grep -v '^#' "${1:-scripts/install-writes.tsv}" | awk -F'\t' '{print $1 "\t" $3}' | LC_ALL=C sort -u; }
herdr_guard() { # herdr_guard [install.sh] [tsv]: 0 when every site is classified with a known class
  local d
  d="$(diff <(herdr_sites "${1:-install.sh}") <(herdr_classified "${2:-scripts/install-writes.tsv}"))" || {
    echo "install.sh write sites and scripts/install-writes.tsv differ:" >&2; printf '%s\n' "$d" >&2; return 1; }
  ! grep -v '^#' "${2:-scripts/install-writes.tsv}" | awk -F'\t' '$2 !~ /^(journaled|temp-only|package)$/' | grep -q . \
    || { echo "scripts/install-writes.tsv has an unknown class" >&2; return 1; }
}

run_herdr_preflight_smoke() (
  set -euo pipefail
  local t root out rc
  root="$(pwd -P)"
  t="$(mktemp -d)"
  [ -n "$t" ] && [ -d "$t" ] || exit 1
  trap 'rm -rf "$t"' EXIT
  fail() { echo "herdr preflight: $*" >&2; exit 1; }
  # Guard: passes on the tree; a new site or an unknown class fails it.
  herdr_guard || fail "the write-site guard fails on the tree"
  cp install.sh "$t/install.sh"; printf 'new_step() { rm -rf "$HOME/.x"; }\n' >>"$t/install.sh"
  ! herdr_guard "$t/install.sh" 2>/dev/null || fail "the guard missed a new write site"
  awk -F'\t' -v OFS='\t' '!done && $2 == "journaled" { $2 = "other"; done = 1 } { print }' scripts/install-writes.tsv >"$t/w.tsv"
  grep -q $'\tother\t' "$t/w.tsv" || fail "the class mutation did not apply"
  ! herdr_guard install.sh "$t/w.tsv" 2>/dev/null || fail "the guard accepted class other"

  tree() { (cd "$1" && find . -print | LC_ALL=C sort | while IFS= read -r p; do
    if [ -L "$p" ]; then echo "L $p $(readlink "$p")"; elif [ -f "$p" ]; then echo "F $p $(shasum -a 256 < "$p" | cut -c1-16)"; else echo "D $p"; fi
  done) | shasum -a 256; }
  pre() { # pre <case>: run the preflight on a fresh HOME the case set up; HOME must not change
    local before
    before="$(tree "$HOME")"
    rc=0; out="$(env -u DOT_CONFIGS_LOCAL bash scripts/herdr-preflight.sh "$t/journal" 2>&1)" || rc=$?
    [ "$(tree "$HOME")" = "$before" ] || fail "$1: the preflight changed HOME"
    # A local/ overlay in this checkout (wiki/Customization.md) is refused on its own line.
    # Require that line, then drop it so each case tests only its HOME rule.
    if [ -e "$root/local" ]; then
      grep -qxF "REFUSE overlay: $root/local exists" <<<"$out" || fail "$1: local/ exists but was not refused"
      out="$(grep -vxF "REFUSE overlay: $root/local exists" <<<"$out" || true)"
      if [ "$rc" = 1 ] && ! grep -q '^REFUSE ' <<<"$out"; then rc=0; fi
    fi
  }
  fresh() { rm -rf "$t/home"; mkdir -p "$t/home"; export HOME="$t/home"; }

  fresh; pre clean
  [ "$rc" = 0 ] || fail "clean HOME refused: $out"
  for p in .claude/agents/fc-pm.md .claude/agents/fc-tech-lead.md .claude/skills/fc-debug .claude/feature-crew.sha256 \
      .local/share/wakatime-mcp .config/github-copilot/mcp.json .claude.json .tmux.conf .config/herdr-app/settings.json \
      .config/herdr-app/layouts/apollo.json .local/state/dot-configs/copy-manifest; do
    grep -qxF "$HOME/$p" "$t/journal" || fail "the journal lacks $p"
  done
  grep -qxF "$root/config/herdr/user/settings.json" "$t/journal" || fail "the journal lacks config/herdr/user/settings.json"
  # A mod an earlier install copied has no row any more, and install removes it: the journal has it.
  fresh; mkdir -p "$HOME/.local/state/dot-configs"
  printf '%064d  %s\n' 0 "$HOME/.config/herdr-app/mods/m/a.js" >"$HOME/.local/state/dot-configs/copy-manifest"; pre retired
  for p in mods/m/a.js mods/m; do grep -qxF "$HOME/.config/herdr-app/$p" "$t/journal" || fail "the journal lacks a retired $p"; done
  fresh; cp config/tmux/tmux.conf "$HOME/.tmux.conf"; pre equal
  [ "$rc" = 0 ] || fail "an equal .tmux.conf was refused: $out"
  fresh; printf 'mine\n' >"$HOME/.tmux.conf"; pre differs
  [ "$rc" = 1 ] && grep -q "REFUSE differs: $HOME/.tmux.conf" <<<"$out" || fail "a differing .tmux.conf was allowed"
  fresh; mkdir "$HOME/.tmux.conf"; pre folder
  [ "$rc" = 1 ] && grep -q "REFUSE differs: $HOME/.tmux.conf" <<<"$out" || fail "a folder at a link row was allowed"
  fresh; mkdir -p "$HOME/.config/herdr-app"; printf '{"zoom":9}\n' >"$HOME/.config/herdr-app/settings.json"
  printf '{}\n' >"$HOME/.config/herdr-app/keys.json"; pre live-values
  [ "$rc" = 0 ] || fail "differing live Herdr settings/keys were refused: $out"
  fresh; printf 'x\n' >"$t/elsewhere"; ln -s "$t/elsewhere" "$HOME/.tmux.conf"; pre outside
  [ "$rc" = 1 ] && grep -q "REFUSE link resolves outside this repo: $HOME/.tmux.conf" <<<"$out" || fail "a link outside the repo was allowed"
  fresh; rm -f "$t/via"; ln -s "$root" "$t/via"; ln -s "$t/via/config/tmux/tmux.conf" "$HOME/.tmux.conf"; pre via
  [ "$rc" = 0 ] || fail "a link into the repo through another link was refused: $out"
  fresh; mkdir -p "$HOME/Library/LaunchAgents"; printf 'owner\n' >"$t/owner.plist"
  ln -s "$t/owner.plist" "$HOME/Library/LaunchAgents/com.d0n9x1n.npm-cache-clean.plist"; pre render-link
  [ "$rc" = 1 ] && grep -q "REFUSE symlink at a written destination: $HOME/Library/LaunchAgents/com.d0n9x1n.npm-cache-clean.plist" <<<"$out" \
    || fail "a symlinked render destination was allowed"
  [ "$(cat "$t/owner.plist")" = owner ] || fail "the owner file changed"
  fresh; ln -s "$t/owner.plist" "$HOME/.wakatime.cfg"; pre wakatime-link
  [ "$rc" = 1 ] && grep -q "REFUSE symlink at a written destination: $HOME/.wakatime.cfg" <<<"$out" || fail "a symlinked .wakatime.cfg was allowed"
  fresh; printf '{}\n' >"$HOME/.claude.json.bak.1"; pre bak-merge
  [ "$rc" = 1 ] && grep -q "REFUSE backup: $HOME/.claude.json.bak.1" <<<"$out" || fail "a .claude.json backup was allowed"
  fresh; printf 'x\n' >"$HOME/.tmux.conf.bak.1"; pre bak-link
  [ "$rc" = 1 ] && grep -q "REFUSE backup: $HOME/.tmux.conf.bak.1" <<<"$out" || fail "a .tmux.conf backup was allowed"
  fresh; rc=0; out="$(DOT_CONFIGS_LOCAL="$t/x" bash scripts/herdr-preflight.sh "$t/journal" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && grep -q "REFUSE overlay" <<<"$out" || fail "an overlay was allowed"
  # The Herdr TUI config: live folder, link, state folder and state file are journaled;
  # missing -> create; ours -> link:; a user file -> keep:; a folder -> refused.
  fresh; pre herdr-tui-none
  for p in .config/herdr .config/herdr/config.toml .local/state/dot-configs/herdr .local/state/dot-configs/herdr/config.toml; do
    grep -qxF "$HOME/$p" "$t/journal" || fail "the journal lacks $p"
  done
  grep -qxF "create: $HOME/.config/herdr/config.toml" <<<"$out" || fail "a missing Herdr TUI config was not create: $out"
  fresh; mkdir -p "$HOME/.config/herdr/config.toml"; pre herdr-tui-folder
  [ "$rc" = 1 ] && grep -q "REFUSE folder at the Herdr TUI config: $HOME/.config/herdr/config.toml" <<<"$out" || fail "a folder at the Herdr TUI config was allowed"
  fresh; mkdir -p "$HOME/.config/herdr"; printf 'onboarding = false\n' >"$HOME/.config/herdr/config.toml"; pre herdr-tui-file
  [ "$rc" = 0 ] && grep -qxF "keep: $HOME/.config/herdr/config.toml (install leaves an existing Herdr config)" <<<"$out" || fail "a user Herdr TUI config was not keep: $out"
  fresh; mkdir -p "$HOME/.config/herdr"; ln -s "$HOME/.local/state/dot-configs/herdr/config.toml" "$HOME/.config/herdr/config.toml"; pre herdr-tui-ours
  [ "$rc" = 0 ] && grep -qxF "link: $HOME/.config/herdr/config.toml -> $HOME/.local/state/dot-configs/herdr/config.toml" <<<"$out" || fail "our Herdr TUI link was not link: $out"
  echo "herdr preflight: ok"
)

# Herdr: the herdr-config submodule (config/herdr) follows herdr-config's main on every install.
herdr_expected_rows() {
  git -C config/herdr ls-files -- layouts themes mods user/settings.json user/keys.json agent/herdr-context.sh |
    awk -v OFS='\t' '
      $0 == "agent/herdr-context.sh" { print "link", "config/herdr/" $0, ".local/bin/herdr-agent-context"; next }
      /^mods\// { print "copy", "config/herdr/" $0, ".config/herdr-app/" $0; next }
      { d = $0; sub(/^user\//, "", d); print "link", "config/herdr/" $0, ".config/herdr-app/" d }'
}
run_herdr_smoke() {
  (
    set -euo pipefail
    local got
    got="$(git config -f .gitmodules --get submodule.config/herdr.path)" || { echo "herdr: no config/herdr submodule in .gitmodules" >&2; exit 1; }
    [ "$got" = config/herdr ] || { echo "herdr: submodule path is $got" >&2; exit 1; }
    got="$(git config -f .gitmodules --get submodule.config/herdr.url)"
    [ "$got" = https://github.com/MOSconfig/herdr-config.git ] || { echo "herdr: submodule url is $got" >&2; exit 1; }
    got="$(git config -f .gitmodules --get submodule.config/herdr.ignore || true)"
    [ "$got" = all ] || { echo "herdr: submodule ignore is '$got', want all (in .gitmodules, so git add never stages the moving gitlink)" >&2; exit 1; }
    got="$(git config -f .gitmodules --get submodule.config/herdr.branch || true)"
    [ "$got" = main ] || { echo "herdr: submodule branch is '$got', want main" >&2; exit 1; }
    grep -qF 'submodule update --init --remote config/herdr' install.sh && grep -qF 'submodule update --remote --no-fetch config/herdr' install.sh \
      || { echo "herdr: install.sh does not update config/herdr with --remote" >&2; exit 1; }
    [ "$(git ls-files -s config/herdr | awk '{print $1}')" = 160000 ] || { echo "herdr: config/herdr is not a gitlink" >&2; exit 1; }
    # The gitlink is only where fresh clones and CI start. A checkout may be anywhere on main: ahead of it
    # after an install, or behind it when an install held the checkout (offline, a conflict, a capture failure).
    grep -q -- '--ignore-submodules=all' config/zsh/uu.zsh || { echo "herdr: uu's dirty check does not ignore submodules" >&2; exit 1; }
    # Manifest rows: one per installable tracked file. A mod would be a copy row (the app does not load
    # its glyphs through links); themes, user settings/keys and the agent script are links.
    local rows want
    rows="$(awk -F'\t' '$2 ~ /^config\/herdr\// {print $1 "\t" $2 "\t" $3}' config/manifest.tsv | sort)"
    if [ -e config/herdr/.git ]; then
      want="$(herdr_expected_rows | sort)"
      [ "$rows" = "$want" ] || {
        echo "herdr: manifest rows differ from config/herdr's installable files" >&2
        diff -u <(printf '%s\n' "$want") <(printf '%s\n' "$rows") >&2 || true
        exit 1
      }
      while IFS=$'\t' read -r _ src _; do
        git -C config/herdr ls-files --error-unmatch -- "${src#config/herdr/}" >/dev/null 2>&1 \
          || { echo "herdr: $src is not a tracked file" >&2; exit 1; }
      done <<<"$rows"
    fi
    [ -n "$rows" ] || { echo "herdr: no config/herdr manifest rows" >&2; exit 1; }
    if grep -E '(^|/)(jsconfig\.json|gpui-kit\.d\.ts)$|\.md$|^config/herdr/(data|scripts|assets|test|wiki|docs|\.github)/' \
        <<<"$(cut -f2 <<<"$rows")"; then
      echo "herdr: a generated, doc or non-install file is a manifest source" >&2; exit 1
    fi
    awk -F'\t' '$2 ~ /^config\/herdr\/mods\// && $1 != "copy" {bad=1} END {exit bad}' config/manifest.tsv \
      || { echo "herdr: a mods row is not a copy row" >&2; exit 1; }
    # Hooks: Herdr session context for Claude Code and Copilot CLI, a silent no-op without the script.
    local claude_cmd copilot_cmd
    claude_cmd='[ -x ~/.local/bin/herdr-agent-context ] && ~/.local/bin/herdr-agent-context claude || true'
    copilot_cmd='[ -x ~/.local/bin/herdr-agent-context ] && ~/.local/bin/herdr-agent-context copilot || true'
    jq -e --arg c "$claude_cmd" '.hooks.SessionStart[] | select(.matcher == "startup|resume|clear|compact")
      | .hooks[] | select(.type == "command" and .command == $c and .timeout == 5)' config/claude/settings.json >/dev/null \
      || { echo "herdr: config/claude/settings.json has no Herdr SessionStart hook" >&2; exit 1; }
    jq -e --arg c "$copilot_cmd" '.hooks.sessionStart[1] == {type: "command", bash: $c, timeoutSec: 5}' \
      config/copilot/settings.json >/dev/null || { echo "herdr: config/copilot/settings.json has no Herdr sessionStart hook" >&2; exit 1; }
    jq -e '.hooks.sessionStart[0].bash == "~/.copilot/subagent-state.sh reset"' config/copilot/settings.json >/dev/null \
      || { echo "herdr: the Copilot subagent reset hook is not first" >&2; exit 1; }
    local nh out
    nh="$(mktemp -d)"
    out="$(HOME="$nh" bash -c "$claude_cmd" 2>&1)" || { rm -rf "$nh"; echo "herdr: the hook fails without the script" >&2; exit 1; }
    rm -rf "$nh"
    [ -z "$out" ] || { echo "herdr: the hook prints without the script: $out" >&2; exit 1; }
    echo "herdr: ok"
  )
}

run_apollo_claude_hook_smoke() {
  (
    local cmd test_root out
    # Apollo's SessionStart hook sits beside Herdr's; both stay.
    cmd='[ -f ~/.claude/hooks/apollo-agent-state.sh ] && bash ~/.claude/hooks/apollo-agent-state.sh session || true'
    jq -e --arg c "$cmd" '[.hooks.SessionStart[] | select(.matcher == "^(startup|resume|clear|compact|fork)$")
      | .hooks[] | select(.type == "command" and .command == $c and .timeout == 10)] | length == 1' \
      config/claude/settings.json >/dev/null \
      || { echo "apollo: config/claude/settings.json has no Apollo SessionStart hook" >&2; exit 1; }
    jq -e '[.hooks.SessionStart[].hooks[].command] | map(select(contains("herdr-agent-context"))) | length == 1' \
      config/claude/settings.json >/dev/null || { echo "apollo: the Herdr SessionStart hook is missing" >&2; exit 1; }
    ! grep -q '/Users/\|/home/' config/claude/settings.json \
      || { echo "apollo: config/claude/settings.json names a home directory" >&2; exit 1; }

    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    out="$(HOME="$test_root/empty" bash -c "$cmd" </dev/null 2>&1)" || { echo "apollo: the hook fails without its script" >&2; exit 1; }
    [ -z "$out" ] || { echo "apollo: the hook prints without its script: $out" >&2; exit 1; }

    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    mkdir -p "$test_root/bin" "$test_root/home/.claude"
    cat >"$test_root/bin/apollo" <<'SH'
#!/usr/bin/env bash
[ "$*" = "integration install claude" ] || exit 2
[ -z "${FAKE_APOLLO_FAIL:-}" ] || exit 5
[ -n "${CLAUDE_CONFIG_DIR:-}" ] && [ "$CLAUDE_CONFIG_DIR" != "$HOME/.claude" ] || exit 3
[ -d "$CLAUDE_CONFIG_DIR" ] || exit 4  # like Apollo: the Claude folder must already exist
mkdir -p "$CLAUDE_CONFIG_DIR/hooks"
printf '#!/bin/sh\n# APOLLO_INTEGRATION_VERSION=%s\n' "${FAKE_APOLLO_VERSION:-11}" >"$CLAUDE_CONFIG_DIR/hooks/apollo-agent-state.sh"
printf '{"hooks":{}}\n' >"$CLAUDE_CONFIG_DIR/settings.json"
SH
    chmod +x "$test_root/bin/apollo"
    printf '{"keep":true}\n' >"$test_root/home/.claude/settings.json"
    HOME="$test_root/home"
    PATH="$test_root/bin:$PATH" install_apollo_claude_hook >/dev/null
    grep -q 'APOLLO_INTEGRATION_VERSION=11' "$HOME/.claude/hooks/apollo-agent-state.sh"
    grep -Fxq '{"keep":true}' "$HOME/.claude/settings.json"
    # A rerun with the same script is silent and leaves the file alone (atomic replace changes the inode).
    before="$(ls -i "$HOME/.claude/hooks/apollo-agent-state.sh")"
    out="$(PATH="$test_root/bin:$PATH" install_apollo_claude_hook 2>&1)"
    [ -z "$out" ] && [ "$(ls -i "$HOME/.claude/hooks/apollo-agent-state.sh")" = "$before" ]
    PATH="$test_root/bin:$PATH" FAKE_APOLLO_VERSION=12 install_apollo_claude_hook >/dev/null
    grep -q 'APOLLO_INTEGRATION_VERSION=12' "$HOME/.claude/hooks/apollo-agent-state.sh"
    [ "$(ls -i "$HOME/.claude/hooks/apollo-agent-state.sh")" != "$before" ]
    [ -z "$(find "$HOME/.claude/hooks" -name '.apollo-agent-state.*')" ]
    # A link at the destination is kept, and its target is never written.
    printf 'mine\n' >"$test_root/own-hook.sh"
    rm "$HOME/.claude/hooks/apollo-agent-state.sh"
    ln -s "$test_root/own-hook.sh" "$HOME/.claude/hooks/apollo-agent-state.sh"
    out="$(PATH="$test_root/bin:$PATH" install_apollo_claude_hook 2>&1)"
    printf '%s' "$out" | grep -q 'kept the link'
    [ -L "$HOME/.claude/hooks/apollo-agent-state.sh" ] && grep -Fxq mine "$test_root/own-hook.sh"
    # A failing apollo warns and leaves the installed script alone.
    rm "$HOME/.claude/hooks/apollo-agent-state.sh"; printf 'old\n' >"$HOME/.claude/hooks/apollo-agent-state.sh"
    out="$(PATH="$test_root/bin:$PATH" FAKE_APOLLO_FAIL=1 install_apollo_claude_hook 2>&1)"
    printf '%s' "$out" | grep -q 'integration install claude failed'
    grep -Fxq old "$HOME/.claude/hooks/apollo-agent-state.sh"
    # Without apollo the step is a silent no-op.
    rm -rf "$test_root/home2"; HOME="$test_root/home2"
    out="$(PATH=/usr/bin:/bin install_apollo_claude_hook 2>&1)"
    [ -z "$out" ] && [ ! -e "$HOME/.claude" ]
  )
  echo "apollo: Claude session hook beside Herdr, silent without Apollo, installer idempotent"
}

run_apollo_tui_smoke() {
  (
    python3 -B - <<'PY'
from pathlib import Path
import tomllib

config = tomllib.loads(Path('config/apollo/config.toml').read_text())
keys = config['keys']
ui = config['apollo']['ui']
assert keys['prefix'] == 'ctrl+q'
assert ui['command_palette_key'] == 'prefix+p'
assert keys['previous_tab'] == ['prefix+left']
assert keys['next_tab'] == 'prefix+right'
assert keys['previous_agent'] == ['prefix+up']
assert keys['next_agent'] == 'prefix+down'
for name, value in list(keys.items()) + list(ui.items()):
    if name == 'command_palette_key':
        continue
    assert 'prefix+p' not in (value if isinstance(value, list) else [value]), name
assert config['onboarding'] is False
assert config['theme']['name'] == 'gruvbox'
assert config['theme']['auto_switch'] is False
assert config['theme']['custom']['accent'] == '#fabd2f'
assert config['ui']['tab_bar_position'] == 'bottom'
assert config['ui']['sidebar_collapsed_mode'] == 'hidden'
assert config['ui']['sidebar_start_collapsed'] is True
assert config['ui']['sidebar_width'] == 56
assert config['ui']['sidebar_max_width'] == 64
assert ui['rename_agent_key'] == 'prefix+a'
# One icon per Apollo agent, matching the selected notebook marks (Symbols Nerd Font Mono 3.5.1).
icons = {'default': 0xF120, 'claude': 0xEC82, 'codex': 0xEC81, 'copilot': 0xEC1E, 'gemini': 0xF0AE2,
         'cursor': 0xEC5C, 'devin': 0xEC20, 'agy': 0xF0018, 'cline': 0xF07B7, 'omp': 0xEBD2,
         'mastracode': 0xF0628, 'opencode': 0xF1CB, 'pi': 0xF03FF, 'kimi': 0xF0B12, 'kiro': 0xEBCF,
         'droid': 0xF0032, 'amp': 0xF0241, 'grok': 0xEA61, 'hermes': 0xF06D3, 'kilo': 0xF029A,
         'qodercli': 0xF0432, 'qwen': 0xF1B3, 'letta': 0xF01A7, 'maki': 0xEBD5, 'muse': 0xEC1B}
assert ui['tab_icons'] == {k: chr(v) for k, v in icons.items()}, ui['tab_icons']
row = 'link\tconfig/apollo/config.toml\t.config/apollo/config.toml'
assert Path('config/manifest.tsv').read_text().splitlines().count(row) == 1
PY
    local test_root source before link_before
    DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh
    validate_manifest
    source="$(manifest_source_for_destination link .config/apollo/config.toml)"
    [ "$source" = "$repo_root/config/apollo/config.toml" ]
    test_root="$(mktemp -d)"
    trap 'rm -rf "$test_root"' EXIT
    mkdir -p "$test_root/repo/config/apollo" "$test_root/home/.config/apollo/backups" \
      "$test_root/home/.config/herdr"
    cp "$source" "$test_root/repo/config/apollo/config.toml"
    grep -Fx $'link\tconfig/apollo/config.toml\t.config/apollo/config.toml' "$manifest" \
      >"$test_root/repo/config/manifest.tsv"
    repo_root="$test_root/repo"
    config_root="$repo_root/config"
    manifest="$config_root/manifest.tsv"
    HOME="$test_root/home"
    export HOME
    printf 'personal config\n' >"$HOME/.config/apollo/config.toml"
    cp "$HOME/.config/apollo/config.toml" "$HOME/.config/apollo/backups/before-sync.toml"
    printf 'separate Herdr config\n' >"$HOME/.config/herdr/config.toml"
    # Any app invocation is a failure, even if an installer ignores its exit status.
    apollo() { printf '%s\n' "$*" >>"$test_root/apollo-calls"; return 1; }
    before="$(file_sha256 "$config_root/apollo/config.toml")"
    validate_manifest
    link_manifest_files >/dev/null
    [ "$(readlink "$HOME/.config/apollo/config.toml")" = "$config_root/apollo/config.toml" ]
    link_before="$(ls -di "$HOME/.config/apollo/config.toml")"
    link_manifest_files >/dev/null
    [ "$(ls -di "$HOME/.config/apollo/config.toml")" = "$link_before" ]
    [ "$(file_sha256 "$config_root/apollo/config.toml")" = "$before" ]
    cmp "$HOME/.config/apollo/config.toml" "$config_root/apollo/config.toml"
    grep -Fxq 'personal config' "$HOME/.config/apollo/backups/before-sync.toml"
    grep -Fxq 'separate Herdr config' "$HOME/.config/herdr/config.toml"
    [ ! -e "$test_root/apollo-calls" ]
  )
  echo "Apollo TUI config, palette binding, isolated manifest install and rerun ok"
}

run_smoke() {
  run_bash_syntax
  run_apollo_smoke
  run_apollo_tui_smoke
  run_apollo_claude_hook_smoke
  run_statusline_smoke
  run_statusline_btw_smoke
  run_statusline_plugin_smoke
  bash -n install.sh
  run_zsh_syntax
  python3 -B scripts/test-terminal-keys.py
  run_structure_smoke
  run_manifest_smoke
  run_install_backup_smoke
  run_launchd_template_smoke
  python3 -B scripts/launchd/test_launcher_names.py
  python3 -B scripts/launchd/test_vendor_names.py
  run_subagent_smoke
  run_claude_subagent_limit_smoke
  run_model_default_smoke
  run_mcp_default_smoke
  run_copilot_terminal_smoke
  run_global_instructions_smoke
  run_wiki_smoke
  run_pipeline_scripts_smoke
  run_rmux_helpers_smoke
  run_rmux_store_tests
  run_rmux_keymap_docs_smoke
  run_retired_config_migration_smoke
  run_rmux_smoke
  run_tmux_smoke
  run_shell_update_smoke
  run_install_steps_smoke
  run_local_overlay_smoke
  run_mux_local_override_smoke
  run_relay_completion_smoke
  run_compdump_smoke
  run_firefox_smoke
  run_editors_smoke
  run_worms_defaults_smoke
  run_herdr_smoke
  run_herdr_copy_smoke
  run_herdr_install_smoke
  run_herdr_seed_smoke
  run_herdr_adopt_smoke
  run_herdr_copy_boundary_smoke
  run_herdr_link_fail_smoke
  run_herdr_app_smoke
  run_herdr_tui_smoke
  run_herdr_preflight_smoke
  run_local_checks
}

case "${1:-all}" in
  smoke) run_smoke ;;
  apollo) run_apollo_smoke ;;
  apollo-tui) run_apollo_tui_smoke; run_apollo_claude_hook_smoke ;;
  apollo-online) DOT_CONFIGS_INSTALL_LIB_ONLY=1 source install.sh; verify_apollo_release_pins ;;
  instructions) run_global_instructions_smoke ;;
  models) run_model_default_smoke ;;
  mcp) run_mcp_default_smoke ;;
  wiki) run_wiki_smoke; run_pipeline_scripts_smoke; run_rmux_keymap_docs_smoke ;;
  rmux) run_rmux_helpers_smoke; run_rmux_store_tests; run_rmux_keymap_docs_smoke; run_retired_config_migration_smoke; run_rmux_smoke ;;
  tmux) run_tmux_smoke; run_mux_local_override_smoke ;;
  shell) run_shell_update_smoke; run_install_steps_smoke; run_local_overlay_smoke; run_relay_completion_smoke; run_compdump_smoke ;;
  local) run_local_checks ;;
  firefox) run_firefox_smoke ;;
  editors) run_editors_smoke; run_worms_defaults_smoke ;;
  herdr) run_herdr_smoke; run_herdr_copy_smoke; run_herdr_install_smoke; run_herdr_seed_smoke; run_herdr_adopt_smoke; run_herdr_copy_boundary_smoke; run_herdr_link_fail_smoke; run_herdr_app_smoke; run_herdr_tui_smoke; run_herdr_preflight_smoke ;;
  backups) run_install_backup_smoke ;;
  shellcheck) run_shellcheck ;;
  all) run_smoke; run_shellcheck ;;
  *)
    echo "usage: $0 [smoke|apollo|apollo-tui|apollo-online|instructions|models|mcp|wiki|rmux|tmux|shell|local|firefox|editors|herdr|backups|shellcheck|all]" >&2
    exit 2
    ;;
esac
