#!/usr/bin/env bash
set -euo pipefail

# Install one verified browser/MCP pair. Never delete older or shared runtimes:
# a live client may still be using them. No Chromium download or fallback.
pins="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/versions.tsv}"
os="$(uname -s)"
arch="$(uname -m)"
row="$(awk -F '\t' -v os="$os" -v arch="$arch" '$1 == "lightpanda" && $3 == os && $4 == arch {print $2, $5, $6}' "$pins")"
[ -n "$row" ] || { echo "Lightpanda: unsupported platform $os/$arch; no browser fallback." >&2; exit 1; }
read -r version asset digest <<<"$row"
mcp="$(awk -F '\t' '$1 == "mcp" {print $2}' "$pins")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$mcp" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$digest" =~ ^[0-9a-f]{64}$ && "$asset" =~ ^lightpanda-[a-z0-9_-]+$ ]] || {
  echo "Lightpanda: invalid release pins." >&2; exit 1;
}
for tool in node npm curl python3; do
  command -v "$tool" >/dev/null || { echo "Lightpanda requires $tool." >&2; exit 1; }
done
base="${HOME}/.local/share/dot-configs/lightpanda"
name="${version}-${mcp}-${os}-${arch}"
target="$base/$name"
mkdir -p "$base"

sha256() {
  if command -v shasum >/dev/null; then shasum -a 256 "$1" | awk '{print $1}'; else sha256sum "$1" | awk '{print $1}'; fi
}
valid() {
  [ -x "$1/lightpanda" ] && [ "$(sha256 "$1/lightpanda")" = "$digest" ] &&
    [ -f "$1/node_modules/@playwright/mcp/cli.js" ] &&
    node -e 'const fs=require("node:fs");process.exit(JSON.parse(fs.readFileSync(process.argv[1])).version===process.argv[2]?0:1)' \
      "$1/node_modules/@playwright/mcp/package.json" "$mcp"
}

stage=""
link=""
lock="$base/.install-lock"
if ! mkdir "$lock" 2>/dev/null; then
  echo "Lightpanda: install lock exists at $lock; leave it until its owner finishes." >&2
  exit 1
fi
cleanup() {
  [ -z "$stage" ] || rm -rf -- "$stage"
  [ -z "$link" ] || rm -f -- "$link"
  rmdir "$lock"
}
trap cleanup EXIT
stage="$(mktemp -d "$base/.stage.XXXXXX")"
if ! valid "$target"; then
  if [ -e "$target" ] || [ -L "$target" ]; then
    echo "Lightpanda: existing runtime failed verification; kept $target. Repair it explicitly." >&2
    exit 1
  fi
  mkdir "$stage/download" "$stage/runtime"
  curl -fL --connect-timeout 10 --max-time 180 \
    "https://github.com/lightpanda-io/browser/releases/download/$version/$asset" -o "$stage/download/lightpanda"
  [ "$(sha256 "$stage/download/lightpanda")" = "$digest" ] || { echo "Lightpanda checksum mismatch." >&2; exit 1; }
  mv "$stage/download/lightpanda" "$stage/runtime/lightpanda"
  chmod 755 "$stage/runtime/lightpanda"
  # Packages are installed into their own directory; ignore lifecycle scripts.
  PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 npm install --prefix "$stage/runtime" --ignore-scripts --no-audit --no-fund \
    --save-exact "@playwright/mcp@$mcp"
  valid "$stage/runtime" || { echo "Lightpanda runtime verification failed." >&2; exit 1; }
  mv "$stage/runtime" "$target"
fi
# os.replace replaces a symlink itself, never a directory it points at.
link="$stage/current-link"
ln -s "$name" "$link"
python3 -I -B -c 'import os,sys; os.replace(sys.argv[1], sys.argv[2])' "$link" "$base/current"
link=""
echo "Lightpanda $version + Playwright MCP $mcp ready ($os/$arch)."
