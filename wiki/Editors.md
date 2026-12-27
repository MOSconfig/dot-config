# Editors

English | [简体中文](Editors-zh-CN.md)

This repo syncs the Worms and Neovide settings. Neovim itself lives in the separate `nvim-config` repo; this repo never changes it.

## Worms

[Worms](https://github.com/ForYouzi/Worms) is the desktop text editor used here. It has no AI or collaboration features. `install.sh` never installs Worms; download `Worms.app` from its releases and move it to Applications.

`config/worms/settings.json` links to `~/.config/worms/settings.json`. It holds the theme, fonts, Vim mode, and the extensions to install. A new window opens with an empty tab. The editor toolbar is hidden: breadcrumbs, quick actions, and the Selections menu are off, and `code_actions` is already off by default. A file's name shows once, in its tab.

Worms uses Apollo Dark, the palette the rest of these configs use, with Which Key turned off. The UI font is Rec Sans Mt.Baker at 13 px. The editor uses Rec Mono St.Helens, and the editor and Markdown preview both use 13 px, with `buffer_line_height` set to `comfortable`. `text_sizes` sets `shortcuts` and `small` to 90 and `extra_small` to 80. `auto_install_extensions` installs the `html` and `wakatime` extensions on a new Mac. `scripts/check.sh editors` checks these settings.

Worms writes setting changes through the link, so a change made in Worms shows up in this repo as a Git change. Commit it, or drop it with `git checkout`.

### The ww launcher

On macOS, `install.sh` links `~/.local/bin/ww` to the launcher inside `Worms.app`, so `ww .` opens the current folder when `~/.local/bin` is on your `PATH`. This avoids the admin prompt that Worms' own **Install ww** command needs for `/usr/local/bin`. An older link to a `Worms.app` launcher is updated. Any other `ww` file or link is left alone.

`install.sh` also removes the settings link that the previous editor setup left in `~/.config`.

### Default app for text files

On macOS, `install.sh` makes Worms the default app for text and code files: plain text, Markdown, JSON, YAML, TOML, XML, property lists, and source and script files. The list is `scripts/worms-default-types.txt`, one uniform type id per line. `scripts/worms-defaults.js` (run with `osascript`, no Xcode needed) asks Launch Services only for types Worms does not handle yet. macOS then shows one "Use Worms?" dialog per type; click **Use "Worms"**. Types already set to Worms are left alone, so a later install asks nothing. Skip the step with `SKIP_WORMS_DEFAULTS=1`.

Not in the list on purpose: `.ts` (macOS reads it as MPEG-2 video), web pages, CSV, and logs. To see what opens a type now:

```sh
osascript -l JavaScript scripts/worms-defaults.js org.worms.editor check public.yaml
```

Not synced: Worms' themes folder and its local data in `~/Library/Application Support/Worms`.

## Neovide

`config/neovide/config.toml` links to `~/.config/neovide/config.toml`. It sets only `fork = true`, so `neovide` started from a shell returns the prompt right away.

Fonts and other GUI options such as `guifont` are Neovim settings, so they stay in `nvim-config`.

## `nv`

`config/zsh/nv.zsh` adds `nv`. It opens files in one shared Neovide window:

```sh
nv main.cc            # open a file
nv main.cc:42         # open at line 42
nv main.cc:42:7       # column is ignored
nv a.cc b.cc          # open several files
nv                    # bring the window forward
```

The first call starts an empty Neovide with `open -n -a Neovide`, in the current folder, with Neovim listening on a fixed socket. It waits up to 10 seconds for that socket. Every call then sends the files to the window with `nvim --server --remote-send` and brings it forward. When the window is closed, the next call starts a new one.

Neovide starts empty because Neovim startup plugins, such as a dashboard, can replace files passed on the command line.

| Setting | Default |
|---|---|
| `NV_SOCKET` | `$TMPDIR/neovide-nv.sock` |

`nv` uses `--remote-send` because it still works while Neovim waits at a "Press ENTER" prompt; `--remote-expr` blocks there. A path that exists as written is never split, so a file named `a:1` still opens.

`nv` works only on macOS.

## Check

```sh
scripts/check.sh editors
ls -l ~/.config/worms/settings.json ~/.config/neovide/config.toml ~/.local/bin/ww
zsh -ic 'type nv'
```
