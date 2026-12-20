#!/usr/bin/env bash
# Offline installer producer tests. Run with bash (including macOS /bin/bash 3.2).
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d "${TMPDIR:-/tmp}/uu-items.XXXXXX")"
trap 'rm -rf -- "$t"' EXIT
export HOME="$t/private-home" TMPDIR="$t/tmp"
mkdir -p "$HOME" "$TMPDIR" "$t/bin"
ln -s "$(command -v jq)" "$t/bin/jq"
export PATH="$t/bin:/usr/bin:/bin"
unset DOT_CONFIGS_LOCAL DOT_CONFIGS_UU_SYNC_FD DOT_CONFIGS_UU_SYNC_TOKEN
DOT_CONFIGS_INSTALL_LIB_ONLY=1 source "$repo/install.sh"
export DOT_CONFIGS_UU_RENDER=1
err="$t/stderr"; out="$t/stdout"
exec 3>&2
fail() { echo "FAIL: $*" >&3; exit 1; }
item() { grep -Fxq "Item: $1 | $2" "$err" || fail "missing $1 | $2"; }

# An unfinished command line, captured stdout, and a direct install.
(
  printf partial >&2
  install_item checking 'brew formula git'
  DOT_CONFIGS_UU_RENDER=0 install_item installed 'direct install'
  unset DOT_CONFIGS_UU_RENDER; install_item ok 'direct install'
) >"$out" 2>"$err" || { cat "$err" >&2; fail 'item emitter'; }
[ ! -s "$out" ] || fail 'item leaked into stdout'
printf 'partial\nItem: checking | brew formula git\n' | cmp - "$err"
# A malformed data field cannot introduce a second producer record.
install_item current $'npm fixture 2\nStep: done' 2>"$err"
if grep -qx 'Step: done' "$err"; then fail 'multiline label injected a record'; fi
echo 'ok: private, complete stderr records'
# No command can prompt before the renderer has closed its live row. Fake
# commands also assert that a slow operation is named before it starts.
(
  # Host npm must not be used by the legacy-package cleanup.
  have_cmd() { [ "$1" != npm ] && command -v "$1" >/dev/null 2>&1; }
  brew() {
    case "$*" in
      'list --formula git'|'list --cask font-noto-color-emoji'|'list --cask font-recursive') return 0 ;;
      list*) return 1 ;;
      'install eza') return 7 ;;
      *--cask*) echo "$* $(tail -1 "$err")" >>"$t/casks" ;;
    esac
  }
  uu_sync() { echo "sync $1" >&2; [ "${sync_ok:-1}" = 1 ]; }
  claude_code_version() { echo 2.2.0; }
  refresh_homebrew_path() { :; }
  install_rec_mountain_fonts() { :; }
  install_macos_deps >"$out" 2>"$err"
  grep -Fxq 'uninstall --cask font-recursive sync brew-tty' "$t/casks" || fail 'retired cask ran before sync'
  grep -Fxq 'install --cask font-symbols-only-nerd-font sync brew-tty' "$t/casks" || fail 'font cask ran before sync'
  item ready 'brew'; item skipped 'brew formula wakatime-cli (not installed)'; item skipped 'brew cask font-recursive-mono-nerd-font (not installed)'
  item current 'brew formula git'; item installed 'brew formula autojump'; item failed 'brew formula eza'
  item removed 'brew cask font-recursive'; item installed 'brew cask font-symbols-only-nerd-font'
  item current 'brew cask font-noto-color-emoji'; item current 'brew cask claude-code 2.2.0'
  : >"$t/casks"; sync_ok=0
  install_macos_deps >"$out" 2>"$err"
  [ ! -s "$t/casks" ] || fail 'brew ran without sync'
  item failed 'brew cask font-recursive'; item failed 'brew cask font-symbols-only-nerd-font'
  claude_code_version() { :; }
  rc=0; ensure_claude_code_min_version 2.1.217 >"$out" 2>"$err" || rc=$?
  [ "$rc" = 1 ] && [ ! -s "$t/casks" ] || fail 'missing minimum or failed sync ignored'
  grep -Fq 'run ./install.sh directly' "$out" "$err" || fail 'missing direct-install advice'
  item failed 'brew cask claude-code'
  DOT_CONFIGS_UU_RENDER=0 ensure_claude_code_min_version 2.1.217 >"$out" 2>"$err" || :
  grep -Fxq 'install --cask claude-code ' "$t/casks" || fail 'direct install synchronized with uu'
  : >"$t/casks"; brew() { case "$1" in list) return 0 ;; upgrade) echo "$* $(tail -1 "$err")" >>"$t/casks" ;; esac; }
  ensure_claude_code_min_version 2.1.217 >"$out" 2>"$err" && fail 'old Claude accepted'
  [ ! -s "$t/casks" ] || fail 'unsynchronized Claude upgrade started'
  sync_ok=1; claude_code_version() { if [ -s "$t/casks" ]; then echo 2.2.0; else echo 2.0.0; fi; }
  ensure_claude_code_min_version 2.1.217 >"$out" 2>"$err"; item updated 'brew cask claude-code 2.2.0'
  grep -Fxq 'upgrade --cask claude-code sync brew-tty' "$t/casks" || fail 'Claude upgrade ran before sync'
)
echo 'ok: brew outcomes and cask tty ordering'
# The npm list/view/install results are independent; neither the private path
# to an unmanaged binary nor the failed command's arguments are item labels.
(
  have_cmd() { declare -F "$1" >/dev/null; }
  npm() { case "$1" in list) echo "$listed" ;; view) echo "$registry" ;; install) return "${rc:-0}" ;; esac; }
  node() { cat; }; copilot() { :; }; copilot-relay() { :; }
  listed=1.0; registry=2.0
  install_npm_global_clis >"$out" 2>"$err"
  item updating 'npm @github/copilot 1.0 -> 2.0'; item updated 'npm copilot-relay 1.0 -> 2.0'
  registry=1.0; install_npm_global_clis >"$out" 2>"$err"; item current 'npm @github/copilot 1.0'
  unset -f copilot; rc=3; install_npm_global_clis >"$out" 2>"$err"; item failed 'npm @github/copilot 1.0'
  rc=0; install_npm_global_clis >"$out" 2>"$err"; item installed 'npm @github/copilot 1.0'
  registry=$'1.0\nprivate-host/path'; install_npm_global_clis >"$out" 2>"$err"; item installed 'npm @github/copilot'
  ! grep -Fq 'private-host' "$err" || fail 'non-version from registry in item'; registry=1.0
  listed=''; install_npm_global_clis >"$out" 2>"$err"; item skipped 'npm copilot-relay (not npm-managed)'
  unset -f npm; install_npm_global_clis >"$out" 2>"$err" && fail 'missing npm succeeded'
  item skipped 'npm @github/copilot (npm unavailable)'; item skipped 'npm copilot-relay (npm unavailable)'
  mkdir -p "$HOME/.oh-my-zsh/custom"; ensure_oh_my_zsh >"$out" 2>"$err"; item current 'shell oh-my-zsh'
  zsh() { :; }; fix_zsh_compaudit_permissions >"$out" 2>"$err"; item secure 'shell zsh completions'
  zsh() { return 7; }; fix_zsh_compaudit_permissions >"$out" 2>"$err"; item failed 'shell zsh completions'
  mkdir "$t/completion"; chmod 777 "$t/completion"
  zsh() { [ -z "$(find "$t/completion" -prune -perm -020)" ] || { echo "$t/completion"; return 1; }; }
  fix_zsh_compaudit_permissions >"$out" 2>"$err"; item fixed 'shell zsh completions'
)
(
  # A soft caller must still see the original cleanup failure status.
  HOME="$t/new-shell"; mkdir -p "$HOME"; curl() { echo ':' >"${!#}"; }; rm() { return 7; }
  rc=0; ensure_oh_my_zsh >"$out" 2>"$err" || rc=$?
  [ "$rc" = 7 ] || fail 'oh-my-zsh cleanup status lost'; item failed 'shell oh-my-zsh'
)
echo 'ok: npm versions, unmanaged binaries, and shell audit outcomes'
(
  # Release metadata and all twelve downloads are offline.
  curl() { echo fixture >"${!#}"; }
  jq() { case "$*" in *tag_name*) echo "${release:-v1.2}" ;; *download_url*) [ "${bad:-0}" = 1 ] || echo fixture ;; esac; }
  install_rec_mountain_fonts >"$out" 2>"$err"; item installed 'fonts Rec Mountain v1.2'
  install_rec_mountain_fonts >"$out" 2>"$err"; item current 'fonts Rec Mountain v1.2'
  release=v1.3; install_rec_mountain_fonts >"$out" 2>"$err"; item updated 'fonts Rec Mountain v1.3'
  rm "$HOME/Library/Fonts/RecMonoSt.Helens-Bold.ttf"; bad=1
  install_rec_mountain_fonts >"$out" 2>"$err" && fail 'missing assets reported success'
  item failed 'fonts Rec Mountain v1.3 (0/12)'
  # The installer calls this function in a soft-failure context. A successful
  # download is not an installation if the final filesystem write failed.
  bad=0; chmod() { return 7; }
  install_rec_mountain_fonts >"$out" 2>"$err" || :
  item failed 'fonts Rec Mountain v1.3 (file write)'
  ! grep -Eq '^Item: (installed|updated)' "$err" || fail 'failed font write reported as installed'
)
echo 'ok: font release install, current, and incomplete download'
# Fake CLIs check liveliness before a mutation and record only the operation.
# Retry the failed Claude update and the Copilot-only success, not a second
# copy of a successful Claude update. The version summary stays on stdout.
(
  plugin_ok=""
  fake_cli() {
    local cli="$1"; shift
    case "$*" in
      'plugin marketplace list --json') echo '[]' ;;
      'plugin list --json') echo '[{"id":"feature-crew@feature-crew","name":"feature-crew","marketplace":"feature-crew","enabled":true,"scope":"user","version":"2"},{"id":"retry@x","enabled":true,"scope":"user"},{"id":"other@x","enabled":true,"scope":"user"}]' ;;
      'plugin marketplace add '*) item installing "$cli marketplace feature-crew" ;;
      'plugin marketplace update') item refreshing 'claude marketplace all' ;;
      'plugin update '*) echo "$cli $3" >>"$t/commands"; [ "${reject:-no}" != "$3" ] || return 7 ;;
      *) fail 'unexpected plugin command' ;;
    esac
  }
  claude() { fake_cli claude "$@"; }; copilot() { fake_cli copilot "$@"; }
  ensure_cli_plugin feature-crew private-repo-url >"$out" 2>"$err"
  item ok 'claude marketplace feature-crew'; item updating 'claude plugin feature-crew@feature-crew'; item ok 'copilot plugin feature-crew@feature-crew'
  if grep -Fq private-repo-url "$err"; then fail 'marketplace URL in items'; fi
  rc=0; reject=retry@x plugin_cmd claude plugin update retry@x --scope user >>"$out" 2>>"$err" || rc=$?
  [ "$rc" = 7 ] || fail 'plugin command exit code changed'; item failed 'claude plugin retry@x'
  plugin_cmd copilot plugin update other@x >>"$out" 2>>"$err"
  update_claude_plugins "$plugin_ok" >>"$out" 2>>"$err"; item ok 'claude marketplace all'; item ok 'claude plugin retry@x'
  [ "$(grep -Fxc 'claude feature-crew@feature-crew' "$t/commands")" = 1 ] || fail 'repeated successful Claude update'
  [ "$(grep -Fxc 'claude retry@x' "$t/commands")" = 2 ] || fail 'failed Claude update not retried'
  grep -Fxq 'claude other@x' "$t/commands" || fail 'other CLI success suppressed Claude'
  if grep -E '^Item: (current|installed|updated) \| .* plugin ' "$err"; then fail 'version claim from a plugin command'; fi
  # An explicit second update in a sourced installer is a new sweep, not the
  # first sweep's redundant copy. It must still invoke this CLI.
  update_claude_plugins >>"$out" 2>>"$err"
  [ "$(grep -Fxc 'claude feature-crew@feature-crew' "$t/commands")" = 2 ] || fail 'later explicit update suppressed'
  before=$'claude\tfeature-crew@feature-crew\t1'; after="$(plugin_versions claude 2>>"$err")"
  [ "$after" = $'claude\tfeature-crew@feature-crew\t2\nclaude\tretry@x\t?\nclaude\tother@x\t?' ] || fail 'inventory stdout polluted'
  report_plugins "$before" "$after" >"$out" 2>>"$err"
  grep -Fxq 'Plugin updated: feature-crew@feature-crew 1 -> 2 (claude)' "$out" || fail 'plugin summary changed'
  plugin_cmd claude plugin update '/private-home/secret-path' --scope user >"$out" 2>"$err"
  item ok 'claude plugin'; ! grep -Fq secret-path "$err" || fail 'path used as plugin id in item'
  claude() {
    case "$*" in
      'plugin marketplace list --json') echo '[{"name":"mermaid-tty"}]' ;;
      'plugin list --json') echo '[]' ;;
      'plugin configure mermaid-tty@mermaid-tty --json') item checking 'claude plugin mermaid-tty@mermaid-tty theme'; echo '{}' ;;
      'plugin configure mermaid-tty@mermaid-tty --values-stdin') cat >/dev/null; return 7 ;;
    esac
  }
  ensure_mermaid_tty_plugin >"$out" 2>"$err"; item checking 'claude plugin mermaid-tty@mermaid-tty theme'; item ok 'claude marketplace mermaid-tty'; item failed 'claude plugin mermaid-tty@mermaid-tty theme'
  if grep -Fq 'theme=default' "$err"; then fail 'raw configure argument in item'; fi
  echo 'api_key = private-key' >"$HOME/.wakatime.cfg"
  ensure_wakatime_cfg_api_key "$HOME/.wakatime.cfg" >"$out" 2>"$err"
  [ "$(cat "$out")" = private-key ] && [ ! -s "$err" ] || fail 'private key accessor output changed'
  rm "$HOME/.wakatime.cfg"
  WAKATIME_NO_PROMPT=1 ensure_copilot_wakatime_plugin >"$out" 2>"$err"; item skipped 'copilot plugin copilot-cli-wakatime (no key)'
)
echo 'ok: marketplace and plugin commands, retry scope, and version summary'
# Run only the leading main sequence with inert external steps. Never launch
# the installer: the first link step is a sentinel before any home writes.
(
  is_macos() { return 0; }; herdr_step() { :; }; validate_manifest() { :; }; validate_local_overlay() { :; }
  fix_zsh_compaudit_permissions() { :; }; install_apollo_themes() { return "${theme_rc:-0}"; }
  link_manifest_files() { exit 19; }
  export SKIP_BREW=1 SKIP_OH_MY_ZSH=1 SKIP_NPM_GLOBALS=1
  # The browser setup now precedes links; keep its download/install inert here.
  export scripts_root="$t/inert-scripts"
  mkdir -p "$scripts_root/browser"
  printf '#!/bin/sh\nexit 0\n' >"$scripts_root/browser/install.sh"
  sed -n '/^if is_macos; then/,$p' "$repo/install.sh" >"$t/main"
  # Independent bash keeps errexit enabled in the main sequence.
  export -f is_macos herdr_step validate_manifest validate_local_overlay fix_zsh_compaudit_permissions install_apollo_themes link_manifest_files install_item install_step
  rc=0; /bin/bash -e "$t/main" >"$out" 2>"$err" || rc=$?; [ "$rc" = 19 ] || fail 'main sentinel'
  item skipped 'brew packages (SKIP_BREW=1)'; item skipped 'npm @github/copilot (SKIP_NPM_GLOBALS=1)'
  item skipped 'npm copilot-relay (SKIP_NPM_GLOBALS=1)'; item skipped 'shell oh-my-zsh (SKIP_OH_MY_ZSH=1)'; item active 'Apollo themes'
  rc=0; theme_rc=23 /bin/bash -e "$t/main" >"$out" 2>"$err" || rc=$?
  [ "$rc" = 23 ] || fail 'theme failure masked'; ! grep -Fq 'Item: active' "$err" || fail 'failed theme reported active'
)
echo 'ok: explicit skip flags and theme activation'
(
  repo_root="$t/managed"; manifest="$t/manifest"; export HERDR_SKIP_LINKS=''
  mkdir -p "$repo_root/config"; touch "$repo_root/config/sample"
  printf 'link\tconfig/sample\t.sample\nlink\tconfig/herdr/missing\t.missing\nfirefox\tconfig/sample\tuser.js\n' >"$manifest"
  link_manifest_files >"$out" 2>"$err"; item linked 'manifest links (1)'; item skipped 'manifest links (1 unavailable)'
  [ -L "$HOME/.sample" ] || fail 'manifest link not made'
  install_firefox_step >"$out" 2>"$err"; item skipped 'Firefox (use --firefox)'
  install_firefox=1 install_firefox_step >"$out" 2>"$err"; item skipped 'Firefox (no default profiles)'
  base="$HOME/Library/Application Support/Firefox"; mkdir -p "$base/private-profile/chrome"
  printf '[Install1]\nDefault=private-profile\n' >"$base/profiles.ini"
  install_firefox=1 install_firefox_step >"$out" 2>"$err"; item linked 'Firefox user.js'; item skipped 'Firefox oh-my-firefox (not a checkout)'
  ! grep -Eq 'private-profile|private-home' "$err" || fail 'private profile in item'
  local_root="$t/private-local"; export local_manifest="$local_root/manifest.tsv"; mkdir -p "$local_root/zsh"
  touch "$local_root/zsh/secret-host.zsh"; link_local_overlay >"$out" 2>"$err"
  item linked 'local overlay links (1)'; ! grep -Eq 'secret-host|private-local' "$err" || fail 'private overlay in item'
  shared="$t/private-config"; echo '{"mcpServers":{"private-name":{"token":"private-key"}}}' >"$shared"
  merge_shared_mcp "$shared" >"$out" 2>"$err"; item merged 'copilot MCP servers'
  import_copilot_mcp_into_claude >"$out" 2>>"$err"; item merged 'claude MCP servers'
  import_copilot_mcp_into_claude >"$out" 2>>"$err"; item current 'claude MCP servers'
  if grep -Fq private "$err"; then fail 'private MCP config in item'; fi
  echo 'bad JSON' >"$HOME/.config/github-copilot/mcp.json"; import_copilot_mcp_into_claude >"$out" 2>"$err"; item failed 'claude MCP servers'
  echo 'bad JSON' >"$shared"; merge_shared_mcp "$shared" >"$out" 2>"$err"; item failed 'copilot MCP servers'
)
echo 'ok: managed links, Firefox branches, and private MCP merges'
# Real staging and merge/link writes go only to this fixture, including chmod
# on the copied launchers. No real launchctl, curl, relay, sleep, or hook.
(
  repo_root="$t/service-source"; scripts_root="$repo_root/scripts"; manifest="$repo_root/manifest"
  mkdir -p "$scripts_root" "$repo_root/config"; cp -R "$repo/scripts/launchd" "$scripts_root/"; cp -R "$repo/config/launchd" "$repo_root/config/"; cp "$repo/config/manifest.tsv" "$manifest"
  have_cmd() { if [ "$1" = copilot-relay ]; then declare -F copilot-relay >/dev/null; else command -v "$1" >/dev/null 2>&1; fi; }
  # A successful bootstrap starts the fake relay listener; bootout stops it.
  launchctl() { case "$1" in print) return 1 ;; list) printf '4242\t0\tcom.d0n9x1n.copilot-relay\n' ;;
    bootout) rm -f "$t/listening" ;; bootstrap) [ "${bootstrap_rc:-0}" != 0 ] || touch "$t/listening"; return "${bootstrap_rc:-0}" ;; esac; }
  sleep() { :; }; curl() { echo "${health:-200}"; }; lsof() { [ -f "$t/listening" ] || return 1; echo 4242; }
  install_copilot_relay 501 >"$out" 2>"$err"; item skipped 'launchd copilot-relay (CLI unavailable)'
  copilot-relay() { :; }
  install_copilot_relay 501 >"$out" 2>"$err"; item skipped 'launchd copilot-relay (not authenticated)'
  install_copilot_relay_healthcheck 501 >"$out" 2>"$err"; item skipped 'launchd copilot-relay-healthcheck (relay unavailable)'
  mkdir -p "$HOME/.copilot-relay"; echo private-key >"$HOME/.copilot-relay/github_token"
  install_copilot_relay 501 >"$out" 2>"$err"; item healthy 'launchd copilot-relay'
  health=503 install_copilot_relay 501 >"$out" 2>"$err"; item failed 'launchd copilot-relay (health check)'
  copilot-relay() { return 1; }
  install_copilot_relay 501 >"$out" 2>"$err"; item failed 'launchd copilot-relay (stop)'
  copilot-relay() { touch "$t/listening"; }
  install_copilot_relay 501 >"$out" 2>"$err"; item failed 'launchd copilot-relay (port occupied)'
  copilot-relay() { :; }; rm -f "$t/listening"
  ! grep -Fq 'Item: healthy' "$err" || fail 'unhealthy relay reported healthy'
  install_copilot_relay_healthcheck 501 >"$out" 2>"$err"; item loaded 'launchd copilot-relay-healthcheck'
  install_copilot_relay 501 stage-only >"$out" 2>"$err"; item ready 'launchd copilot-relay (staged)'
  launchctl() { case "$1" in print) return 1 ;; kickstart) return 7 ;; bootstrap) return "${bootstrap_rc:-0}" ;; esac; }
  install_copilot_relay_healthcheck 501 >"$out" 2>"$err"; item loaded 'launchd copilot-relay-healthcheck'
  install_npm_cache_clean 501 >"$out" 2>"$err"; item loaded 'launchd npm-cache-clean'
  for service in install_copilot_relay install_copilot_relay_healthcheck install_npm_cache_clean; do
    health=503 bootstrap_rc=9 "$service" 501 >"$out" 2>"$err"
    grep -q '^Item: failed | launchd ' "$err" || fail "no bootstrap failure for $service"
    ! grep -Eq '^Item: (loaded|healthy)' "$err" || fail 'bootstrap failure reported success'
  done
  local_root="$t/private-overlay"; mkdir "$local_root"
  run_local_install_hook >"$out" 2>"$err"; item skipped 'local hook (not configured)'
  printf '[ -z "${DOT_CONFIGS_UU_RENDER:-}${DOT_CONFIGS_UU_SYNC_TOKEN:-}" ] || exit 5\n' >"$local_root/install.sh"
  DOT_CONFIGS_UU_SYNC_TOKEN=private-token run_local_install_hook >"$out" 2>"$err"; item ok 'local hook'
  echo 'exit 9' >>"$local_root/install.sh"; run_local_install_hook >"$out" 2>"$err"; item failed 'local hook (exit 9)'
  grep -Fq 'local install hook failed (exit 9)' "$out" || fail 'hook warning or status lost'
  ! grep -Fq private "$err" || fail 'private hook value in item'
)
# The skipped hook has no step of its own; don't misattribute it to Services.
(
  local_root="$t/absent-hook"; run_local_install_hook() { fail 'missing hook invoked'; }
  sed -n '/^# Last: the overlay/,$p' "$repo/install.sh" >"$t/hook-gate"
  source "$t/hook-gate" >"$out" 2>"$err"
  [ ! -s "$err" ] || fail 'missing optional hook reported under the preceding step'
)
echo 'ok: all three services, auth and health gates, and private hook status'
