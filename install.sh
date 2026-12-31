#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
config_root="${repo_root}/config"
scripts_root="${repo_root}/scripts"
manifest="${config_root}/manifest.tsv"
# A fork or private overlay keeps its own files here. Upstream never tracks
# local/, so these files never conflict with an upstream merge.
local_root="${DOT_CONFIGS_LOCAL:-${repo_root}/local}"
local_manifest="${local_root}/manifest.tsv"
install_log="${DOT_CONFIGS_INSTALL_LOG:-${HOME}/Library/Logs/dot-configs-install.log}"
source "${scripts_root}/apollo-theme.sh"
RED="$(printf '\033[31m')"
BOLD="$(printf '\033[1m')"
RESET="$(printf '\033[0m')"

setup_logging() {
  local log_dir
  log_dir="$(dirname "$install_log")"
  mkdir -p "$log_dir"
  if touch "$install_log" >/dev/null 2>&1; then
    exec > >(while IFS= read -r line; do
      printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$line"
    done | tee -a "$install_log") 2>&1
    echo "Install log: $install_log"
  else
    echo "Warning: cannot write install log at $install_log"
  fi
}

# --firefox also sets up Firefox. uu passes its own options through to here.
install_firefox=0
install_usage() {
  cat <<'USAGE'
Usage: ./install.sh [--firefox]

  --firefox  also set up Firefox: link user.js into each default profile and
             update the oh-my-firefox theme. Plain runs leave Firefox alone.
USAGE
}

parse_install_args() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --firefox) install_firefox=1 ;;
      -h|--help) install_usage; exit 0 ;;
      *) echo "install.sh: unknown option: $arg" >&2; install_usage >&2; exit 2 ;;
    esac
  done
}

if [ "${DOT_CONFIGS_INSTALL_LIB_ONLY:-0}" != "1" ]; then
  parse_install_args "$@"
  setup_logging
fi

is_macos() {
  [ "$(uname -s)" = "Darwin" ]
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

log_command() {
  local arg
  printf '+'
  for arg in "$@"; do
    printf ' %q' "$arg"
  done
  printf '\n'
  "$@"
}

# Name the install step that starts now, for uu's step list. The leading newline
# keeps the marker on its own line after output that ended without one; the
# epoch times the step from here, not from when the log catches up.
install_step() {
  printf '\nStep: %s @%s\n' "$1" "$(date +%s)"
}

# Private uu progress: stderr also reaches the renderer inside $(...).
install_item() {
  [ "${DOT_CONFIGS_UU_RENDER:-0}" = 1 ] || return 0
  case "$2" in *[[:cntrl:]]*) return 0 ;; esac
  printf '\nItem: %s | %s\n' "$1" "$2" >&2
}

# A registry response or release tag is data, not a path or a command line.
item_version() {
  [[ "$1" =~ ^v?[0-9][0-9A-Za-z.+_-]*$ ]]
}

# Announce before a slow command. Keep log_command's stdout and exit status.
item_command() {
  local activity="$1" result="$2" label="$3" rc
  shift 3
  install_item "$activity" "$label"
  if [ "$1" = brew ] && [ "${3:-}" = --cask ] && [ "${DOT_CONFIGS_UU_RENDER:-0}" = 1 ]; then
    if ! uu_sync brew-tty; then
      echo "Warning: $label skipped: terminal sync did not complete; run ./install.sh directly" >&2
      install_item failed "$label"
      return 1
    fi
  fi
  log_command "$@" || { rc=$?; install_item failed "$label"; return "$rc"; }
  [ -z "$result" ] || install_item "$result" "$label"
}

# Wait until uu's renderer has printed everything queued before this point, so a
# direct /dev/tty prompt cannot land on an open step row or ahead of an alert.
# Writes to stderr (same logging pipe even inside $(...)); no-op outside uu.
# Returns 1 when rendered without a sync channel, or on timeout/EOF, so callers
# skip /dev/tty prompts instead of printing them out of order.
uu_sync_seq=0
uu_sync() {
  local id ack="" fd="${DOT_CONFIGS_UU_SYNC_FD:-}" timeout="${DOT_CONFIGS_UU_SYNC_TIMEOUT:-60}" deadline rem
  if [ "${DOT_CONFIGS_UU_RENDER:-0}" = 1 ]; then
    [ -n "$fd" ] && [ -n "${DOT_CONFIGS_UU_SYNC_TOKEN:-}" ] || return 1
  else
    [ -n "$fd" ] && [ -n "${DOT_CONFIGS_UU_SYNC_TOKEN:-}" ] || return 0
  fi
  case "$fd" in
    *[!0-9]*)
      if [ "${DOT_CONFIGS_UU_RENDER:-0}" = 1 ]; then return 1; fi
      return 0 ;;
  esac
  fd="${fd#"${fd%%[!0]*}"}"
  if [ -z "$fd" ] || [ "$fd" -lt 3 ] 2>/dev/null; then
    if [ "${DOT_CONFIGS_UU_RENDER:-0}" = 1 ]; then return 1; fi
    return 0
  fi
  case "$timeout" in ""|*[!0-9]*) timeout=60 ;; esac
  timeout="${timeout#"${timeout%%[!0]*}"}"
  [ -n "$timeout" ] || timeout=60
  uu_sync_seq=$((uu_sync_seq + 1))
  id="${1:-sync}-$$-${uu_sync_seq}-${RANDOM:-0}"
  printf '\nStep: sync %s %s\n' "$DOT_CONFIGS_UU_SYNC_TOKEN" "$id" >&2
  deadline=$((SECONDS + timeout))
  while :; do
    rem=$((deadline - SECONDS))
    [ "$rem" -gt 0 ] || return 1
    IFS= read -r -t "$rem" -u "$fd" ack 2>/dev/null || return 1
    [ "$ack" = "$id" ] && return 0
  done
}

action_required() {
  printf '%s%sACTION REQUIRED:%s %s\n' "$RED" "$BOLD" "$RESET" "$*" >&2
}

version_at_least() {
  awk -v current="$1" -v required="$2" '
    BEGIN {
      if (split(current, have, "[.]") != 3 || split(required, need, "[.]") != 3) exit 1
      for (i = 1; i <= 3; i++) {
        if (have[i] !~ /^[0-9]+$/ || need[i] !~ /^[0-9]+$/) exit 1
        if ((have[i] + 0) > (need[i] + 0)) exit 0
        if ((have[i] + 0) < (need[i] + 0)) exit 1
      }
      exit 0
    }
  '
}

claude_code_version() {
  local output=""

  have_cmd claude || return 1
  output="$(command claude --version 2>/dev/null || true)"
  printf '%s\n' "$output" | sed -nE 's/^([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' | sed -n '1p'
}

ensure_claude_code_min_version() {
  local required="$1"
  local current=""

  local label="brew cask claude-code" result
  install_item checking "$label"
  current="$(claude_code_version || true)"
  if [ -n "$current" ] && version_at_least "$current" "$required"; then
    install_item current "$label $current"
    echo "Claude Code $current satisfies the required minimum v$required."
    return 0
  fi

  if brew list --cask claude-code >/dev/null 2>&1; then
    echo "Claude Code ${current:-unknown} is below required v$required; upgrading the Homebrew cask."
    result=updated
    if ! item_command updating "" "$label" brew upgrade --cask claude-code; then
      result=""
      echo "Warning: Homebrew could not upgrade the claude-code cask."
    fi
  else
    result=installed
    if ! item_command installing "" "$label" brew install --cask claude-code; then
      result=""
      echo "Warning: Homebrew could not install the claude-code cask."
    fi
  fi
  hash -r 2>/dev/null || true

  current="$(claude_code_version || true)"
  if [ -z "$current" ] || ! version_at_least "$current" "$required"; then
    [ -z "$result" ] || install_item failed "$label"
    action_required "Claude Code v$required or later is required for the native concurrent-subagent limit; found ${current:-no usable claude binary}."
    return 1
  fi
  [ -z "$result" ] || install_item "$result" "$label $current"
  echo "Claude Code $current satisfies the required minimum v$required."
}

prepend_path_dir() {
  local dir="$1"
  [ -d "$dir" ] || return 0
  case ":$PATH:" in
    *":$dir:"*) ;;
    *) PATH="${dir}:${PATH}" ;;
  esac
  export PATH
}

refresh_homebrew_path() {
  prepend_path_dir /usr/local/bin
  prepend_path_dir /opt/homebrew/bin
}

ensure_homebrew() {
  local installer=""

  install_item checking brew
  refresh_homebrew_path
  if have_cmd brew; then
    install_item ready brew
    return 0
  fi

  if ! have_cmd curl; then
    install_item failed "brew (curl unavailable)"
    echo "Error: Homebrew is missing and curl is not available to install it."
    return 1
  fi

  install_item installing brew
  echo "Homebrew not found. Installing Homebrew (this may prompt for your macOS password)."
  installer="$(mktemp -t homebrew-install.XXXXXX)"
  if ! log_command curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o "$installer" \
      || ! log_command /bin/bash "$installer"; then
    rm -f "$installer"
    install_item failed brew
    echo "Error: Homebrew installation failed. Install it from https://brew.sh/ and re-run."
    return 1
  fi
  rm -f "$installer"

  refresh_homebrew_path
  if ! have_cmd brew; then
    install_item failed "brew (not on PATH)"
    echo "Error: Homebrew installed but brew is not on PATH."
    return 1
  fi
  install_item installed brew
}

ensure_oh_my_zsh() {
  local installer="" rc

  install_item checking "shell oh-my-zsh"
  if [ -d "${HOME}/.oh-my-zsh/custom" ]; then
    install_item current "shell oh-my-zsh"
    return 0
  fi

  if ! have_cmd curl; then
    install_item skipped "shell oh-my-zsh (curl unavailable)"
    echo "Warning: oh-my-zsh is missing and curl is not available to install it (skipping)"
    return 1
  fi

  install_item installing "shell oh-my-zsh"
  echo "Installing oh-my-zsh (unattended; shell is not changed)."
  installer="$(mktemp -t oh-my-zsh-install.XXXXXX)"
  if ! log_command curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh -o "$installer" \
      || ! log_command env RUNZSH=no CHSH=no KEEP_ZSHRC=yes sh "$installer" "" --unattended; then
    rm -f "$installer"
    install_item failed "shell oh-my-zsh"
    echo "Warning: oh-my-zsh installation failed (skipping)"
    return 1
  fi
  rm -f "$installer"
  rc=$?; [ "$rc" = 0 ] || { install_item failed "shell oh-my-zsh"; return "$rc"; }
  install_item installed "shell oh-my-zsh"
}

fix_zsh_compaudit_permissions() {
  local insecure_dirs=""
  local dir=""
  local remaining="" audit_rc=0
  local label="shell zsh completions"

  if ! have_cmd zsh; then
    install_item skipped "$label (zsh unavailable)"
    echo "Skipping zsh compaudit permission fix: zsh not found."
    return 0
  fi

  run_zsh_compaudit() {
    zsh -fc '
    if command -v brew >/dev/null 2>&1; then
      brew_prefix="$(brew --prefix 2>/dev/null || true)"
      if [ -n "$brew_prefix" ] && [ -d "$brew_prefix/share/zsh-completions" ]; then
        fpath=("$brew_prefix/share/zsh-completions" $fpath)
      fi
    fi
    autoload -Uz compaudit
    compaudit 2>/dev/null
    '
  }

  install_item checking "$label"
  insecure_dirs="$(run_zsh_compaudit)" || audit_rc=$?

  if [ -z "$insecure_dirs" ]; then
    if [ "$audit_rc" = 0 ]; then install_item secure "$label"; else install_item failed "$label"; fi
    echo "zsh compaudit: completion directories are secure."
    return 0
  fi

  echo "zsh compaudit: fixing insecure completion directory permissions."
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    case "$dir" in
      /*) ;;
      *) continue ;;
    esac
    [ -e "$dir" ] || continue
    if chmod go-w "$dir" 2>/dev/null; then
      echo "Fixed zsh completion permissions: $dir"
    else
      echo "Warning: could not chmod go-w '$dir' (check owner/permissions)"
    fi
  done <<EOF
$insecure_dirs
EOF

  audit_rc=0; remaining="$(run_zsh_compaudit)" || audit_rc=$?
  if [ -n "$remaining" ]; then
    echo "Warning: zsh compaudit still reports insecure directories:"
    printf '%s\n' "$remaining"
  fi
  if [ -z "$remaining" ] && [ "$audit_rc" = 0 ]; then install_item fixed "$label"; else install_item failed "$label"; fi
}

ensure_npm_cli_latest() {
  local package="$1"
  local binary="$2"
  local current=""
  local latest="" label="npm $1" result
  install_item checking "$label"

  if ! have_cmd npm; then
    install_item skipped "$label (npm unavailable)"
    echo "Warning: npm not found; cannot install or update $package (skipping)"
    return 1
  fi

  if have_cmd "$binary"; then
    current="$(npm list -g "$package" --depth=0 --json 2>/dev/null \
      | node -e '
          let input = "";
          process.stdin.on("data", chunk => input += chunk);
          process.stdin.on("end", () => {
            try {
              const parsed = JSON.parse(input);
              const dep = parsed.dependencies && parsed.dependencies[process.argv[1]];
              if (dep && dep.version) process.stdout.write(dep.version);
            } catch {}
          });
        ' "$package" 2>/dev/null || true)"
    if [ -z "$current" ]; then
      install_item skipped "$label (not npm-managed)"
      echo "$binary already exists at $(command -v "$binary"), but $package is not tracked by npm; leaving it in place."
      return 0
    fi
  fi

  latest="$(npm view "$package" version || true)"
  if [ -z "$latest" ]; then
    install_item failed "$label (version lookup)"
    echo "Warning: could not check latest npm version for $package (skipping)"
    return 1
  fi

  if [ -n "$current" ]; then
    if [ "$current" = "$latest" ]; then
      item_version "$current" && label="$label $current"
      install_item current "$label"
      echo "$package is up to date ($current)."
      return 0
    fi
    result=updated
    if item_version "$current" && item_version "$latest"; then label="$label $current -> $latest"; fi
    install_item updating "$label"
    echo "Updating $package from $current to $latest."
  else
    result=installed
    item_version "$latest" && label="$label $latest"
    install_item installing "$label"
    echo "Installing $package@$latest."
  fi

  log_command npm install -g "${package}@latest" || {
    install_item failed "$label"
    echo "Warning: failed to install npm package '$package' (skipping)"
    return 1
  }
  install_item "$result" "$label"
}

install_npm_global_clis() {
  if ! have_cmd npm; then
    install_item skipped "npm @github/copilot (npm unavailable)"
    install_item skipped "npm copilot-relay (npm unavailable)"
    echo "Warning: npm not found; cannot install npm global CLIs (skipping)"
    return 1
  fi

  ensure_npm_cli_latest @github/copilot copilot || true
  ensure_npm_cli_latest copilot-relay copilot-relay || true
}

uninstall_npm_package_if_installed() {
  local package="$1"

  if ! have_cmd npm; then
    echo "Skipping npm uninstall for $package: npm not found."
    return 0
  fi

  if npm list -g "$package" --depth=0 >/dev/null 2>&1; then
    echo "Removing npm-installed $package."
    log_command npm uninstall -g "$package" || echo "Warning: failed to uninstall npm package '$package'"
  else
    echo "npm package '$package' is not installed globally."
  fi
}

uninstall_legacy_npm_binary() {
  local binary="$1"
  local expect_absent="${2:-1}"
  local npm_root=""
  local packages=""
  local package=""

  if ! have_cmd npm; then
    echo "Skipping legacy npm cleanup for $binary: npm not found."
    return 0
  fi
  if ! have_cmd node; then
    echo "Skipping legacy npm cleanup for $binary: node not found."
    return 0
  fi

  npm_root="$(npm root -g 2>/dev/null || true)"
  if [ -z "$npm_root" ] || [ ! -d "$npm_root" ]; then
    echo "Skipping legacy npm cleanup for $binary: cannot locate global npm root."
    return 0
  fi

  packages="$(node - "$npm_root" "$binary" <<'NODE' 2>/dev/null || true
const fs = require("node:fs");
const path = require("node:path");

const [, , root, binary] = process.argv;
const packageDirs = [];

for (const entry of fs.readdirSync(root, { withFileTypes: true })) {
  if (!entry.isDirectory() || entry.name.startsWith(".")) continue;
  if (entry.name.startsWith("@")) {
    const scopeDir = path.join(root, entry.name);
    for (const scoped of fs.readdirSync(scopeDir, { withFileTypes: true })) {
      if (scoped.isDirectory() && !scoped.name.startsWith(".")) {
        packageDirs.push(path.join(scopeDir, scoped.name));
      }
    }
  } else {
    packageDirs.push(path.join(root, entry.name));
  }
}

for (const packageDir of packageDirs) {
  try {
    const pkg = JSON.parse(fs.readFileSync(path.join(packageDir, "package.json"), "utf8"));
    if (pkg.bin && typeof pkg.bin === "object" && Object.prototype.hasOwnProperty.call(pkg.bin, binary)) {
      process.stdout.write(`${pkg.name}\n`);
    }
  } catch {}
}
NODE
)"

  if [ -n "$packages" ]; then
    while IFS= read -r package; do
      [ -n "$package" ] || continue
      echo "Removing legacy npm package $package (provides $binary)."
      log_command npm uninstall -g "$package" || echo "Warning: failed to uninstall legacy package '$package'"
    done <<EOF
$packages
EOF
  fi

  if [ "$expect_absent" = "1" ] && have_cmd "$binary"; then
    echo "Warning: legacy command '$binary' is still on PATH after cleanup"
  fi
}

prompt_wakatime_api_key() {
  local first=""
  local second=""
  local attempt=1

  if [ ! -t 0 ] || [ ! -r /dev/tty ]; then
    action_required "WakaTime API key missing; non-interactive shell cannot prompt. Create ~/.wakatime.cfg, then re-run install.sh."
    return 1
  fi

  action_required "WakaTime API key missing. Enter it twice on the terminal; input is hidden and not written to the install log."
  while [ "$attempt" -le 3 ]; do
    if ! uu_sync wakatime; then
      action_required "WakaTime API key prompt skipped: terminal sync did not complete. Create ~/.wakatime.cfg, then re-run install.sh."
      return 1
    fi
    printf '%s%sWakaTime API key:%s ' "$RED" "$BOLD" "$RESET" >/dev/tty
    IFS= read -r -s first </dev/tty
    printf '\n' >/dev/tty
    printf '%s%sWakaTime API key again:%s ' "$RED" "$BOLD" "$RESET" >/dev/tty
    IFS= read -r -s second </dev/tty
    printf '\n' >/dev/tty

    if [ -z "$first" ]; then
      action_required "WakaTime API key was empty; try again."
    elif [ "$first" != "$second" ]; then
      action_required "WakaTime API key entries did not match; try again."
    else
      printf '%s' "$first"
      return 0
    fi
    attempt=$((attempt + 1))
  done

  action_required "WakaTime API key was not written after 3 failed attempts."
  return 1
}

# Print the api_key from a WakaTime cfg, or nothing.
wakatime_cfg_key() {
  [ -f "$1" ] || return 0
  awk -F'= *' '/^api_key[[:space:]]*=/{print $2; exit}' "$1" | tr -d ' \r'
}

# The key from the cfg, or ask for one. WAKATIME_NO_PROMPT=1 only reads it:
# the WakaTime step before Plugins already asked once.
ensure_wakatime_cfg_api_key() {
  local cfg="$1"
  local key=""
  local tmp_cfg=""

  key="$(wakatime_cfg_key "$cfg")"
  if [ -n "$key" ]; then
    printf '%s' "$key"
    return 0
  fi
  [ "${WAKATIME_NO_PROMPT:-0}" = 1 ] && return 1

  key="$(prompt_wakatime_api_key || true)"
  if [ -z "$key" ]; then
    return 1
  fi

  mkdir -p "$(dirname "$cfg")"
  tmp_cfg="$(mktemp -t wakatime-cfg.XXXXXX)"
  if [ -f "$cfg" ]; then
    if grep -Eq '^[[:space:]]*api_key[[:space:]]*=' "$cfg"; then
      sed -E "s|^[[:space:]]*api_key[[:space:]]*=.*|api_key = ${key}|" "$cfg" >"$tmp_cfg"
    elif grep -Eq '^[[:space:]]*\[settings\][[:space:]]*$' "$cfg"; then
      awk -v key="$key" '
        /^[[:space:]]*\[settings\][[:space:]]*$/ && !inserted {
          print
          print "api_key = " key
          inserted = 1
          next
        }
        { print }
      ' "$cfg" >"$tmp_cfg"
    else
      cp "$cfg" "$tmp_cfg"
      printf '\n[settings]\n' >>"$tmp_cfg"
      printf 'api_key = %s\n' "$key" >>"$tmp_cfg"
    fi
  else
    {
      printf '[settings]\n'
      printf 'api_key = %s\n' "$key"
    } >"$tmp_cfg"
  fi
  mv "$tmp_cfg" "$cfg"
  chmod 600 "$cfg"
  echo "WakaTime: wrote API key to $cfg (secret not printed)" >&2
  printf '%s' "$key"
}

install_rec_mountain_fonts() {
  local api_url="https://api.github.com/repos/D0n9X1n/rec-mountain-fonts/releases/latest"
  local fonts_dir="${HOME}/Library/Fonts"
  local release_json=""
  local tag=""
  local marker=""
  local needs_install=0
  local installed=0
  local font=""
  local url=""
  local digest=""
  local expected_sha=""
  local actual_sha=""
  local tmp_font=""
  local target=""
  local font_names=(
    RecMonoSt.Helens-Bold.ttf
    RecMonoSt.Helens-BoldItalic.ttf
    RecMonoSt.Helens-Italic.ttf
    RecMonoSt.Helens-Regular.ttf
    RecSansMt.Baker-Bold.ttf
    RecSansMt.Baker-BoldItalic.ttf
    RecSansMt.Baker-Italic.ttf
    RecSansMt.Baker-Regular.ttf
    RecSerifMt.Adams-Bold.ttf
    RecSerifMt.Adams-BoldItalic.ttf
    RecSerifMt.Adams-Italic.ttf
    RecSerifMt.Adams-Regular.ttf
  )
  # Fonts from the retired MOSconfig/recursive-code-config release
  local retired_fonts=(
    RecMonoBaker-Bold.ttf
    RecMonoBaker-BoldItalic.ttf
    RecMonoBaker-Italic.ttf
    RecMonoBaker-Regular.ttf
  )

  local label="fonts Rec Mountain" result=installed write_failed=0
  install_item checking "$label"
  if ! have_cmd curl; then
    install_item skipped "$label (curl unavailable)"
    echo "Warning: curl not found; cannot download Rec Mountain Fonts (skipping)"
    return 1
  fi
  if ! have_cmd jq; then
    install_item skipped "$label (jq unavailable)"
    echo "Warning: jq not found; cannot parse Rec Mountain Fonts release (skipping)"
    return 1
  fi

  mkdir -p "$fonts_dir"
  rm -f "${fonts_dir}/.recursive-code-config.version" "${fonts_dir}/.m-fonts.version"
  for font in "${retired_fonts[@]}"; do
    if [ -f "${fonts_dir}/${font}" ]; then
      rm -f "${fonts_dir}/${font}"
      echo "Removed retired font ${font}"
    fi
  done

  marker="${fonts_dir}/.rec-mountain-fonts.version"
  release_json="$(mktemp -t rec-mountain-fonts-release.XXXXXX)"
  if ! log_command curl -fsSL "$api_url" -o "$release_json"; then
    rm -f "$release_json"
    install_item failed "$label (release lookup)"
    echo "Warning: failed to fetch Rec Mountain Fonts latest release metadata (skipping)"
    return 1
  fi

  tag="$(jq -r '.tag_name // empty' "$release_json")"
  if [ -z "$tag" ]; then
    rm -f "$release_json"
    install_item failed "$label (release tag missing)"
    echo "Warning: Rec Mountain Fonts release metadata did not include tag_name (skipping)"
    return 1
  fi

  if [ ! -f "$marker" ]; then
    needs_install=1
  elif [ "$(cat "$marker" 2>/dev/null || true)" != "$tag" ]; then
    result=updated
    needs_install=1
  fi
  for font in "${font_names[@]}"; do
    if [ ! -f "${fonts_dir}/${font}" ]; then
      needs_install=1
      break
    fi
  done

  item_version "$tag" && label="$label $tag"
  if [ "$needs_install" = "0" ]; then
    install_item current "$label"
    echo "Rec Mountain Fonts are up to date ($tag)."
    rm -f "$release_json"
    return 0
  fi

  if [ "$result" = updated ]; then install_item updating "$label"; else install_item installing "$label"; fi
  echo "Installing Rec Mountain Fonts release $tag."
  for font in "${font_names[@]}"; do
    url="$(jq -r --arg name "$font" '.assets[] | select(.name == $name) | .browser_download_url // empty' "$release_json")"
    digest="$(jq -r --arg name "$font" '.assets[] | select(.name == $name) | .digest // empty' "$release_json")"
    target="${fonts_dir}/${font}"

    if [ -z "$url" ]; then
      echo "Warning: Rec Mountain Fonts release $tag is missing asset $font"
      continue
    fi

    tmp_font="$(mktemp -t rec-mountain-fonts-font.XXXXXX)"
    if ! log_command curl -fL "$url" -o "$tmp_font"; then
      rm -f "$tmp_font"
      echo "Warning: failed to download $font"
      continue
    fi

    if [ -n "$digest" ] && have_cmd shasum; then
      expected_sha="${digest#sha256:}"
      actual_sha="$(shasum -a 256 "$tmp_font" | awk '{print $1}')"
      if [ "$actual_sha" != "$expected_sha" ]; then
        rm -f "$tmp_font"
        echo "Warning: sha256 mismatch for $font (expected $expected_sha, got $actual_sha)"
        continue
      fi
    fi

    # Called with || true in main: observe failed writes without changing
    # the existing errexit context, file operations, or legacy output.
    mv "$tmp_font" "$target"
    [ "$?" = 0 ] || write_failed=1
    chmod 644 "$target"
    [ "$?" = 0 ] || write_failed=1
    installed=$((installed + 1))
    echo "Installed font ${target#${HOME}/}"
  done

  rm -f "$release_json"
  if [ "$installed" -eq "${#font_names[@]}" ]; then
    printf '%s\n' "$tag" >"$marker"
    if [ "$?" = 0 ] && [ "$write_failed" = 0 ]; then
      install_item "$result" "$label"
    else
      install_item failed "$label (file write)"
    fi
    echo "Installed Rec Mountain Fonts $tag."
  else
    install_item failed "$label (${installed}/${#font_names[@]})"
    echo "Warning: installed ${installed}/${#font_names[@]} Rec Mountain Fonts"
    return 1
  fi
}

# Run one plugin install or update, as log_command does, and remember each one
# that succeeds so report_plugins can print its result.
plugin_ok=""
plugin_cmd() {
  local cli="$1" id="$4" activity=updating label="$1 plugin"
  [ "$3" != install ] || activity=installing
  [ "$cli" = copilot ] && id="${id##*/}" # wakatime/copilot-cli-wakatime lists by name
  [[ "$id" =~ ^[[:alnum:]][[:alnum:].@_-]*$ ]] && label="$label $id"
  item_command "$activity" ok "$label" "$@" || return
  plugin_ok="${plugin_ok}${cli}"$'\t'"${id}"$'\n'
}

# Print "cli<TAB>id<TAB>version" for each user plugin; built-in plugins ship with
# the CLI and are never installed or updated here. A failed list prints
# "cli<TAB>!" so report_plugins makes no version claim for that CLI.
plugin_versions() {
  local cli="$1" json
  have_cmd "$cli" && have_cmd jq || return 0
  install_item checking "$cli plugin versions"
  # A failed command or an answer that is not a JSON list is a failed list; an
  # empty list is "no plugins". A plugin without a version is listed as "?" so
  # it never looks newly installed.
  if ! json="$("$cli" plugin list --json 2>/dev/null)" \
      || ! printf '%s\n' "$json" | jq -se 'length == 1 and (.[0] | type) == "array"' >/dev/null 2>&1; then
    printf '%s\t!\n' "$cli"
    return 0
  fi
  case "$cli" in
    claude)
      printf '%s\n' "$json" | jq -r '.[]
        | select(.scope == "user" and (.id | endswith("@builtin") | not))
        | "claude\t\(.id)\t\(if ((.version // "") | tostring) == "" then "?" else (.version | tostring) end)"' 2>/dev/null \
        || printf 'claude\t!\n' ;;
    copilot)
      printf '%s\n' "$json" | jq -r '.[]
        | select(.source == "installed")
        | "copilot\t\(if (.marketplace // "") == "" then .name else "\(.name)@\(.marketplace)" end)\t\(if ((.version // "") | tostring) == "" then "?" else (.version | tostring) end)"' 2>/dev/null \
        || printf 'copilot\t!\n' ;;
  esac
}

# One "Plugin updated|installed|current: id version (cli)" line for each plugin
# command that succeeded, from the versions listed before and after. When either
# list failed for that CLI, print "Plugin ok: id (cli)" with no version claim.
report_plugins() {
  local before="$1" after="$2" seen="" cli id old new
  while IFS=$'\t' read -r cli id; do
    [ -n "$id" ] || continue
    case "$seen" in *"|$cli $id|"*) continue ;; esac
    seen="$seen|$cli $id|"
    case "$before" in *"$cli"$'\t!'*) echo "Plugin ok: $id ($cli)"; continue ;; esac
    case "$after" in *"$cli"$'\t!'*) echo "Plugin ok: $id ($cli)"; continue ;; esac
    # Read all of the input: an early awk exit would SIGPIPE printf under pipefail.
    old="$(awk -F'\t' -v c="$cli" -v i="$id" '$1 == c && $2 == i && v == "" { v = $3 } END { print v }' <<EOF
$before
EOF
)"
    new="$(awk -F'\t' -v c="$cli" -v i="$id" '$1 == c && $2 == i && v == "" { v = $3 } END { print v }' <<EOF
$after
EOF
)"
    if [ -z "$new" ] || [ "$new" = "?" ] || [ "$old" = "?" ]; then
      echo "Plugin ok: $id ($cli)"
    elif [ -z "$old" ]; then
      echo "Plugin installed: $id $new ($cli)"
    elif [ "$old" != "$new" ]; then
      echo "Plugin updated: $id $old -> $new ($cli)"
    else
      echo "Plugin current: $id $new ($cli)"
    fi
  done <<EOF
$plugin_ok
EOF
}

ensure_copilot_wakatime_plugin() {
  local wm_cfg="${HOME}/.wakatime.cfg"
  local wm_key=""
  local plugins=""

  if ! have_cmd copilot; then
    install_item skipped "copilot plugin copilot-cli-wakatime (CLI unavailable)"
    echo "copilot-cli-wakatime plugin: copilot CLI not on PATH — skipping plugin setup"
    return 0
  fi

  install_item checking "copilot plugin copilot-cli-wakatime"
  wm_key="$(ensure_wakatime_cfg_api_key "$wm_cfg" || true)"
  if [ -z "$wm_key" ]; then
    install_item skipped "copilot plugin copilot-cli-wakatime (no key)"
    echo "copilot-cli-wakatime plugin: no WakaTime API key available — skipping plugin setup"
    return 0
  fi

  uninstall_npm_package_if_installed @geeknees/copilot-cli-wakatime

  plugins="$(copilot plugin list 2>/dev/null || true)"
  if printf '%s\n' "$plugins" | grep -Eq '(^|[[:space:]])copilot-cli-wakatime([[:space:]@]|$)'; then
    plugin_cmd copilot plugin update copilot-cli-wakatime \
      || echo "Warning: copilot-cli-wakatime plugin update failed"
  else
    plugin_cmd copilot plugin install wakatime/copilot-cli-wakatime \
      || echo "Warning: copilot-cli-wakatime plugin install failed"
  fi
}

# Install or update a plugin from its same-named marketplace in each CLI on PATH.
# Both settings files declare the marketplace, so later runs update it instead
# of re-adding it.
ensure_cli_plugin() {
  local name="$1" repo="$2" cli
  local -a scope
  if ! have_cmd jq; then
    for cli in claude copilot; do install_item skipped "$cli plugin $name@$name (jq unavailable)"; done
    echo "$name plugin: jq not found — skipping plugin setup"
    return 0
  fi
  for cli in claude copilot; do
    have_cmd "$cli" || { install_item skipped "$cli plugin $name@$name (CLI unavailable)"; continue; }
    install_item checking "$cli marketplace $name"
    # Claude Code can hold a project or local copy too; manage only the user copy.
    scope=()
    [ "$cli" = claude ] && scope=(--scope user)
    if "$cli" plugin marketplace list --json 2>/dev/null | jq -e --arg name "$name" 'any(.[]; .name == $name)' >/dev/null; then
      item_command refreshing ok "$cli marketplace $name" "$cli" plugin marketplace update "$name" \
        || echo "Warning: $cli $name marketplace update failed"
    else
      item_command installing ok "$cli marketplace $name" "$cli" plugin marketplace add "$repo" \
        || { echo "Warning: $cli $name marketplace add failed"; install_item skipped "$cli plugin $name@$name (marketplace unavailable)"; continue; }
    fi
    install_item checking "$cli plugin $name@$name"
    if "$cli" plugin list --json 2>/dev/null | jq -e --arg cli "$cli" --arg name "$name" 'any(.[];
        (if $cli == "claude" then .id == "\($name)@\($name)" and .scope == "user"
         else .name == $name and .marketplace == $name end) and .enabled == true)' >/dev/null; then
      plugin_cmd "$cli" plugin update "$name@$name" ${scope[@]+"${scope[@]}"} \
        || echo "Warning: $cli $name plugin update failed"
    else
      plugin_cmd "$cli" plugin install "$name@$name" ${scope[@]+"${scope[@]}"} \
        || echo "Warning: $cli $name plugin install failed"
    fi
  done
}

# mermaid-tty is a Claude Code plugin that draws mermaid fences as box-drawing
# diagrams. Install or update it in Claude Code; settings.json declares and enables it.
ensure_mermaid_tty_plugin() {
  if ! have_cmd jq; then
    install_item skipped "claude plugin mermaid-tty@mermaid-tty (jq unavailable)"
    echo "mermaid-tty plugin: jq not found — skipping plugin setup"
    return 0
  fi
  have_cmd claude || { install_item skipped "claude plugin mermaid-tty@mermaid-tty (CLI unavailable)"; return 0; }
  install_item checking "claude marketplace mermaid-tty"
  if claude plugin marketplace list --json 2>/dev/null | jq -e 'any(.[]; .name == "mermaid-tty")' >/dev/null; then
    item_command refreshing ok "claude marketplace mermaid-tty" claude plugin marketplace update mermaid-tty \
      || echo "Warning: claude mermaid-tty marketplace update failed"
  else
    item_command installing ok "claude marketplace mermaid-tty" claude plugin marketplace add D0n9X1n/mermaid-tty \
      || { echo "Warning: claude mermaid-tty marketplace add failed"; install_item skipped "claude plugin mermaid-tty@mermaid-tty (marketplace unavailable)"; return 0; }
  fi
  install_item checking "claude plugin mermaid-tty@mermaid-tty"
  if claude plugin list --json 2>/dev/null | jq -e 'any(.[]; .id == "mermaid-tty@mermaid-tty" and .scope == "user" and .enabled == true)' >/dev/null; then
    plugin_cmd claude plugin update mermaid-tty@mermaid-tty --scope user \
      || echo "Warning: claude mermaid-tty plugin update failed"
  else
    plugin_cmd claude plugin install mermaid-tty@mermaid-tty --scope user --config theme=default \
      || echo "Warning: claude mermaid-tty plugin install failed"
  fi
  # Claude Code reports an option as not yet set until a value is saved, so save the
  # default theme once; a theme the user chose is kept.
  install_item checking "claude plugin mermaid-tty@mermaid-tty theme"
  if ! claude plugin configure mermaid-tty@mermaid-tty --json 2>/dev/null | jq -e '.inputs.theme' >/dev/null; then
    echo '{"theme":"default"}' | item_command running ok "claude plugin mermaid-tty@mermaid-tty theme" claude plugin configure mermaid-tty@mermaid-tty --values-stdin \
      || echo "Warning: claude mermaid-tty theme setup failed"
  else
    install_item current "claude plugin mermaid-tty@mermaid-tty theme"
  fi
}

# uu runs install.sh, so refresh every Claude Code marketplace and update each
# enabled user plugin too, such as the official LSP and WakaTime plugins. Project
# and local plugins belong to their repos and are left alone.
update_claude_plugins() {
  local ids id already_handled="${1:-}"
  have_cmd claude && have_cmd jq || { install_item skipped "claude marketplace all (CLI or jq unavailable)"; return 0; }
  item_command refreshing ok "claude marketplace all" claude plugin marketplace update \
    || echo "Warning: claude plugin marketplace update failed"
  install_item checking "claude enabled plugins"
  if ! ids="$(claude plugin list --json 2>/dev/null \
      | jq -r '.[] | select(.enabled == true and .scope == "user" and (.id | endswith("@builtin") | not)) | .id')"; then
    install_item failed "claude enabled plugins"
    echo "Warning: claude plugin list failed; skipping plugin updates"
    return 0
  fi
  for id in $ids; do
    # Only skip this CLI and exact id after an earlier successful command.
    case $'\n'"$already_handled" in *$'\nclaude\t'"$id"$'\n'*) continue ;; esac
    plugin_cmd claude plugin update "$id" --scope user \
      || echo "Warning: claude $id plugin update failed"
  done
}

# An old script install of Feature-Crew put fc-* agents and skills in
# ~/.claude, where they shadow the plugin. Remove those exact names once Claude
# Code lists the plugin enabled; leave linked folders and other files alone.
cleanup_legacy_feature_crew() {
  local claude_dir="${HOME}/.claude" name path
  local agents="fc-architect fc-developer fc-pm fc-qa-code fc-qa-spec fc-tech-lead"
  local skills="fc-brainstorm fc-build-or-fix fc-debug fc-explain fc-grill-me fc-research fc-review fc-second-opinion fc-ship fc-update"
  have_cmd claude && have_cmd jq || return 0
  claude plugin list --json 2>/dev/null \
    | jq -e 'any(.[]; .id == "feature-crew@feature-crew" and .enabled == true)' >/dev/null || return 0

  if [ ! -L "${claude_dir}/agents" ]; then
    for name in $agents; do
      path="${claude_dir}/agents/${name}.md"
      if [ -e "$path" ] || [ -L "$path" ]; then
        rm -rf "$path" && echo "Removed old Feature-Crew file: $path"
      fi
    done
  fi
  if [ ! -L "${claude_dir}/skills" ]; then
    for name in $skills; do
      path="${claude_dir}/skills/${name}"
      if [ -e "$path" ] || [ -L "$path" ]; then
        rm -rf "$path" && echo "Removed old Feature-Crew skill: $path"
      fi
    done
  fi
  path="${claude_dir}/feature-crew.sha256"
  if [ -e "$path" ] || [ -L "$path" ]; then
    rm -f "$path" && echo "Removed old Feature-Crew file: $path"
  fi
}

cleanup_legacy_wakatime_mcp() {
  local wm_dest="${HOME}/.local/share/wakatime-mcp"
  local copilot_mcp_pre="${HOME}/.config/github-copilot/mcp.json"
  local claude_user_json="${HOME}/.claude.json"
  local tmp_json=""

  if [ -d "$wm_dest" ]; then
    rm -rf "$wm_dest"
    echo "Removed legacy WakaTime MCP runtime at $wm_dest"
  fi

  if ! have_cmd jq; then
    echo "Warning: jq not found; cannot remove legacy WakaTime MCP entries"
    return 0
  fi

  if [ -f "$copilot_mcp_pre" ] && jq -e '.mcpServers.wakatime? != null' "$copilot_mcp_pre" >/dev/null 2>&1; then
    tmp_json="$(mktemp)"
    jq 'del(.mcpServers.wakatime)' "$copilot_mcp_pre" >"$tmp_json" \
      && mv "$tmp_json" "$copilot_mcp_pre" \
      && echo "Removed legacy WakaTime MCP from $copilot_mcp_pre" \
      || { rm -f "$tmp_json"; echo "Warning: failed to remove WakaTime MCP from $copilot_mcp_pre"; }
  fi

  if [ -f "$claude_user_json" ] && jq -e '.mcpServers.wakatime? != null' "$claude_user_json" >/dev/null 2>&1; then
    tmp_json="$(mktemp)"
    jq 'del(.mcpServers.wakatime)' "$claude_user_json" >"$tmp_json" \
      && mv "$tmp_json" "$claude_user_json" \
      && echo "Removed legacy WakaTime MCP from $claude_user_json" \
      || { rm -f "$tmp_json"; echo "Warning: failed to remove WakaTime MCP from $claude_user_json"; }
  fi
}

install_macos_deps() {
  ensure_homebrew || exit 1

  local claude_min_version="2.1.217"
  local font_casks=(
    font-symbols-only-nerd-font
    font-noto-color-emoji
  )
  local formulae=(
    autojump
    eza
    git
    jq
    neovim
    node
    python
    tmux
    shellcheck
    zsh-completions
    zsh-fast-syntax-highlighting
  )

  local formula
  for formula in "${formulae[@]}"; do
    install_item checking "brew formula $formula"
    if brew list --formula "$formula" >/dev/null 2>&1; then
      install_item current "brew formula $formula"
      echo "Homebrew formula '$formula' is already installed."
      continue
    fi
    item_command installing installed "brew formula $formula" brew install "$formula" || echo "Warning: failed to install formula '$formula' (skipping)"
  done

  install_item checking "brew formula wakatime-cli"
  if brew list --formula wakatime-cli >/dev/null 2>&1; then
    echo "Removing legacy Homebrew wakatime-cli; the Copilot WakaTime plugin manages its own CLI."
    item_command running removed "brew formula wakatime-cli" brew uninstall wakatime-cli || echo "Warning: failed to uninstall legacy wakatime-cli formula"
  else
    install_item skipped "brew formula wakatime-cli (not installed)"
  fi

  uninstall_npm_package_if_installed @anthropic-ai/claude-code
  ensure_claude_code_min_version "$claude_min_version" || exit 1

  # Recursive casks retired in favor of Rec Mountain Fonts (Rec Mono St.Helens / Rec Sans Mt.Baker / Rec Serif Mt.Adams)
  local retired_font_casks=(
    font-recursive
    font-recursive-mono-nerd-font
  )

  local cask
  for cask in "${retired_font_casks[@]}"; do
    install_item checking "brew cask $cask"
    if brew list --cask "$cask" >/dev/null 2>&1; then
      echo "Removing retired Homebrew cask '$cask'; Rec Mountain Fonts replaces it."
      item_command running removed "brew cask $cask" brew uninstall --cask "$cask" || echo "Warning: failed to uninstall cask '$cask'"
    else
      install_item skipped "brew cask $cask (not installed)"
    fi
  done

  for cask in "${font_casks[@]}"; do
    install_item checking "brew cask $cask"
    if brew list --cask "$cask" >/dev/null 2>&1; then
      install_item current "brew cask $cask"
      echo "Homebrew cask '$cask' is already installed."
      continue
    fi
    item_command installing installed "brew cask $cask" brew install --cask "$cask" || echo "Warning: failed to install cask '$cask' (skipping)"
  done

  install_rec_mountain_fonts || true
}

# Remove installer backups (<path>.bak.<digit>...) of one path. The quoted
# prefix keeps glob characters and newlines literal, so only this path's own
# backups match, never its parent folder or another file.
remove_backups_of() {
  local path="$1" dir backup status=0
  # Not $(dirname): command substitution drops trailing newlines in a name.
  case "$path" in
    */*) dir="${path%/*}"; dir="${dir:-/}" ;;
    *) dir=. ;;
  esac
  # A folder behind an unsearchable one looks missing; check the nearest
  # folder that exists before treating the parent as absent.
  while [ ! -e "$dir" ] && [ ! -L "$dir" ]; do
    case "$dir" in
      */*) dir="${dir%/*}"; dir="${dir:-/}" ;;
      *) dir=. ;;
    esac
  done
  if [ ! -r "$dir" ] || [ ! -x "$dir" ]; then
    echo "Error: cannot read $dir to remove old backups of $path" >&2
    return 1
  fi
  for backup in "$path".bak.[0-9]*; do
    [ -e "$backup" ] || [ -L "$backup" ] || continue
    rm -rf -- "$backup" || status=1
  done
  return "$status"
}

link_file() {
  local src="$1"
  local dest="$2"

  # A trailing slash would make rm follow a symlinked folder.
  case "$dest" in
    ''|*/|*/.|*/..|*/../*) echo "Error: unsafe link destination: $dest" >&2; return 1 ;;
  esac
  remove_backups_of "$dest" || return 1
  if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$src" ]; then
    return 0
  fi
  if [ -L "$dest" ]; then
    rm -f "$dest" || return 1
  elif [ -e "$dest" ]; then
    rm -rf "$dest" || return 1
    echo "Replaced $dest"
  fi
  mkdir -p "$(dirname "$dest")" || return 1
  ln -s "$src" "$dest"
}

old_source_for_destination() {
  case "$1" in
    .rmux.conf) printf '%s\n' "${repo_root}/.rmux.conf" ;;
    .tmux.conf) printf '%s\n' "${repo_root}/.tmux.conf" ;;
    .sonicterm/*) printf '%s\n' "${repo_root}/$1" ;;
    .claude/*) printf '%s\n' "${repo_root}/claude/${1#.claude/}" ;;
    .copilot/*) printf '%s\n' "${repo_root}/copilot/${1#.copilot/}" ;;
    .oh-my-zsh/custom/*) printf '%s\n' "${repo_root}/oh-my-zsh-custom/${1#.oh-my-zsh/custom/}" ;;
    .copilot-relay/config.yaml) printf '%s\n' "${repo_root}/.copilot-relay/config.yaml" ;;
  esac
}

migrate_managed_link() {
  local dest_rel="$1"
  local dest="${HOME}/${dest_rel}"
  local old_src=""
  local target=""

  old_src="$(old_source_for_destination "$dest_rel")"
  if [ -n "$old_src" ] && [ -L "$dest" ]; then
    target="$(readlink "$dest")"
    if [ "$target" = "$old_src" ]; then
      rm -f "$dest"
      echo "Migration: removed old managed link $dest"
    fi
  fi
}

# Herdr: config/apollo-config is the apollo-config submodule; every install moves it to
# apollo-config's latest main (.gitmodules: branch = main, ignore = all). Its update
# never stops the install. A conflict with local edits, or a failed fetch, keeps the
# current checkout: it is never rolled back to the older recorded commit. Rows whose
# source is missing (offline, or not checked out) are skipped and reported once by
# herdr_install_report.
HERDR_CONFLICT=0
HERDR_UPDATE_ERROR=""
herdr_submodule_update() {
  [ -f "$repo_root/.gitmodules" ] || return 0
  git config -f "$repo_root/.gitmodules" --get submodule.config/apollo-config.path >/dev/null 2>&1 || return 0
  local err sub="$repo_root/config/apollo-config" f
  # With a checkout, fetch first and look at the new main before moving to it.
  if [ -e "$sub/.git" ]; then
    if ! err="$(git -C "$sub" fetch -q origin 2>&1)"; then
      HERDR_UPDATE_ERROR="$(printf '%s' "$err" | tail -n 1)"
      echo "Herdr config: could not update config/apollo-config (${HERDR_UPDATE_ERROR}); kept the current checkout."
      return 0
    fi
    # Live settings.json and keys.json link into user/: a main without them would leave both links dangling.
    for f in user/settings.json user/keys.json; do
      if [ -f "$sub/$f" ] && ! git -C "$sub" cat-file -e "origin/main:$f" 2>/dev/null; then
        echo "Herdr config: apollo-config main has no user/ settings; kept the current checkout."
        return 0
      fi
    done
  fi
  if [ -e "$sub/.git" ]; then
    err="$(git -C "$repo_root" submodule update --remote --no-fetch config/apollo-config 2>&1)" && return 0
  else
    err="$(git -C "$repo_root" submodule update --init --remote config/apollo-config 2>&1)" && return 0
  fi
  case "$err" in
    *'would be overwritten'*|*'Please commit your changes'*|*'local changes'*)
      HERDR_CONFLICT=1
      echo "Herdr config: commit or discard local edits in config/apollo-config, then rerun ./install.sh" ;;
    *)
      HERDR_UPDATE_ERROR="$(printf '%s' "$err" | tail -n 1)"
      # Offline with a checkout: say so once; the rows still install from the current checkout.
      if [ -e "$repo_root/config/apollo-config/.git" ]; then
        echo "Herdr config: could not update config/apollo-config (${HERDR_UPDATE_ERROR}); kept the current checkout."
      fi ;;
  esac
  return 0
}

# herdr_unedited <settings|keys> <file>: the file is what the checkout before the update has. A keymap may
# also be one from before that, which an older install.sh wrote back over a newer one.
herdr_unedited() {
  local repo="$repo_root/config/apollo-config" path="user/$1.json" id rev
  id="$(git hash-object --no-filters "$2" 2>/dev/null)" && [ -n "$id" ] || return 1
  [ "$(git -C "$repo" rev-parse -q --verify "HEAD:$path" 2>/dev/null)" != "$id" ] || return 0
  [ "$1" = keys ] || return 1
  while IFS= read -r rev; do
    [ "$(git -C "$repo" rev-parse -q --verify "$rev:$path" 2>/dev/null)" != "$id" ] || return 0
  done < <(git -C "$repo" rev-list HEAD -- "$path" 2>/dev/null)
  return 1
}

# Live values win, unless nobody edited them: then the update's file is used. Before the submodule step, live settings.json and keys.json
# are read (through any link) into one temp folder; after it, they are written
# into config/apollo-config/user/ when they differ, and the temp folder is removed in
# the same step. No seed copy and no backup is kept. On first adoption (a
# regular keys.json), keys equal to Herdr's defaults keep the tracked keymap;
# other keys get the tracked overrides merged over them.
HERDR_SKIP_LINKS=""
# herdr_skip <settings|keys> <reason>: that live file could not be kept in config/apollo-config/user/, so it is
# not linked and stays exactly as it is. One warning; the rest of the install goes on.
herdr_skip() {
  HERDR_SKIP_LINKS="${HERDR_SKIP_LINKS}.config/apollo-app/$1.json"$'\n'
  echo "Warning: Herdr config: could not keep your live $1.json ($2); left it as it is and did not link it." >&2
}

# Returns 1 when any live value could not be saved; the submodule then stays where it is this run.
herdr_seed_capture() {
  local f live ok=0
  for f in settings keys; do
    live="$HOME/.config/apollo-app/$f.json"
    if [ ! -e "$live" ] && [ ! -L "$live" ]; then
      # Before the checkout was config/apollo-config, your edits were in config/herdr.
      live="$repo_root/config/herdr/user/$f.json"
      [ -f "$live" ] && ! git -C "$repo_root/config/herdr" diff --quiet HEAD -- "user/$f.json" 2>/dev/null || continue
      if cp "$live" "$1/$f.json" 2>/dev/null; then echo link >"$1/$f.kind"; else ok=1; fi
      continue
    fi
    if ! cp -L "$live" "$1/$f.json" 2>/dev/null; then
      rm -f "$1/$f.json"
      herdr_skip "$f" "could not read it"
      ok=1
      continue
    fi
    if [ ! -L "$live" ]; then echo file >"$1/$f.kind"
    elif herdr_unedited "$f" "$1/$f.json"; then
      echo same >"$1/$f.kind"
      # An old one in the checkout looks like an edit to git and would stay. Anything staged is a person's.
      if git -C "$repo_root/config/apollo-config" diff --cached --quiet -- "user/$f.json" 2>/dev/null \
        && ! git -C "$repo_root/config/apollo-config" diff --quiet -- "user/$f.json" 2>/dev/null \
        && cmp -s "$1/$f.json" "$repo_root/config/apollo-config/user/$f.json"; then
        git -C "$repo_root/config/apollo-config" checkout -q -- "user/$f.json"
      fi
    else echo link >"$1/$f.kind"; fi
    [ -s "$1/$f.kind" ] || ok=1
  done
  return "$ok"
}

# Live values could not be saved first, so updating the submodule could change a live file behind
# its link with nothing to restore it from. Keep the current checkout this run.
herdr_hold_pin() {
  echo "Warning: Herdr config: could not save your live settings first; left config/apollo-config at its current checkout. Rerun ./install.sh to update it." >&2
}

# herdr_seed_write <settings|keys> <file>: the value into config/apollo-config/user/, checked; else skip.
herdr_seed_write() {
  local dest="$repo_root/config/apollo-config/user/$1.json"
  cmp -s "$2" "$dest" && return 0
  if cat "$2" 2>/dev/null >"$dest" && cmp -s "$2" "$dest"; then
    echo "Herdr config: kept your live $1.json"
  else
    # The write may have cut the file short; keep the captured copy so the value is never lost.
    HERDR_SEED_KEEP=1
    herdr_skip "$1" "could not write config/apollo-config/user/$1.json"
  fi
}

herdr_seed_apply() {
  local seed="$1" user="$repo_root/config/apollo-config/user" defaults="$repo_root/config/apollo-config/data/herdr-default-keys.json"
  [ -d "$user" ] || return 0
  [ -f "$seed/settings.json" ] && [ "$(cat "$seed/settings.kind" 2>/dev/null)" != same ] && herdr_seed_write settings "$seed/settings.json"
  [ -f "$seed/keys.json" ] && [ "$(cat "$seed/keys.kind" 2>/dev/null)" != same ] || return 0
  if [ "$(cat "$seed/keys.kind" 2>/dev/null)" = file ] && [ -f "$defaults" ] && cmp -s "$seed/keys.json" "$defaults"; then
    return 0
  fi
  if ! jq -e . "$seed/keys.json" >/dev/null 2>&1; then
    herdr_skip keys "it is not valid JSON"
    return 0
  fi
  if [ "$(cat "$seed/keys.kind" 2>/dev/null)" = file ] && [ -f "$user/keys.overrides.json" ]; then
    if ! jq -S -s '.[0] * .[1] | walk(if type == "object" then with_entries(select(.value != null)) else . end)' \
        "$seed/keys.json" "$user/keys.overrides.json" >"$seed/keys.merged" 2>/dev/null \
      || ! mv -f "$seed/keys.merged" "$seed/keys.json"; then
      herdr_skip keys "could not merge the Apollo key overrides"
      return 0
    fi
  fi
  herdr_seed_write keys "$seed/keys.json"
}

# With no temp folder the live values cannot be read safely: a live file that differs from
# config/apollo-config/user/ is skipped, not replaced.
herdr_seed_unavailable() {
  local f live
  for f in settings keys; do
    live="$HOME/.config/apollo-app/$f.json"
    [ -e "$live" ] || [ -L "$live" ] || continue
    cmp -s "$live" "$repo_root/config/apollo-config/user/$f.json" 2>/dev/null || herdr_skip "$f" "no temp folder"
  done
}

# The checkout was config/herdr before. It goes once its edits of settings and keys are in the new one;
# anything else that is only there is yours and stays.
herdr_old_checkout() {
  local old="$repo_root/config/herdr" changes f
  [ -e "$old/.git" ] && [ -e "$repo_root/config/apollo-config/.git" ] || return 0
  if ! changes="$(git -C "$old" status --porcelain 2>/dev/null)" \
    || grep -qvE '^( M user/(settings|keys)\.json)?$' <<<"$changes" \
    || [ -n "$(git -C "$old" log --oneline --branches HEAD --not --remotes 2>/dev/null || echo unknown)" ]; then
    echo "Warning: Herdr config: config/herdr is config/apollo-config now, and the old folder has changes of yours; left it alone." >&2
    return 0
  fi
  for f in settings keys; do
    git -C "$old" diff --quiet HEAD -- "user/$f.json" || [ -e "$HOME/.config/apollo-app/$f.json" ] \
      || cmp -s "$old/user/$f.json" "$repo_root/config/apollo-config/user/$f.json" || return 0
  done
  rm -rf -- "$old"
}

herdr_skip_link() {
  case $'\n'"$HERDR_SKIP_LINKS" in *$'\n'"$1"$'\n'*) return 0 ;; esac
  return 1
}

herdr_install_prepare() {
  local seed
  HERDR_SKIP_LINKS=""
  HERDR_SEED_KEEP=0
  # Capture first: the submodule is updated only after every live value is safely saved.
  if ! seed="$(mktemp -d "${TMPDIR:-/tmp}/herdr-live.XXXXXX" 2>/dev/null)" || [ ! -d "$seed" ]; then
    herdr_hold_pin
    herdr_seed_unavailable
    return 0
  fi
  if herdr_seed_capture "$seed"; then
    herdr_submodule_update
  else
    herdr_hold_pin
  fi
  herdr_seed_apply "$seed"
  if [ "$HERDR_SEED_KEEP" = 1 ]; then
    echo "Warning: Herdr config: a live value could not be written back; your live values are kept in $seed." >&2
  else
    rm -rf -- "$seed"
    herdr_old_checkout
  fi
}

# Herdr TUI: the `herdr` terminal app reads only ~/.config/herdr/config.toml. Install generates it
# from config/apollo-config/themes/apollo.json, the theme the Herdr app loads, into a state file and links
# DEST to it. It never replaces or writes through anything it does not own; see wiki/Herdr.md.
herdr_tui_state() { printf '%s\n' "${HOME}/.local/state/dot-configs/herdr"; }

# herdr_tui_settings LIVE: print the values Herdr's Settings screen writes into config.toml (through the
# link) as TOML values "name auto indicators sound toast", "-" for one LIVE lacks. A missing LIVE prints
# all "-". 1 when LIVE exists but cannot be read as TOML (needs python3 3.11+ for tomllib), or holds a
# value outside the set that screen writes; see wiki/Herdr.md.
herdr_tui_settings() {
  local live="$1"
  [ -e "$live" ] || [ -L "$live" ] || { echo "- - - - -"; return 0; }
  have_cmd python3 || return 1
  python3 -I - "$live" <<'PY'
import json, sys
try:
    import tomllib
    with open(sys.argv[1], "rb") as f:
        cfg = tomllib.load(f)
except Exception:
    sys.exit(1)
# The names Herdr's Settings screen writes (herdr 0.9.5 src/config/theme.rs THEME_NAMES).
themes = {"catppuccin", "catppuccin-latte", "terminal", "tokyo-night", "tokyo-night-day", "dracula", "nord",
          "gruvbox", "gruvbox-light", "one-dark", "one-light", "solarized", "solarized-light", "kanagawa",
          "kanagawa-lotus", "rose-pine", "rose-pine-dawn", "vesper"}
rules = [(("theme", "name"), lambda v: isinstance(v, str) and v in themes),
         (("theme", "auto_switch"), lambda v: isinstance(v, bool)),
         (("ui", "status_indicators"), lambda v: v in ("dots", "symbols")),
         (("ui", "sound", "enabled"), lambda v: isinstance(v, bool)),
         (("ui", "toast", "delivery"), lambda v: v in ("off", "herdr", "terminal", "system"))]
out = []
for path, ok in rules:
    v = cfg
    for k in path[:-1]:
        v = v.get(k, {})
        if not isinstance(v, dict):
            sys.exit(1)  # e.g. [[ui.sound]]: a present parent that is not a table is not "absent"
    v = v.get(path[-1])
    if v is None:
        out.append("-")
    elif ok(v):
        out.append(json.dumps(v))
    else:
        sys.exit(1)
print(" ".join(out))
PY
}

# herdr_tui_sum FILE: a fingerprint of FILE ("absent" when there is none), to notice a write while install
# runs; 1 when FILE cannot be read, so two unreadable files never look the same.
herdr_tui_sum() {
  # From stdin, so two paths with the same bytes give the same fingerprint.
  if [ -e "$1" ] || [ -L "$1" ]; then cksum <"$1" 2>/dev/null; else echo absent; fi
}

# herdr_tui_generate THEME OUT [LIVE]: write the TUI config; 1 (OUT untouched) on a missing or bad color,
# or a bad Settings value in LIVE. Settings values in LIVE win over the defaults below.
herdr_tui_generate() {
  local theme="$1" out="$2" live="${3:-}" colors settings
  # \A and \z: a value with a trailing newline is not a color.
  colors="$(jq -ers 'if length != 1 then error("one document") else .[0] end | [.colors.accent, .colors.chrome, .colors.surface, .colors.selected, .colors.hover,
      .colors.dim, .colors.muted, .colors.foreground, .colors.done, .colors.working, .colors.blocked,
      .ansi[4], .ansi[5], .ansi[6]]
    | if all(type == "string" and test("\\A#[0-9a-fA-F]{6}\\z")) then join(" ") else error("bad color") end' \
    "$theme" 2>/dev/null)" || return 1
  local accent chrome surface selected hover dim muted foreground done working blocked blue mauve teal
  read -r accent chrome surface selected hover dim muted foreground done working blocked blue mauve teal <<<"$colors"
  settings="$(herdr_tui_settings "$live")" || return 1
  local name auto indicators sound toast
  read -r name auto indicators sound toast <<<"$settings"
  [ "$name" != - ] || name='"gruvbox"'
  [ "$auto" != - ] || auto=false
  [ "$indicators" != - ] || indicators='"dots"'
  {
    cat <<EOF &&
# Generated by dot-configs install.sh from config/apollo-config/themes/apollo.json; do not edit.
# Changes made in Herdr's Settings screen (theme, status indicators, sound, toasts) are kept.
onboarding = false

[ui]
status_indicators = ${indicators}
tab_bar_position = "bottom"
pane_outer_borders = false
pane_gaps = false
tab_bar_right = [{ type = "zoom" }, { type = "datetime", format = "%H:%M" }]
sidebar_start_collapsed = true
sidebar_collapsed_mode = "hidden"
prompt_new_tab_name = false
EOF
    { [ "$sound" = - ] || printf '\n[ui.sound]\nenabled = %s\n' "$sound"; } &&
    { [ "$toast" = - ] || printf '\n[ui.toast]\ndelivery = %s\n' "$toast"; } &&
    # The native tmux / RMUX keymap (config/tmux/tmux.conf, config/rmux/rmux.conf); see wiki/Herdr.md.
    cat <<'EOF' &&

[keys]
prefix = "ctrl+q"
reload_config = "prefix+r"
resize_mode = "prefix+shift+r"
split_vertical = "prefix+|"
split_horizontal = "prefix+minus"
copy_mode = ["prefix+v", "prefix+["]
rename_tab = ["prefix+n", "prefix+,"]
next_tab = "prefix+right"
previous_tab = ["prefix+left", "prefix+p"]
last_pane = ["prefix+tab", "prefix+;"]
cycle_pane_next = "prefix+o"
open_notification_target = "prefix+shift+o"
resize_pane_left = "prefix+H"
resize_pane_down = "prefix+J"
resize_pane_up = "prefix+K"
resize_pane_right = "prefix+L"
swap_pane_left = "prefix+alt+h"
swap_pane_down = "prefix+alt+j"
swap_pane_up = "prefix+alt+k"
swap_pane_right = "prefix+alt+l"
detach = "prefix+d"
close_tab = ["prefix+&", "prefix+shift+x"]
rename_workspace = ["prefix+$", "prefix+shift+w"]
workspace_picker = ["prefix+w", "prefix+s"]
settings = "prefix+shift+s"
EOF
    cat <<EOF &&

[theme]
name = ${name}
auto_switch = ${auto}

[theme.custom]
accent = "${accent}"
panel_bg = "${chrome}"
sidebar_bg = "${chrome}"
active_row_bg = "${surface}"
selection_bg = "${selected}"
surface0 = "${selected}"
surface1 = "${hover}"
surface_dim = "${surface}"
overlay0 = "${dim}"
overlay1 = "${muted}"
text = "${foreground}"
subtext0 = "${muted}"
mauve = "${mauve}"
green = "${done}"
yellow = "${working}"
peach = "${accent}"
red = "${blocked}"
blue = "${blue}"
teal = "${teal}"
EOF
    # apollo (ForYouzi/apollo-tui) is herdr with UX changes only; it reads these new keys from this same
    # file. Stock herdr ignores the [apollo] table and keeps every setting above. The tab bar follows
    # config/tmux/tmux.conf with the Apollo tmux theme: the bar color behind inactive and activity tabs.
    cat <<EOF &&

[apollo.ui]
host_hyperlinks = "always"
host_cwd = "osc7"
link_detect = "urls_and_paths"
tab_label = " {icon} {name}{zoom} "
tab_zoom_text = " ZOOM"
tab_caps = ["\\ue0ba", "\\ue0bc"]
tab_separator = " "
tab_bar_new_tab_button = false
tab_bar_left = [{ type = "session", pad = 1, fg = "${chrome}", bg = "${accent}", bold = true }]
tab_bar_right = [{ type = "prefix", text = "PREFIX", fg = "${muted}", bg = "${chrome}" }, { type = "datetime", format = "%H:%M", pad = 1, fg = "${muted}", bg = "${chrome}" }]
EOF
    cat <<'EOF' &&

[apollo.ui.tab_icons]
claude = ""
copilot = ""
default = ""
EOF
    cat <<EOF

[apollo.ui.tab_style.active]
fg = "${chrome}"
bg = "${blue}"
bold = true

[apollo.ui.tab_style.inactive]
fg = "${dim}"
bg = "${chrome}"

[apollo.ui.tab_style.activity]
fg = "${blocked}"
bg = "${chrome}"
bold = true

[apollo.ui.tab_style.bell]
fg = "${chrome}"
bg = "${blocked}"
bold = true
EOF
  } >"$out" || return 1
  chmod 644 "$out"
}

# herdr_tui_check FILE: `herdr config check` on FILE accepts it. Stock herdr reports the [apollo] table
# (apollo's UX keys) as its one known issue and keeps every other setting, so that report alone passes.
herdr_tui_check() {
  local out status=0
  out="$(HERDR_CONFIG_PATH="$1" herdr config check 2>&1)" || status=$?
  [ "$status" = 0 ] && return 0
  # Only the exit code stock herdr uses for issues, with exactly that one report; any other code is a failure.
  [ "$status" = 1 ] && [ "$out" = "config: issues found"$'\n'"unknown config section [apollo]; ignoring section" ]
}

herdr_tui_install() {
  local live="${HOME}/.config/herdr" state dest file theme="${repo_root}/config/apollo-config/themes/apollo.json" tmp made=0 changed=0 same
  state="$(herdr_tui_state)"; dest="${live}/config.toml"; file="${state}/config.toml"
  # Ownership first: only a missing DEST or our exact link (byte for byte) is ours.
  if [ -L "$dest" ]; then
    if [ "$(readlink -n "$dest"; echo x)" != "$file"x ]; then
      echo "Warning: kept $dest; to use the Apollo Herdr TUI config, move it aside and rerun install.sh." >&2; return 0
    fi
  elif [ -e "$dest" ]; then
    echo "Warning: kept $dest; to use the Apollo Herdr TUI config, move it aside and rerun install.sh." >&2; return 0
  fi
  # Both folders must be where they say (no link below $HOME), so neither can alias the other.
  # shortcut: a process that changes these folders or DEST while install runs (between a check and the
  # mv, or between `herdr config check` and the reload) is not guarded; that needs exact-path syscalls.
  if ! home_path_physical "$live" || ! home_path_physical "$state"; then
    echo "Warning: Herdr TUI: a linked folder is on the way to $dest or $state; left it alone." >&2; return 0
  fi
  if { [ -e "$file" ] || [ -L "$file" ]; } && { [ -L "$file" ] || [ ! -f "$file" ]; }; then
    echo "Warning: Herdr TUI: $file is not a regular file; left it alone." >&2; return 0
  fi
  if [ ! -f "$theme" ]; then
    echo "Warning: Herdr TUI: $theme is missing; kept the current Herdr TUI config." >&2; return 0
  fi
  mkdir -p "$state" || { echo "Warning: Herdr TUI: could not create $state." >&2; return 0; }
  # Herdr's Settings screen writes a few values into FILE through the link; they are carried over. One
  # snapshot of FILE is both read and compared, so a save while this runs is never mixed in or lost. A
  # FILE that cannot be read as TOML, or holds a value install does not know, is kept as it is.
  local snap before
  snap="$(mktemp "${state}/.config.toml.snap.XXXXXX")" || { echo "Warning: Herdr TUI: could not write in $state." >&2; return 0; }
  if [ -e "$file" ] && ! cat -- "$file" >"$snap" 2>/dev/null; then
    rm -f "$snap"; echo "Warning: Herdr TUI: could not read $file; kept it." >&2; return 0
  fi
  [ -e "$file" ] || rm -f "$snap"
  if ! before="$(herdr_tui_sum "$snap")"; then
    rm -f "$snap"; echo "Warning: Herdr TUI: could not read $file; kept it." >&2; return 0
  fi
  if ! herdr_tui_settings "$snap" >/dev/null; then
    rm -f "$snap"
    echo "Warning: Herdr TUI: could not read the Settings values in $file (needs python3 3.11+); kept it." >&2; return 0
  fi
  tmp="$(mktemp "${state}/.config.toml.XXXXXX")" || { rm -f "$snap"; echo "Warning: Herdr TUI: could not write in $state." >&2; return 0; }
  if ! herdr_tui_generate "$theme" "$tmp" "$snap"; then
    rm -f "$tmp" "$snap"
    echo "Warning: Herdr TUI: could not generate the config from $theme; kept the current Herdr TUI config." >&2; return 0
  fi
  # Same bytes and mode: nothing to do. Otherwise replace the file (never chmod in place, which would
  # also change a hard link elsewhere); only new bytes count as a change that needs a reload. Compared
  # with the snapshot, which cannot change under us; the live FILE is checked against it below.
  same=0; [ -e "$snap" ] && cmp -s "$tmp" "$snap" && same=1
  rm -f "$snap"
  # New bytes are installed only after herdr accepts them, so a fresh install without herdr links nothing.
  if [ "$same" = 0 ]; then
    if ! have_cmd herdr; then
      rm -f "$tmp"
      echo "Warning: Herdr TUI: herdr is not installed, so the new config cannot be checked; kept the current one." >&2; return 0
    fi
    if ! herdr_tui_check "$tmp"; then
      rm -f "$tmp"
      echo "Warning: herdr config check rejected the new Herdr TUI config; kept the current one." >&2; return 0
    fi
  fi
  # A Settings save while this ran would be lost by the replace: keep it, and pick it up next run.
  # shortcut: a save that lands after this read opens FILE and before the mv is not caught; closing that
  # window needs a lock Herdr's Settings writer does not take. Rerun install.sh after a Settings change.
  local now
  if ! now="$(herdr_tui_sum "$file")" || [ "$now" != "$before" ]; then
    rm -f "$tmp"
    echo "Warning: Herdr TUI: $file changed while install ran; kept it. Run install.sh again." >&2; return 0
  fi
  if [ "$same" = 1 ] && [ "$(stat -f '%Lp' "$file" 2>/dev/null || stat -c '%a' "$file")" = 644 ]; then
    rm -f "$tmp"
  elif mv -f "$tmp" "$file"; then
    [ "$same" = 1 ] || changed=1
  else
    rm -f "$tmp"; echo "Warning: Herdr TUI: could not update $file." >&2; return 0
  fi
  if [ ! -L "$dest" ]; then
    mkdir -p "$live" 2>/dev/null
    # -n, no -f: never replaces anything. A failed or misplaced link is reported, never cleaned up.
    if ! ln -sn "$file" "$dest" 2>/dev/null || [ ! -L "$dest" ] || [ "$(readlink -n "$dest"; echo x)" != "$file"x ]; then
      echo "Warning: Herdr TUI: could not link $dest to $file; check that folder." >&2; return 0
    fi
    made=1
    echo "Linked $dest to the Apollo Herdr TUI config."
  fi
  [ "$made" = 1 ] || [ "$changed" = 1 ] || return 0
  # DEST may have changed while this ran; check and reload only our own link.
  if [ ! -L "$dest" ] || [ "$(readlink -n "$dest"; echo x)" != "$file"x ]; then
    echo "Warning: $dest changed during install; the running Herdr was not reloaded." >&2; return 0
  fi
  have_cmd herdr || return 0
  # New bytes were checked before they replaced the file; a link to an unchanged file is checked here.
  if [ "$changed" = 0 ] && ! herdr_tui_check "$dest"; then
    echo "Warning: herdr config check failed for $dest; the running Herdr was not reloaded." >&2; return 0
  fi
  if [ -n "${HERDR_CONFIG_PATH:-}" ] && ! [ "$HERDR_CONFIG_PATH" -ef "$dest" ]; then
    echo "Note: HERDR_CONFIG_PATH points elsewhere; the running Herdr was not reloaded."; return 0
  fi
  herdr server reload-config >/dev/null 2>&1 \
    || echo "Warning: herdr server reload-config failed; restart Herdr to load $dest." >&2
  return 0
}

# True for a config/apollo-config row whose source is not here; such rows are skipped.
herdr_source_missing() {
  case "$1" in config/apollo-config/*) [ ! -f "${repo_root}/$1" ] ;; *) return 1 ;; esac
}

# Apollo.app, searched in ~/Applications then /Applications (APOLLO_APP_ROOTS,
# colon-separated, overrides the list for tests). Its settings are in
# ~/.config/apollo-app; install never installs the app.
apollo_app_path() {
  local IFS=: root
  for root in ${APOLLO_APP_ROOTS:-${HOME}/Applications:/Applications}; do
    if [ -n "$root" ] && [ -d "$root/Apollo.app" ]; then
      printf '%s\n' "$root/Apollo.app"
      return 0
    fi
  done
  return 1
}

# macOS: re-signing or copying Apollo.app drops its custom icon, so put the
# Apollo Dock icon back when it is missing. A failure warns and install goes on.
apollo_dock_icon() {
  is_macos || return 0
  local app script="${repo_root}/config/apollo-config/scripts/set-app-icon.sh"
  app="$(apollo_app_path)" || return 0
  [ -x "$script" ] || return 0
  "$script" --check --app "$app" >/dev/null 2>&1 && return 0
  "$script" --app "$app" || echo "Warning: could not set the Apollo Dock icon on $app; skipped." >&2
  return 0
}

# Worms.app, searched in ~/Applications then /Applications (WORMS_APP_ROOTS,
# colon-separated, overrides the list for tests). Install never installs Worms.
worms_app_path() {
  local IFS=: root
  for root in ${WORMS_APP_ROOTS:-${HOME}/Applications:/Applications}; do
    if [ -n "$root" ] && [ -d "$root/Worms.app" ]; then
      printf '%s\n' "$root/Worms.app"
      return 0
    fi
  done
  return 1
}

# Worms opens text and code files by default (macOS). For each type in
# scripts/worms-default-types.txt that Worms does not handle yet, Launch Services
# shows one "Use Worms?" dialog and the person decides. SKIP_WORMS_DEFAULTS=1
# skips the step.
set_worms_defaults() {
  is_macos || return 0
  [ "${SKIP_WORMS_DEFAULTS:-0}" = 1 ] && return 0
  local types="${repo_root}/scripts/worms-default-types.txt"
  worms_app_path >/dev/null && [ -f "$types" ] || return 0
  # shellcheck disable=SC2046 # one type id per word, by design
  osascript -l JavaScript "${repo_root}/scripts/worms-defaults.js" org.worms.editor apply \
    $(sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$types" | grep -v '^$') \
    || echo "Warning: could not set Worms as the default app for text files; skipped."
  return 0
}

# macOS: link ~/.local/bin/ww to the launcher inside Worms.app, so `ww .` works
# without the admin prompt that Worms' own Install ww needs for /usr/local/bin.
# Only a missing ww or an older link to a Worms.app launcher is (re)linked; any
# other file or link is someone else's and is left alone.
link_worms_launcher() {
  is_macos || return 0
  local app dest="${HOME}/.local/bin/ww" target current
  app="$(worms_app_path)" || return 0
  target="$app/Contents/MacOS/cli"
  [ -x "$target" ] || return 0
  if [ -L "$dest" ]; then
    current="$(readlink -n "$dest")"
    [ "$current" = "$target" ] && return 0
    case "$current" in
      */Worms.app/Contents/MacOS/cli) rm -f "$dest" ;;
      *) echo "Warning: $dest links to $current, not Worms; left it alone." >&2; return 0 ;;
    esac
  elif [ -e "$dest" ]; then
    echo "Warning: $dest is not a link; left it alone." >&2
    return 0
  fi
  mkdir -p "${HOME}/.local/bin" && ln -s "$target" "$dest" \
    || echo "Warning: could not link $dest to $target; skipped." >&2
  return 0
}

# herdr_step <function>: runs one Herdr step; a failure prints one warning and the install goes on.
herdr_step() {
  "$@" || echo "Warning: Herdr: $1 failed (exit $?); the rest of the install goes on." >&2
  return 0
}

herdr_install_report() {
  local skipped
  # The script that told agents about the old app's herdr-app command.
  if [ "$(readlink "$HOME/.local/bin/herdr-agent-context" 2>/dev/null)" = "$repo_root/config/herdr/agent/herdr-context.sh" ]; then
    rm -f "$HOME/.local/bin/herdr-agent-context"
  fi
  skipped="$(awk -F'\t' '$2 ~ /^config\/apollo-config\// {print $2}' "$manifest" | while IFS= read -r src; do
    [ -f "${repo_root}/${src}" ] || echo x; done | grep -c x || true)"
  [ "$HERDR_CONFLICT" = 1 ] && return 0
  if [ "${skipped:-0}" -gt 0 ]; then
    echo "Herdr config: config/apollo-config is not checked out${HERDR_UPDATE_ERROR:+ ($HERDR_UPDATE_ERROR)}; skipped ${skipped} Herdr rows. Rerun ./install.sh when online."
  fi
}

validate_manifest() {
  local type source destination extra
  local seen_destinations=""

  [ -f "$manifest" ] || {
    echo "Error: missing config manifest: $manifest" >&2
    return 1
  }

  while IFS=$'\t' read -r type source destination extra; do
    case "$type" in
      ''|'#'*) continue ;;
      link|copy|merge|render|firefox) ;;
      *) echo "Error: unknown manifest type '$type'" >&2; return 1 ;;
    esac
    [ -z "$extra" ] || {
      echo "Error: manifest row has more than three fields: $source" >&2
      return 1
    }
    [ -n "$source" ] && [ -n "$destination" ] || {
      echo "Error: incomplete manifest row" >&2
      return 1
    }
    case "$source" in
      /*|*'..'*) echo "Error: unsafe manifest source: $source" >&2; return 1 ;;
      config/*|scripts/*) ;;
      *) echo "Error: manifest source must be under config/ or scripts/: $source" >&2; return 1 ;;
    esac
    case "$destination" in
      /*|*'..'*|*/|*/.) echo "Error: unsafe manifest destination: $destination" >&2; return 1 ;;
    esac
    if [ ! -f "${repo_root}/${source}" ] && ! herdr_source_missing "$source"; then
      echo "Error: missing manifest source: $source" >&2
      return 1
    fi
    case $'\n'"${seen_destinations}"$'\n' in
      *$'\n'"${destination}"$'\n'*) echo "Error: duplicate manifest destination: $destination" >&2; return 1 ;;
    esac
    seen_destinations="${seen_destinations}${seen_destinations:+$'\n'}${destination}"
  done <"$manifest"
}

# local/manifest.tsv takes link rows only. Sources are relative to the
# overlay; destinations may not reuse an upstream destination or the reserved
# zzz-local-* zsh names.
validate_local_overlay() {
  local type source destination extra upstream_destinations
  local seen_destinations=""

  if [ -n "${DOT_CONFIGS_LOCAL:-}" ]; then
    case "$DOT_CONFIGS_LOCAL" in
      /*) ;;
      *) echo "Error: DOT_CONFIGS_LOCAL must be an absolute path: $DOT_CONFIGS_LOCAL" >&2; return 1 ;;
    esac
    [ -d "$local_root" ] || {
      echo "Error: DOT_CONFIGS_LOCAL folder not found: $local_root" >&2
      return 1
    }
  fi
  [ -f "$local_manifest" ] || return 0

  upstream_destinations="$(grep -Ev '^(#|$)' "$manifest" | awk -F'\t' '$1 != "firefox" {print $3}')"
  while IFS=$'\t' read -r type source destination extra || [ -n "$type" ]; do
    case "$type" in
      ''|'#'*) continue ;;
      link) ;;
      *) echo "Error: local manifest supports only link rows, not '$type'" >&2; return 1 ;;
    esac
    [ -z "$extra" ] || {
      echo "Error: local manifest row has more than three fields: $source" >&2
      return 1
    }
    [ -n "$source" ] && [ -n "$destination" ] || {
      echo "Error: incomplete local manifest row" >&2
      return 1
    }
    case "$source" in
      /*|*'..'*) echo "Error: unsafe local manifest source: $source" >&2; return 1 ;;
    esac
    case "$destination" in
      /*|*'..'*|*/|*/.) echo "Error: unsafe local manifest destination: $destination" >&2; return 1 ;;
      .oh-my-zsh/custom/zzz-local-*)
        echo "Error: $destination is reserved for local/zsh/*.zsh" >&2
        return 1
        ;;
    esac
    [ -f "${local_root}/${source}" ] || {
      echo "Error: missing local manifest source: ${local_root}/${source}" >&2
      return 1
    }
    case $'\n'"${upstream_destinations}"$'\n' in
      *$'\n'"${destination}"$'\n'*)
        echo "Error: local manifest destination is managed upstream: $destination" >&2
        return 1
        ;;
    esac
    case $'\n'"${seen_destinations}"$'\n' in
      *$'\n'"${destination}"$'\n'*) echo "Error: duplicate local manifest destination: $destination" >&2; return 1 ;;
    esac
    seen_destinations="${seen_destinations}${seen_destinations:+$'\n'}${destination}"
  done <"$local_manifest"
}

# Link local/manifest.tsv rows, then local/zsh/*.zsh as zzz-local-NAME.zsh so
# oh-my-zsh loads them after every upstream helper.
link_local_overlay() {
  local type source destination extra file dest name linked=0
  local custom="${HOME}/.oh-my-zsh/custom"

  # zzz-local-* links belong to the overlay: drop any that no longer match it.
  for dest in "${custom}"/zzz-local-*.zsh; do
    [ -L "$dest" ] || continue
    name="${dest##*/zzz-local-}"
    if [ "$(readlink "$dest")" != "${local_root}/zsh/${name}" ] || [ ! -f "${local_root}/zsh/${name}" ]; then
      rm -f "$dest" && echo "Removed old local link: $dest"
    fi
  done
  [ -d "$local_root" ] || return 0

  if [ -f "$local_manifest" ]; then
    while IFS=$'\t' read -r type source destination extra || [ -n "$type" ]; do
      [ "$type" = "link" ] || continue
      link_file "${local_root}/${source}" "${HOME}/${destination}"
      linked=$((linked + 1))
    done <"$local_manifest"
  fi
  for file in "${local_root}"/zsh/*.zsh; do
    [ -f "$file" ] || continue
    link_file "$file" "${custom}/zzz-local-${file##*/}"
    linked=$((linked + 1))
  done
  [ "$linked" = 0 ] || install_item linked "local overlay links ($linked)"
  echo "Linked local overlay from $local_root"
}

# Run local/install.sh last, with Bash from the overlay folder, when it
# exists. DOT_CONFIGS_LOCAL holds the overlay path. Its failure only warns:
# private steps never stop an upstream install.
run_local_install_hook() {
  local rc
  [ -f "${local_root}/install.sh" ] || { install_item skipped "local hook (not configured)"; return 0; }
  echo "Local install hook: ${local_root}/install.sh"
  (
    sync_fd="${DOT_CONFIGS_UU_SYNC_FD:-}"
    case "$sync_fd" in
      ""|*[!0-9]*) ;;
      *)
        sync_fd="${sync_fd#"${sync_fd%%[!0]*}"}"
        [ -n "$sync_fd" ] && [ "$sync_fd" -ge 3 ] 2>/dev/null && eval "exec ${sync_fd}<&-" 2>/dev/null || true ;;
    esac
    unset DOT_CONFIGS_UU_RENDER DOT_CONFIGS_UU_SYNC_FD DOT_CONFIGS_UU_SYNC_TOKEN
    cd "$local_root" && DOT_CONFIGS_LOCAL="$local_root" bash ./install.sh
  ) || {
    rc=$?; install_item failed "local hook (exit $rc)"
    echo "Warning: local install hook failed (exit $rc); continuing"
    return 0
  }
  install_item ok "local hook"
}

# Each Firefox install's default profile, one absolute path per line, from the
# [Install*] sections of profiles.ini.
firefox_profiles() {
  local base="${HOME}/Library/Application Support/Firefox" rel
  [ -f "${base}/profiles.ini" ] || return 0
  awk -F= '/^\[/{install=($0 ~ /^\[Install/)} install && $1=="Default"{print $2}' "${base}/profiles.ini" \
    | while IFS= read -r rel; do
      case "$rel" in
        ''|/*|*'..'*) continue ;;
      esac
      [ -d "${base}/${rel}" ] && printf '%s\n' "${base}/${rel}"
    done
}

# Keep the oh-my-firefox theme in a profile's chrome/ folder current: clone it
# when missing, fast-forward it when clean, and otherwise leave it alone.
ensure_oh_my_firefox() {
  local chrome="$1" origin branch tmp
  local url="${DOT_CONFIGS_OH_MY_FIREFOX_URL:-https://github.com/MOSconfig/oh-my-firefox.git}"
  local -a git_env=(GIT_TERMINAL_PROMPT=0)
  [ -n "${GIT_SSH_COMMAND:-}" ] || git_env+=(GIT_SSH_COMMAND='ssh -o BatchMode=yes')

  if [ ! -e "$chrome" ]; then
    # Clone beside the profile, then move it in, so a failed clone never
    # leaves a partial chrome/ behind.
    install_item installing "Firefox oh-my-firefox"
    tmp="$(mktemp -d "${chrome}.clone.XXXXXX")" || { install_item failed "Firefox oh-my-firefox"; return 0; }
    if env "${git_env[@]}" git clone --quiet "$url" "${tmp}/repo" 2>/dev/null \
        && mv "${tmp}/repo" "$chrome"; then
      install_item installed "Firefox oh-my-firefox"
      echo "Cloned oh-my-firefox into $chrome"
    else
      install_item failed "Firefox oh-my-firefox"
      echo "Warning: could not clone oh-my-firefox into $chrome"
    fi
    case "$tmp" in
      "${chrome}".clone.??????) rm -rf -- "$tmp" ;;
    esac
    return 0
  fi
  if [ ! -d "${chrome}/.git" ]; then
    install_item skipped "Firefox oh-my-firefox (not a checkout)"
    echo "Leaving $chrome alone: it is not a Git checkout of oh-my-firefox."
    return 0
  fi
  origin="$(git -C "$chrome" remote get-url origin 2>/dev/null || true)"
  case "$origin" in
    *[/:]MOSconfig/oh-my-firefox|*[/:]MOSconfig/oh-my-firefox.git|"$url") ;;
    *) install_item skipped "Firefox oh-my-firefox (other origin)"; echo "Leaving $chrome alone: origin is ${origin:-missing}, not oh-my-firefox."; return 0 ;;
  esac
  if [ -n "$(git -C "$chrome" status --porcelain --untracked-files=no)" ] \
      || ! branch="$(git -C "$chrome" symbolic-ref --quiet --short HEAD)" \
      || ! git -C "$chrome" rev-parse --abbrev-ref '@{upstream}' >/dev/null 2>&1; then
    install_item skipped "Firefox oh-my-firefox (local checkout)"
    echo "Leaving $chrome alone: it has local changes, a detached HEAD, or no upstream."
    return 0
  fi
  install_item refreshing "Firefox oh-my-firefox"
  if env "${git_env[@]}" git -C "$chrome" pull --ff-only --quiet 2>/dev/null; then
    install_item ok "Firefox oh-my-firefox"
    echo "oh-my-firefox in $chrome is at $(git -C "$chrome" rev-parse --short HEAD) ($branch)"
  else
    install_item failed "Firefox oh-my-firefox"
    echo "Warning: could not fast-forward oh-my-firefox in $chrome; update it by hand."
  fi
}

# Link the managed user.js into every default profile and keep its theme
# current. Firefox reads both at its next start.
install_firefox_config() {
  local profile source destination type profiles=0
  install_item checking "Firefox profiles"
  while IFS= read -r profile; do
    profiles=$((profiles + 1))
    while IFS=$'\t' read -r type source destination; do
      [ "$type" = "firefox" ] || continue
      link_file "${repo_root}/${source}" "${profile}/${destination}"
      install_item linked "Firefox user.js"
    done <"$manifest"
    ensure_oh_my_firefox "${profile}/chrome"
    echo "Firefox profile configured: $profile"
  done < <(firefox_profiles)
  [ "$profiles" != 0 ] || install_item skipped "Firefox (no default profiles)"
}

# Firefox changes only with --firefox, so a routine uu never touches it. Existing
# user.js links still follow the repo.
install_firefox_step() {
  if [ "$install_firefox" = 1 ]; then
    install_firefox_config
  else
    install_item skipped "Firefox (use --firefox)"
    echo "Firefox: skipped; run uu --firefox or ./install.sh --firefox to set it up."
  fi
}

manifest_source_for_destination() {
  local expected_type="$1"
  local expected_destination="$2"
  local type source destination

  while IFS=$'\t' read -r type source destination; do
    if [ "$type" = "$expected_type" ] && [ "$destination" = "$expected_destination" ]; then
      printf '%s\n' "${repo_root}/${source}"
      return 0
    fi
  done <"$manifest"

  echo "Error: manifest has no $expected_type entry for $expected_destination" >&2
  return 1
}

link_manifest_files() {
  local type source destination herdr_failed="" linked=0 skipped=0
  install_item checking "manifest links"
  while IFS=$'\t' read -r type source destination; do
    [ "$type" = "link" ] || continue
    if herdr_source_missing "$source" || herdr_skip_link "$destination"; then
      skipped=$((skipped + 1)); continue
    fi
    case "$source" in
      # A Herdr row that cannot be linked is left as it is; one warning at the end, and the
      # install goes on. Other rows keep their behavior.
      config/apollo-config/*)
        if ! { migrate_managed_link "$destination" && link_file "${repo_root}/${source}" "${HOME}/${destination}"; } 2>/dev/null; then
          herdr_failed="${herdr_failed}${herdr_failed:+, }${destination}"
          continue
        fi ;;
      *)
        migrate_managed_link "$destination"
        link_file "${repo_root}/${source}" "${HOME}/${destination}" ;;
    esac
    linked=$((linked + 1))
    case "$source" in
      config/apollo-config/*.sh) chmod +x "${repo_root}/${source}" 2>/dev/null || true ;;
      *.sh) chmod +x "${repo_root}/${source}" ;;
    esac
  done <"$manifest"
  [ "$linked" = 0 ] || install_item linked "manifest links ($linked)"
  [ "$skipped" = 0 ] || install_item skipped "manifest links ($skipped unavailable)"
  if [ -n "$herdr_failed" ]; then
    install_item failed "Herdr manifest links"
    echo "Warning: Herdr config: could not link ${herdr_failed}; left them as they are." >&2
  fi
}

# copy rows install real files: Herdr does not load a mod's svg()/image() assets
# through links. No backup is made. A destination that is a link into this
# repo's worktrees is replaced by the copy; any other link, or a folder, is left
# alone with a warning. The state file records "<sha256>  <destination>" for
# every installed copy, so when a row goes away its copy is removed only while
# its bytes are still the ones installed; an edited copy is kept and dropped.
copy_state_file() { printf '%s\n' "${HOME}/.local/state/dot-configs/copy-manifest"; }

file_sha256() {
  if have_cmd shasum; then shasum -a 256 "$1"; else sha256sum "$1"; fi | cut -c1-64
}

link_points_into_repo() {
  local link="$1" target dir root
  target="$(readlink "$link")" || return 1
  case "$target" in /*) ;; *) target="$(dirname "$link")/$target" ;; esac
  dir="$(cd "$(dirname "$target")" 2>/dev/null && pwd -P)" || return 1
  while IFS= read -r root; do
    root="$(cd "$root" 2>/dev/null && pwd -P)" || continue
    case "$dir/" in "$root"/*) return 0 ;; esac
  done < <(git -C "$repo_root" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
  return 1
}

# copy rows may write or delete only inside ~/.config/apollo-app/mods/, physically: every folder that
# already exists between $HOME and the destination's folder must be a real folder (no link), so a
# linked mod folder, mods folder or ~/.config can never send a write or a delete elsewhere.
copy_dest_ok() {
  local dest="$1" root="${HOME}/.config/apollo-app/mods"
  case "$dest" in "$root"/?*) ;; *) return 1 ;; esac
  case "$dest" in */../*|*/./*|*/..|*/.) return 1 ;; esac
  home_path_physical "$(dirname "$dest")"
}

# home_path_physical FOLDER: FOLDER (under $HOME) is where its path says. The first part of it that
# exists must be a real folder whose physical path is $HOME's plus the rest, so no link below $HOME
# (dangling or not) can send a write elsewhere. $HOME itself is the trusted anchor.
home_path_physical() {
  local a="$1" hp ap
  case "$a" in "$HOME"|"$HOME"/*) ;; *) return 1 ;; esac
  # The x keeps a trailing newline in a folder name, which $( ) would strip.
  hp="$(cd "$HOME" 2>/dev/null && pwd -P && echo x)" || return 1
  while [ ! -e "$a" ] && [ ! -L "$a" ]; do a="$(dirname "$a"; echo x)"; a="${a%$'\n'x}"; done
  [ -d "$a" ] || return 1
  ap="$(cd "$a" 2>/dev/null && pwd -P && echo x)" || return 1
  [ "${ap%$'\n'x}" = "${hp%$'\n'x}${a#"$HOME"}" ]
}

copy_file() {
  local src="$1" dest="$2"
  case "$dest" in
    ''|*/|*/.|*/..|*/../*) echo "Error: unsafe copy destination: $dest" >&2; return 1 ;;
  esac
  copy_dest_ok "$dest" || {
    echo "Warning: $dest is not inside ~/.config/apollo-app/mods (a linked folder is on the way); left it alone" >&2
    return 1
  }
  if [ -L "$dest" ]; then
    link_points_into_repo "$dest" || {
      echo "Warning: $dest is a link outside this repo; left it alone" >&2
      return 1
    }
    rm -f "$dest" || return 1
  elif [ -d "$dest" ]; then
    echo "Warning: $dest is a folder; left it alone" >&2
    return 1
  elif [ -f "$dest" ] && cmp -s "$src" "$dest"; then
    return 0
  elif [ -e "$dest" ]; then
    echo "Replaced $dest"
  fi
  mkdir -p "$(dirname "$dest")" || return 1
  install -m 0644 "$src" "$dest"
}

# The state line for one destination (sha and two spaces are 66 characters).
copy_state_line() { awk -v d="$1" 'substr($0, 67) == d' "$2" 2>/dev/null || true; }

copy_manifest_files() {
  local type source destination dest state tmp line sum path dests status=0
  state="$(copy_state_file)"
  dests="$(awk -F'\t' -v h="$HOME" '$1 == "copy" { print h "/" $3 }' "$manifest")"
  [ -n "$dests" ] || [ -f "$state" ] || return 0
  mkdir -p "$(dirname "$state")" || return 1
  tmp="$(mktemp "${state}.XXXXXX")" || return 1
  while IFS=$'\t' read -r type source destination; do
    [ "$type" = copy ] || continue
    dest="${HOME}/${destination}"
    # A missing source (an offline submodule) keeps the old copy and its state.
    if [ ! -f "${repo_root}/${source}" ]; then
      copy_state_line "$dest" "$state" >>"$tmp"
      continue
    fi
    if copy_file "${repo_root}/${source}" "$dest"; then
      printf '%s  %s\n' "$(file_sha256 "$dest")" "$dest" >>"$tmp"
    else
      status=1
      copy_dest_ok "$dest" && copy_state_line "$dest" "$state" >>"$tmp"
    fi
  done <"$manifest"
  if [ -f "$state" ]; then
    while IFS= read -r line; do
      sum="${line:0:64}"; path="${line:66}"
      [ -n "$path" ] || continue
      printf '%s\n' "$dests" | grep -qxF -- "$path" && continue
      if ! copy_dest_ok "$path"; then
        echo "Warning: Ignored a copy-manifest entry outside ~/.config/apollo-app/mods: $path" >&2
        continue
      fi
      [ -f "$path" ] && [ ! -L "$path" ] || continue
      # Offline, the old checkout and its layout are still in use: its mods stay until the update comes.
      if [ -f "$repo_root/config/apollo-config/${path#"$HOME/.config/apollo-app/"}" ]; then
        printf '%s\n' "$line" >>"$tmp"
        continue
      fi
      if [ "$(file_sha256 "$path")" = "$sum" ]; then
        rm -f "$path" && echo "Removed $path (its source is gone)"
        rmdir "$(dirname "$path")" 2>/dev/null || true
      else
        echo "Kept $path (edited since install; no longer managed)"
      fi
    done <"$state"
  fi
  if [ -f "$state" ] && cmp -s "$tmp" "$state"; then
    rm -f "$tmp"
  else
    mv -f "$tmp" "$state" || { rm -f "$tmp"; return 1; }
  fi
  return "$status"
}

# Apollo TUI resumes a Claude agent after a server restart only when Claude's
# SessionStart hook reports its session id. config/claude/settings.json runs
# ~/.claude/hooks/apollo-agent-state.sh; this writes that script from the
# installed apollo, so it always matches the running Apollo version. Apollo's
# installer runs against a scratch CLAUDE_CONFIG_DIR, so it never edits the
# tracked settings. Without apollo it does nothing; a failure warns and goes on.
install_apollo_claude_hook() {
  have_cmd apollo || return 0
  local scratch tmp dest="${HOME}/.claude/hooks/apollo-agent-state.sh"
  scratch="$(mktemp -d)" || return 0
  if CLAUDE_CONFIG_DIR="$scratch" apollo integration install claude >/dev/null 2>&1 \
    && [ -f "$scratch/hooks/apollo-agent-state.sh" ]; then
    if [ -L "$dest" ]; then
      echo "Warning: kept the link at $dest; Apollo's Claude session hook was not updated." >&2
    elif ! cmp -s "$scratch/hooks/apollo-agent-state.sh" "$dest"; then
      # Replace atomically in the same folder, so a reader never sees a partial file.
      if mkdir -p "${dest%/*}" && tmp="$(mktemp "${dest%/*}/.apollo-agent-state.XXXXXX")"; then
        if cp "$scratch/hooks/apollo-agent-state.sh" "$tmp" && chmod 0644 "$tmp" && mv -f "$tmp" "$dest"; then
          echo "Installed the Apollo Claude session hook at $dest"
        else
          rm -f "$tmp"
          echo "Warning: could not write $dest; Apollo cannot resume Claude agents." >&2
        fi
      else
        echo "Warning: could not write $dest; Apollo cannot resume Claude agents." >&2
      fi
    fi
  else
    echo "Warning: apollo integration install claude failed; Apollo cannot resume Claude agents." >&2
  fi
  rm -rf "$scratch"
  return 0
}

remove_legacy_claude_subagent_hook() {
  local hooks_dir="${HOME}/.claude/hooks"
  remove_repo_symlink "${hooks_dir}/subagent-counter.sh" \
    "${repo_root}/claude/hooks/subagent-counter.sh" "Claude subagent hook"
  if [ -d "$hooks_dir" ]; then
    rmdir "$hooks_dir" 2>/dev/null || true
  fi
}

remove_repo_symlink() {
  local path="$1"
  local former_target="$2"
  local label="$3"
  local target=""

  if [ -L "$path" ]; then
    target="$(readlink "$path")"
    if [ "$target" = "$former_target" ]; then
      rm -f "$path" || return 1
      echo "Migration: removed retired ${label} symlink."
    fi
  fi
}

xml_escape() {
  printf '%s' "$1" | sed \
    -e 's/&/\&amp;/g' \
    -e 's/</\&lt;/g' \
    -e 's/>/\&gt;/g' \
    -e 's/"/\&quot;/g' \
    -e "s/'/\&apos;/g"
}

sed_replacement_escape() {
  sed 's/[\\&|]/\\&/g'
}

render_launchd_template() {
  local template="$1"
  local dest="$2"
  local escaped_home=""
  local escaped_repo=""

  remove_backups_of "$dest" || return 1
  escaped_home="$(xml_escape "$HOME" | sed_replacement_escape)"
  escaped_repo="$(xml_escape "$repo_root" | sed_replacement_escape)"
  mkdir -p "$(dirname "$dest")"
  mkdir -p "${HOME}/Library/Logs"
  sed -e "s|__HOME__|${escaped_home}|g" \
    -e "s|__REPO_ROOT__|${escaped_repo}|g" \
    "$template" >"$dest"
  echo "Wrote $dest"
}

bootstrap_launchd_agent() {
  local uid="$1"
  local label="$2"
  local plist="$3"
  local restart_suffix="${4:-}"
  local attempt loaded=0

  if launchctl print "gui/${uid}/${label}" >/dev/null 2>&1; then
    echo "Restarting launchd agent ${label}${restart_suffix}."
  else
    echo "Starting launchd agent ${label}."
  fi

  bootout_launchd_agent "$uid" "$label" || true

  for attempt in 1 2 3 4 5; do
    if log_command launchctl bootstrap "gui/${uid}" "$plist"; then
      loaded=1
      break
    fi
    echo "Warning: launchctl bootstrap attempt ${attempt}/5 failed for ${label}"
    sleep 1
  done

  [ "$loaded" = "1" ]
}

# Unload a launchd job. Returns 1 if it is still registered after 5s.
bootout_launchd_agent() {
  local uid="$1" label="$2" attempt
  launchctl bootout "gui/${uid}/${label}" 2>/dev/null || true
  for attempt in 1 2 3 4 5; do
    launchctl print "gui/${uid}/${label}" >/dev/null 2>&1 || return 0
    sleep 1
  done
  return 1
}

# Remove the relay job and watchdog this repo ran before copilot-relay 1.0.0 had
# its own job, which refuses to start beside them. The watchdog goes first: it
# would load the relay job again.
remove_old_copilot_relay_jobs() {
  local uid="$1" name label plist state="${HOME}/Library/Caches/copilot-relay-healthcheck"
  for name in copilot-relay-healthcheck copilot-relay; do
    label="com.d0n9x1n.${name}"
    plist="${HOME}/Library/LaunchAgents/${label}.plist"
    if ! bootout_launchd_agent "$uid" "$label"; then
      echo "Warning: could not unload $label; the old relay may still run. Run install.sh again."
      return 1
    fi
    # The plist shows that the logs and state are this job's; it goes last, so a
    # run that stops here is finished by the next one.
    [ -f "$plist" ] || continue
    rm -f "${HOME}/Library/Logs/${name}".{out,err}.log || return 1
    if [ "$name" = copilot-relay-healthcheck ]; then
      rm -f "${HOME}/Library/Logs/${name}.log" "$state".{deep,ready,starting,misses,blind,maintenance} || return 1
      if [ -d "$state.failed" ]; then rmdir "$state.failed" || return 1; fi
    fi
    rm -f "$plist" || return 1
  done
  for name in "Copilot Relay" "Copilot Relay Health Check"; do
    remove_repo_symlink "${HOME}/.local/libexec/${name}" "${repo_root}/scripts/launchd/${name}" "$name" || return 1
  done
}

# Run a command and end it with SIGALRM after this many seconds. macOS has no
# timeout command.
run_with_deadline() {
  /usr/bin/perl -e 'alarm shift; exec @ARGV or exit 127' "$@"
}

# Run the relay with its own background job. Returns 0 only when the relay
# answers, or when the user skipped the npm CLIs and has no relay.
install_copilot_relay() {
  local uid="$1" item="copilot-relay background job" help=""
  install_item checking "$item"

  if ! have_cmd copilot-relay; then
    # Without the CLI the old jobs cannot run a relay either.
    if ! remove_old_copilot_relay_jobs "$uid"; then
      install_item failed "$item (old jobs)"
      return 1
    fi
    if [ "${SKIP_NPM_GLOBALS:-0}" = "1" ]; then
      install_item skipped "$item (CLI unavailable)"
      echo "Skipping $item: SKIP_NPM_GLOBALS=1 and copilot-relay is not on PATH."
      return 0
    fi
    install_item failed "$item (CLI unavailable)"
    echo "Warning: copilot-relay is not on PATH; fix the npm install, then run install.sh again."
    return 1
  fi

  # An older relay ignores the flag and would run in the foreground for good. Do
  # not end an old relay that still runs: nothing here can start it again.
  help="$(copilot-relay start --help 2>&1)" || help=""
  case "$help" in
    *--background*) ;;
    *)
      install_item failed "$item (needs copilot-relay 1.0.0)"
      echo "Warning: copilot-relay 1.0.0 or later is needed for its background job; run npm install -g copilot-relay@latest, then install.sh again."
      return 1
      ;;
  esac

  if ! remove_old_copilot_relay_jobs "$uid"; then
    install_item failed "$item (old jobs)"
    return 1
  fi

  # Without a token the relay would start a sign-in here.
  if ! grep -q '[^[:space:]]' "${HOME}/.copilot-relay/github_token" 2>/dev/null; then
    install_item failed "$item (not authenticated)"
    action_required "copilot-relay is installed but not authenticated."
    action_required "Run 'copilot-relay auth', then run install.sh again to start it."
    return 1
  fi

  # start and restart wait until the relay reached Copilot. When it does not,
  # restart keeps the job, so the system tries again. Without a loaded job restart
  # runs in the foreground.
  # shortcut: two installs at the same moment can still get there; the deadline
  # ends it and the install fails. Add a lock if that ever happens.
  install_item running "$item"
  if launchctl print "gui/${uid}/copilot-relay-background" >/dev/null 2>&1; then
    log_command run_with_deadline 240 copilot-relay restart || { install_item failed "$item"; echo "Warning: copilot-relay did not start; see copilot-relay status."; return 1; }
  else
    # Ends a relay that someone started by hand and that holds the port.
    log_command run_with_deadline 240 copilot-relay stop || true
    log_command run_with_deadline 240 copilot-relay start --background || { install_item failed "$item"; echo "Warning: copilot-relay did not start; run install.sh again."; return 1; }
  fi
  if ! copilot-relay status >/dev/null 2>&1; then
    install_item failed "$item (health check)"
    echo "Warning: copilot-relay runs but does not answer; see copilot-relay status."
    return 1
  fi
  install_item healthy "$item"
}

install_npm_cache_clean() {
  local uid="$1"
  local npmclean_dest="${HOME}/Library/LaunchAgents/com.d0n9x1n.npm-cache-clean.plist"
  local npmclean_src=""
  local npmclean_script="${scripts_root}/launchd/clean-npm-caches.sh"
  local launcher_dest=".local/libexec/Weekly npm Cache Cleanup"
  local launcher=""

  local item="launchd npm-cache-clean"
  install_item checking "$item"
  npmclean_src="$(manifest_source_for_destination render Library/LaunchAgents/com.d0n9x1n.npm-cache-clean.plist)"
  launcher="$(manifest_source_for_destination link "$launcher_dest")"
  if [ -f "$npmclean_src" ] && [ -f "$npmclean_script" ] && [ -f "$launcher" ]; then
    chmod +x "$launcher"
    link_file "$launcher" "${HOME}/${launcher_dest}"
    chmod +x "$npmclean_script" 2>/dev/null || true
    render_launchd_template "$npmclean_src" "$npmclean_dest"

    install_item running "$item"
    if bootstrap_launchd_agent "$uid" "com.d0n9x1n.npm-cache-clean" "$npmclean_dest"; then
      install_item loaded "$item"
      echo "Loaded launchd agent com.d0n9x1n.npm-cache-clean (weekly Sun 03:17; logs: ~/Library/Logs/npm-cache-clean.log)"
    else
      install_item failed "$item"
      echo "Warning: launchctl bootstrap failed for com.d0n9x1n.npm-cache-clean"
    fi
  else
    install_item skipped "$item (files unavailable)"
  fi
}

# Merge the shared MCP servers into local Copilot MCP data; shared wins.
merge_shared_mcp() {
  local shared_mcp="$1"
  local copilot_mcp_pre="${HOME}/.config/github-copilot/mcp.json"
  local tmp_mcp rc label="copilot MCP servers"
  install_item checking "$label"
  remove_backups_of "$copilot_mcp_pre" || return 1
  have_cmd jq && [ -f "$shared_mcp" ] || { install_item skipped "$label"; return 0; }
  mkdir -p "$(dirname "$copilot_mcp_pre")"
  if [ ! -f "$copilot_mcp_pre" ]; then
    jq '{mcpServers: (.mcpServers // {})}' "$shared_mcp" >"$copilot_mcp_pre" \
      || { rc=$?; install_item failed "$label"; return "$rc"; }
    install_item merged "$label"
    echo "Created $copilot_mcp_pre with $(jq '.mcpServers | length' "$copilot_mcp_pre") shared MCP servers"
  else
    tmp_mcp="$(mktemp)"
    if jq -s '
          .[0].mcpServers as $local
          | .[1].mcpServers as $shared
          | .[0] + {mcpServers: ($local + $shared)}
        ' "$copilot_mcp_pre" "$shared_mcp" >"$tmp_mcp"; then
      mv "$tmp_mcp" "$copilot_mcp_pre"
      install_item merged "$label"
      echo "Merged shared MCP servers into $copilot_mcp_pre (shared wins on collision)"
    else
      rm -f "$tmp_mcp"
      install_item failed "$label"
      echo "Warning: jq merge of shared MCP into $copilot_mcp_pre failed; skipped"
    fi
  fi
}

# Import Copilot's merged MCP server map into Claude Code's local state file.
# Skips the rewrite when .mcpServers already matches. Never backs up the file.
import_copilot_mcp_into_claude() {
  local copilot_mcp="${HOME}/.config/github-copilot/mcp.json"
  local claude_user_json="${HOME}/.claude.json"
  local src_mcp_json tmp_user label="claude MCP servers"
  install_item checking "$label"
  remove_backups_of "$claude_user_json" || return 1
  have_cmd jq && [ -f "$copilot_mcp" ] || { install_item skipped "$label"; return 0; }
  if ! src_mcp_json="$(jq -c '.mcpServers // {}' "$copilot_mcp")"; then
    install_item failed "$label"
    return 0
  fi
  if [ "$src_mcp_json" = '{}' ] || [ "$src_mcp_json" = "null" ]; then
    install_item skipped "$label (no servers)"
    return 0
  fi
  if [ -f "$claude_user_json" ] &&
      jq -e --argjson src "$src_mcp_json" '.mcpServers == $src' "$claude_user_json" >/dev/null 2>&1; then
    install_item current "$label"
    echo "MCP servers in $claude_user_json already match $copilot_mcp"
    return 0
  fi
  tmp_user="$(mktemp -t claude-user-json.XXXXXX)"
  if [ -f "$claude_user_json" ]; then
    if jq --argjson src "$src_mcp_json" '.mcpServers = $src' \
        "$claude_user_json" >"$tmp_user"; then
      mv "$tmp_user" "$claude_user_json"
      chmod 600 "$claude_user_json"
      install_item merged "$label"
      echo "Imported $(echo "$src_mcp_json" | jq 'length') MCP servers into $claude_user_json (from $copilot_mcp)"
    else
      rm -f "$tmp_user"
      install_item failed "$label"
      echo "Warning: jq merge into $claude_user_json failed; MCP import skipped"
    fi
  else
    printf '{"mcpServers":%s}\n' "$src_mcp_json" >"$tmp_user"
    mv "$tmp_user" "$claude_user_json"
    chmod 600 "$claude_user_json"
    install_item merged "$label"
    echo "Created $claude_user_json with $(echo "$src_mcp_json" | jq 'length') MCP servers (from $copilot_mcp)"
  fi
}

if [ "${DOT_CONFIGS_INSTALL_LIB_ONLY:-0}" = "1" ]; then
  return 0 2>/dev/null || exit 0
fi

if is_macos; then
  if [ "${SKIP_BREW:-0}" != 1 ] || [ "${DOT_CONFIGS_UU_RENDER:-0}" = 1 ]; then
    install_step "Homebrew packages"
  fi
  if [ "${SKIP_BREW:-0}" = "1" ]; then
    install_item skipped "brew packages (SKIP_BREW=1)"
    echo "Skipping Homebrew step (SKIP_BREW=1)."
  else
    install_macos_deps
  fi
  install_step "npm CLIs and shell"
  if [ "${SKIP_NPM_GLOBALS:-0}" = "1" ]; then
    install_item skipped "npm @github/copilot (SKIP_NPM_GLOBALS=1)"
    install_item skipped "npm copilot-relay (SKIP_NPM_GLOBALS=1)"
    echo "Skipping npm global CLI step (SKIP_NPM_GLOBALS=1)."
  else
    install_npm_global_clis
  fi
  if [ "${SKIP_OH_MY_ZSH:-0}" = "1" ]; then
    install_item skipped "shell oh-my-zsh (SKIP_OH_MY_ZSH=1)"
    echo "Skipping oh-my-zsh step (SKIP_OH_MY_ZSH=1)."
  else
    ensure_oh_my_zsh
  fi
  fix_zsh_compaudit_permissions
else
  echo "Auto-install only supports macOS + Homebrew. Install apps/fonts/CLIs manually."
fi

# Prepare the browser before linking hooks that depend on it. A failed setup
# stops installation; never fall back to Chromium or download it on first use.
install_step "Lightpanda browser"
bash "${scripts_root}/browser/install.sh"

install_step "Links and themes"
install_item checking "Herdr config"
herdr_step herdr_install_prepare
validate_manifest
validate_local_overlay
install_item installing "Apollo themes"
install_apollo_themes
install_item active "Apollo themes"
link_manifest_files
herdr_step copy_manifest_files
herdr_step herdr_install_report
herdr_step apollo_dock_icon
set_worms_defaults
link_worms_launcher
link_local_overlay
herdr_step herdr_tui_install
install_firefox_step
# RMUX is Windows-only. Keep retention while an older macOS install remains.
if is_macos && have_cmd python3 && have_cmd rmux; then
  log_command python3 -B "${scripts_root}/rmux/store.py" prepare || {
    action_required "RMUX runtime retention failed; do not upgrade RMUX until this is resolved."
    exit 1
  }
fi
remove_repo_symlink "${HOME}/.gitignore" "${repo_root}/.gitignore" "old global Git ignore"
# Worms replaced the previous editor; its settings link pointed into this repo.
remove_repo_symlink "${HOME}/.config/zed/settings.json" \
  "${repo_root}/config/zed/settings.json" "previous editor settings"
remove_legacy_claude_subagent_hook
install_apollo_claude_hook
remove_repo_symlink "${HOME}/.copilot/AGENTS.md" \
  "${repo_root}/config/copilot/AGENTS.md" "duplicate Copilot instructions"
remove_repo_symlink "${HOME}/.copilot/AGENTS.md" \
  "${repo_root}/copilot/AGENTS.md" "old Copilot instructions"

echo "Linked active config from $manifest"

cleanup_script="$(manifest_source_for_destination link .copilot/cleanup-legacy.sh)"
if [ -x "$cleanup_script" ]; then
  if have_cmd copilot; then
    log_command "$cleanup_script" || echo "Warning: Copilot legacy cleanup reported errors (skipping)"
  else
    echo "Skipping Copilot legacy cleanup: copilot CLI not on PATH."
  fi
fi

# Merge tracked, secret-free MCP servers into the user's Copilot MCP config.
merge_shared_mcp "$(manifest_source_for_destination merge .config/github-copilot/mcp.json)"

# The official Copilot plugin supersedes the old vendored WakaTime MCP.
cleanup_legacy_wakatime_mcp

# A missing WakaTime key is asked for here, after the links (an overlay may
# provide the cfg) and the CLI installs, with no step row open, so the prompt
# never shares a line with uu's list. The Plugins step then only reads it.
if have_cmd copilot && [ -z "$(wakatime_cfg_key "${HOME}/.wakatime.cfg")" ]; then
  install_step pause
  ensure_wakatime_cfg_api_key "${HOME}/.wakatime.cfg" >/dev/null || true
fi
WAKATIME_NO_PROMPT=1
install_step "Plugins"
# Plugin versions before and after the updates feed one result line per plugin.
plugins_before="$(plugin_versions claude; plugin_versions copilot)"

# The Copilot plugin manages its own WakaTime CLI on session start.
ensure_copilot_wakatime_plugin

# Feature-Crew: one plugin for Claude Code and Copilot CLI.
ensure_cli_plugin feature-crew D0n9X1n/feature-crew
cleanup_legacy_feature_crew

# mermaid-tty: Mermaid diagrams drawn in the terminal, for Claude Code.
ensure_mermaid_tty_plugin

# Every other enabled Claude Code plugin.
update_claude_plugins "$plugin_ok"
report_plugins "$plugins_before" "$(plugin_versions claude; plugin_versions copilot)"

# Import Copilot's merged MCP server map into Claude Code's local state file.
import_copilot_mcp_into_claude

# copilot-relay's own background job (macOS only), replacing the jobs this repo
# wrote before. A failure does not stop the later steps, but the install ends
# non-zero, so uu reports success only with a relay that answers.
relay_failed=0
if is_macos; then
  install_step "Background services"
  uid="$(id -u)"

  for legacy_label in com.d0n9x1n.copilot-api com.d0n9x1n.copilot-bridge; do
    legacy_plist="${HOME}/Library/LaunchAgents/${legacy_label}.plist"
    if launchctl print "gui/${uid}/${legacy_label}" >/dev/null 2>&1; then
      launchctl bootout "gui/${uid}/${legacy_label}" 2>/dev/null \
        && echo "Migration: unloaded legacy ${legacy_label}"
    fi
    [ -f "$legacy_plist" ] && rm -f "$legacy_plist" && echo "Migration: removed $legacy_plist"
  done
  uninstall_legacy_npm_binary copilot-bridge

  install_copilot_relay "$uid" || relay_failed=1
fi

# launchd agent: weekly npm/npx cache cleaner (macOS only). Renders the
# template (substituting __HOME__ and __REPO_ROOT__) into ~/Library/LaunchAgents
# and bootstraps it. Unlike copilot-relay this has no auth/PATH gating — the
# tracked script is always present in this repo, and it runs on a schedule
# (Sun 03:17), not at load. Idempotent: bootout+bootstrap is a no-op restart
# when content is unchanged, and replaces the agent when it differs.
if is_macos; then
  uid="$(id -u)"
  install_npm_cache_clean "$uid"
fi

# Last: the overlay's own install hook, for private work upstream cannot know.
if [ -f "${local_root}/install.sh" ]; then
  install_step "Local hook"
  install_item running "local hook"
  if uu_sync local-hook; then
    run_local_install_hook
  else
    install_item skipped "local hook (terminal sync failed)"
    echo "Warning: local install hook skipped: terminal sync did not complete; rerun ./install.sh directly" >&2
  fi
fi
install_step "done"
if [ "${relay_failed:-0}" = 1 ]; then
  echo "Error: copilot-relay is not running; every other step ran. See the relay message above."
  exit 1
fi
