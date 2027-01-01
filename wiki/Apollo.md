# Apollo

English | [简体中文](Apollo-zh-CN.md)

This page covers the settings for the terminal workspace app. The app is **[Apollo.app](https://github.com/apollo-dev-tools/apollo-app)**, version 1.0.0 or newer. It reads its settings from `~/.config/apollo-app`, and everything below installs there. The app's own default layout and the Apollo theme are used; choose them once with `apollo-app do layout.switch --name main` and `apollo-app do app.theme --name apollo`. The keymap and the theme file live in their own public repo, [apollo-config](https://github.com/MOSconfig/apollo-config). This repo includes it as a Git submodule at `config/apollo-config`. The submodule follows apollo-config's `main`: every install moves it to the latest commit.

The terminal client is on the same page: see [Apollo TUI](#apollo-tui). Both work on [apollo-core](https://github.com/apollo-dev-tools/apollo-core).

## What install does

`./install.sh` (and `uu`, which runs it) does these steps on macOS. It never installs Apollo.app; install it by hand.

1. **Update the submodule.** It runs `git submodule update --init --remote config/apollo-config`, which fetches apollo-config and checks out the latest `main`. Offline with a checkout, it prints one `Apollo config: could not update` line and installs from the current checkout. It never rolls back to the older commit that dot-configs records. If apollo-config's `main` no longer has `user/settings.json` or `user/keys.json`, the checkout stays put with one line, so your live settings and keys links never dangle. Offline without a checkout, the Apollo config rows are skipped with one `Apollo config:` line. Everything else installs either way.
2. **Keep your live values.** It reads the live `settings.json` and `keys.json`, and writes them into `config/apollo-config/user/` when they differ. A file you never edited follows apollo-config instead. If writing one back fails, the warning names the temp folder that still holds your values. If your `keys.json` is still the app's default, the Apollo keymap is used instead.
3. **Install the files.** The theme, `settings.json` and `keys.json` are links.
4. **Put the Dock icon back.** Re-signing or copying `Apollo.app` drops its custom icon. If `config/apollo-config/scripts/set-app-icon.sh --check --app <Apollo.app>` finds no custom icon, the installer sets the Apollo icon again. It looks in `~/Applications`, then `/Applications`. A failure prints a warning and goes on.

No backup of any kind is kept: no seed folder, no archive, no `.bak` file.

## Installed paths

| Source | Home destination | Type |
|---|---|---|
| `config/apollo-config/themes/*` | `~/.config/apollo-app/themes/*` | `link` |
| `config/apollo-config/user/settings.json` | `~/.config/apollo-app/settings.json` | `link` |
| `config/apollo-config/user/keys.json` | `~/.config/apollo-app/keys.json` | `link` |

## Apollo TUI

[Apollo TUI](https://github.com/apollo-dev-tools/apollo-tui) 1.0.0 or newer is one program, `apollo`, and runs its panes in apollo-core. There is no `apollo-server` any more. Install both by hand; install never does. Its default config is `~/.config/apollo/config.toml`.

The manifest links `config/apollo/config.toml` to that default path. This is a static tracked config, not output from the Apollo theme downloader. It keeps Gruvbox colors, bottom tabs, the hidden sidebar and `ctrl+q` prefix. When expanded, the sidebar is configured to 56 columns with a 64-column maximum; a saved manual width still takes precedence until `prefix+Ctrl+Home` resets it. `sidebar_side = "right"` under `[apollo.ui]` keeps the sidebar on the right, which is also Apollo's own default; `"left"` moves it to the left edge. Theme changes do not regenerate it. Edit the repository source and sync committed changes through `uu` on each machine.

| After `ctrl+q` | Action |
|---|---|
| `p` | Command palette |
| `Left` / `Right` | Previous / next tab |
| `Up` / `Down` | Previous / next agent |
| `a` | Rename agent |
| `r` | Reload config |

`prefix+p` belongs only to the palette, not previous tab. Other bindings and tab styling are in the source file. Check it with `scripts/check.sh apollo-tui`; this check does not need Apollo installed.

`delivery = "apollo"` under `[ui.toast]` shows background notifications as toasts inside Apollo. Apollo's own default is `"off"`.

`[apollo.ui.tab_icons]` gives each Apollo agent its own icon, the same mark Apollo shows in the notebook. Tabs with no known agent show a terminal icon. All selected glyphs are present in Symbols Nerd Font Mono 3.5.1. Older patched fonts may lack some; use a font with these glyphs or configure a Symbols Nerd Font fallback in your terminal.

**Before the first install, keep a copy of any personal Apollo config outside the managed path**, for example under `~/.config/apollo/backups/`. Ordinary manifest linking replaces an existing file or link without a backup and removes sibling `.bak.<digits>` files. It does not merge personal values. To use a private config, set `APOLLO_CONFIG_PATH`, for example in `local/zsh/*.zsh`. `local/manifest.tsv` cannot replace the upstream-managed default destination; see [Customization](Customization.md).

Apollo Settings writes through the link into tracked `config/apollo/config.toml`. Those edits make the checkout dirty and can cause `uu` to stop. Review and commit intended changes before syncing; do not assume Settings commits or uploads them. The file is public: never put secrets or private hosts in it.

Install and `uu` only update the config link and source; they never reload a running session. The one Apollo call they make writes the Claude session hook; see [Agent hooks](#agent-hooks). After validation, every open window reads it again with:

```sh
apollo config check
apollo server reload-config
```

`ctrl+q r` is the in-app reload binding. If `APOLLO_CONFIG_PATH` is set, Apollo reads that file instead of this managed default.

## Agent hooks

Claude Code runs Apollo's session hook at session start and with each message:

```sh
[ -f ~/.claude/hooks/apollo-agent-state.sh ] && bash ~/.claude/hooks/apollo-agent-state.sh session || true
```

Inside an Apollo pane, it does three things:

- It tells Apollo the Claude session id. After a stop, a crash or a restart of the computer, the pane comes back and runs `claude --resume <id>`. Only sessions started after the hook was installed can resume.
- It tells Claude that it runs in Apollo, with which id and name, and that it uses `apc` first for other agents and for programs that keep running.
- It gives the Claude session the name that you gave the agent in Apollo, as `/rename` does. A new name arrives with the next message. Without a name of yours, Claude keeps its own title.

The last two need Apollo TUI 1.0.3 or newer. Outside Apollo, or without the script, it prints nothing.

`install.sh` writes the script with the installed `apollo integration install claude`, so it matches that Apollo version. It runs the Apollo installer against a scratch folder, so Apollo never edits the tracked `settings.json`. Without `apollo` on `PATH`, the step does nothing. Do not run `apollo integration install claude` yourself: it adds a second, absolute-path entry to the tracked file. After an Apollo upgrade, run `./install.sh` (or `uu`) to refresh the script: Apollo does not renew it by itself here, as the command in the tracked file is not its own. For the same reason `apollo integration status` and `apollo-app integration status` say `needs repair` with the version in brackets. Only the version has to be right.

## Settings edits

`.gitmodules` sets `branch = main` and `ignore = all` for `config/apollo-config`. The app's own writes to `settings.json` and `keys.json` never block `uu`, and the moving checkout never shows up in `git status`. To keep an edit for every machine, commit it to apollo-config's `main`; the next `uu` on each machine picks it up.

## Follow main

Nothing needs bumping. The commit dot-configs records for `config/apollo-config` is only where a fresh clone and CI start; each install then moves to the latest `main`. CI tests that recorded commit, not `main`.

`ignore = all` in `.gitmodules` keeps `git add -A` and `git commit -a` from recording the moved commit (git 2.54+). To move the recorded commit on purpose, for example so fresh clones start nearer `main`:

```sh
git -C config/apollo-config fetch
git -C config/apollo-config checkout origin/main
git add --force config/apollo-config
```

`scripts/check.sh` checks that `.gitmodules` tracks `main` with `ignore = all`, that `install.sh` updates with `--remote`. It also checks that the manifest rows match the checkout's files, so a file added or removed upstream fails the check until `config/manifest.tsv` is updated.

