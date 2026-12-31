# SonicTerm and shell

English | [简体中文](SonicTerm-and-Shell-zh-CN.md)

SonicTerm is the active outer terminal. Zsh files provide daily helpers and CLI wrappers.

## SonicTerm files

The manifest links these files:

```text
config/sonicterm/sonicterm.toml
config/sonicterm/keymaps/*.toml
```

They land under `~/.sonicterm/`. `install.sh` also verifies the pinned upstream Apollo release and links its `apollo.toml` into `~/.sonicterm/themes/`.

The whole folder is not linked. Logs, save locks, backups, and crash data stay local.

## Main terminal settings

The tracked config uses:

| Setting | Value |
|---|---|
| Theme | `apollo`, from the pinned upstream release |
| Keymap | `sonicterm-macos` |
| Font | Rec Mono St.Helens, size 13.5 |
| Font weight scale | 1 |
| Line height | 1.1 |
| New window grid | 80 × 40 |
| Top / bottom padding | 0 / 0 logical pixels |
| Tab width | 240 to 320 logical pixels; while the tab bar has room, each tab sizes to its title in that range |
| Scrollback | 1000 lines |
| Keypad mode | `numeric`: ordinary digits, operators, and Enter in legacy input; Kitty protocol unchanged |
| Cursor | block, no blink |
| Backdrop | opaque |
| Software render mode | auto |
| Status line | On (`enabled = true`) with empty `left`, `center`, and `right` lists; font scale 0.85 |
| Child identity | `TERM_PROGRAM=SonicTerm` |

Use **Reload Config** from the SonicTerm command palette (`Cmd+Shift+R`) after a config change. Some native window changes may need a restart.

Top and bottom padding are both 0. A partial-row gap may remain because the terminal uses whole text rows; its size depends on the window height. `panel_padding` affects popup panels, not this gap.

`tab_min_width` needs a SonicTerm build that sizes tabs to their titles. Earlier builds ignore it and share the tab bar evenly, up to `tab_max_width` per tab.

The active keymap is `sonicterm-macos`; `sonicterm-linux` and `sonicterm-windows` are also managed. Their custom bindings stay unchanged. Appearance uses `[appearance]`; unused legacy window and render keys are omitted.

## Terminal identity

A normal SonicTerm shell sees:

```text
TERM_PROGRAM=SonicTerm
```

A shell in RMUX sees:

```text
TERM_PROGRAM=rmux
```

Native tmux panes keep `TERM_PROGRAM=tmux`; they do not impersonate RMUX. Only a Copilot child gets the process-scoped WezTerm compatibility name. The surrounding shell keeps its real identity. See [Copilot CLI](Copilot-CLI.md) and [Tmux](Tmux.md).

RMUX advertises `xterm-256color:RGB:osc7:hyperlinks` to its outer SonicTerm client and keeps `set-titles` enabled. Native tmux advertises `xterm-256color:extkeys:RGB:osc7:hyperlinks`; without `hyperlinks` it drops OSC 8 links, such as Claude Code's Markdown links, so SonicTerm could not underline or preview them. Oh My Zsh emits a host-qualified OSC 7 report at each prompt, so RMUX can relay the active pane's exact working directory to SonicTerm. This lets SonicTerm resolve relative and bare file paths against the correct pane. Reload RMUX and detach/reattach after changing the outer terminal capabilities.

The RMUX config keeps its conditional mouse bindings explicit. Mouse-aware nested applications such as Copilot receive the full mouse stream; otherwise dragging starts RMUX copy mode. Shift-drag bypasses mouse reporting for a local SonicTerm selection. See [RMUX](RMUX.md).

## Zsh files

Files under `config/zsh/` install into `~/.oh-my-zsh/custom/`. Oh-my-zsh loads them in name order.

| File | Work |
|---|---|
| `custom.zsh` | eza/Base16 paths, aliases, proxy helpers, completions, SDK paths |
| `terminal-keys.zsh` | Exact terminal key sequences for ZLE prompt editing |
| `themes/apollo.zsh-theme` | Prompt structure; sources locally generated Apollo colors |
| `claude.zsh` | Claude wrapper and pinned launch flags |
| `cc.zsh` | titled Claude launch |
| `copilot.zsh` | allow-all Copilot alias, true-color wrapper, and cleanup |
| `acc.zsh` | Claude Code in Apollo TUI, one workspace for the folder |
| `gg.zsh` | titled, allow-all Copilot launch |
| `nv.zsh` | `nv`: open files in one Neovide window; see [Editors](Editors.md) |
| `uu.zsh` | `uu`: fast-forward this checkout, push it to a fork mirror, then run `install.sh`, which also updates the CLIs and their plugins; shows live install steps, per-package and per-plugin status, warnings, and the result; `uu --firefox` also sets up Firefox |
| `zz-rmux.zsh` | RMUX helpers and the shared safe-detach dispatcher; loads late |
| `zz-tmux.zsh` | Native tmux session helpers and interactive `tr` dispatch |
| `zzz-local-*.zsh` | Your own `local/zsh/*.zsh` files; load last. See [Customization](Customization.md) |

## Command-Backspace at the prompt

`terminal-keys.zsh` binds SonicTerm's default Cmd+Backspace sequence, `ESC [ 127 ; 9 u`, to ZLE's built-in `backward-kill-line` in the `emacs` and `viins` keymaps. It deletes from the cursor back to the beginning of the current logical line and preserves text after the cursor. It does not switch your editing mode, change Ctrl+U / Option+Backspace / Ctrl+Backspace, or alter keys delivered to Vim, less, tmux, or RMUX.

Open a new terminal tab after installation. To apply only this binding to an existing zsh prompt, run:

```zsh
source ~/.oh-my-zsh/custom/terminal-keys.zsh
```

This is a shell binding, not a SonicTerm encoder change or a fix for a multiplexer rename prompt. It covers the reported default terminal modes; DECBKM or modifyOtherKeys can produce different sequences. The regression uses a private real ZLE/PTY with mid-line, empty, Unicode and multiline buffers; it does not synthesize physical keyboard events.

## Small aliases

```text
ls      eza
ll      eza -l
c       cd ..
vim     nvim
proxy   enable the SOCKS5 proxy
unproxy disable the proxy
copilot launch Copilot with allow-all / YOLO permissions
```

The proxy address is `127.0.0.1:46971`. The helpers update shell, Git, and npm proxy settings.

`ls` and `ll` are shell functions. On a terminal they print each name as an OSC 8 link (`eza --hyperlink=always`), so SonicTerm can open it. That also works on the alternate screen inside tmux and RMUX, where SonicTerm does not turn plain names into links, because the screen does not show which pane a line belongs to. Into a pipe, a file or `$(...)` they print plain names (`--hyperlink=never`), so `ls | grep` still works. A `--hyperlink=` you pass yourself wins over this choice. Over SSH, a `file://` link names a path on the remote machine.

`copilot` and `gg` add `--yolo` automatically, allowing tools, paths, and URLs without approval prompts. No default flags need to be appended. The `copilot` alias keeps argument forwarding and successful-update cleanup; see [Copilot CLI](Copilot-CLI.md) for permission defaults and reloading existing shells.

## Homebrew updates

`custom.zsh` exports `HOMEBREW_NO_AUTO_UPDATE=1`. Commands such as `brew install` and `brew upgrade` skip the automatic catalog update and its announcements. Run `brew update` manually before upgrading when you want the latest package versions.

Open a new shell to apply it, or run `export HOMEBREW_NO_AUTO_UPDATE=1` in an existing shell.

## Completions and paths

`.zshrc` owns prompt theme selection through `ZSH_THEME`. Managed zsh helpers do not set or override it, and the installer does not edit `.zshrc`. Apollo remains available if selected there. `custom.zsh` points eza at the pinned upstream theme.

Homebrew lives in `/opt/homebrew` on Apple silicon and `/usr/local` on Intel. `custom.zsh` and the installer look in `$HOMEBREW_PREFIX`, then `/opt/homebrew`, then `/usr/local`, so autojump (`j`) and fast-syntax-highlighting load on both.

When fast-syntax-highlighting is installed, the installer prepares its shipped Base16 theme in an isolated local work folder. Syntax colors then use SonicTerm's Apollo ANSI slots. `custom.zsh` also loads autojump, adds Homebrew completions, fixes group-writable completion folders before `compinit -i`, and adds local .NET and Android SDK paths. oh-my-zsh runs `compinit` before `custom.zsh` loads, so `custom.zsh` runs it again to pick up Homebrew completions. That second dump goes to `$ZSH_CACHE_DIR/zcompdump-<zsh version>` (`~/.oh-my-zsh/cache`), or `~/.cache/zsh` outside oh-my-zsh, not to `~/.zcompdump`.

oh-my-zsh keeps its own dump at `~/.zcompdump-<host>-<zsh version>`, one per zsh binary. The installer does not edit `.zshrc`. To move that dump out of the home folder too, add this line to `~/.zshrc` before `source $ZSH/oh-my-zsh.sh`:

```sh
ZSH_COMPDUMP="$ZSH/cache/.zcompdump-$ZSH_VERSION"
```

Dump files are caches. You can delete old ones with `rm -rf ~/.zcompdump*`; zsh rebuilds them in the next shell. After `compinit`, it loads copilot-relay's own Tab completion with `eval "$(copilot-relay completion zsh)"`, as the relay's docs advise. The script comes from the installed relay, so a new shell after `uu` matches the upgraded version. It adds about 0.15 s to shell start and is skipped when copilot-relay is not installed.

## rX helpers

`zz-rmux.zsh` loads late so its functions win over earlier shell definitions. The platform rule: Windows uses RMUX; macOS and Linux use native tmux.

On macOS and Linux, each `rX` helper runs its `tX` twin. There is no `rmux` shell function.

```sh
rr main       # same as tt main
rl            # same as tl
rd main       # same as td main
rh            # same as th
rs            # same as ts
```

On Windows zsh (`msys`, `cygwin`, or `win32`), the helpers keep their RMUX behavior:

```sh
rr main       # attach if main exists; create only when absent
rl            # list sessions
rd main       # delete main
rs            # save all sessions, confirm restart, restore
rh            # helpers, parent PID 1, upgrade steps
```

No helper auto-attaches a new tab. New servers started by `rr` must have parent PID 1 before attachment; the terminal owns only the attached client. Existing servers remain untouched. Upgrade with `brew upgrade rmux`, then run `rs` when ready to restart all sessions as fresh shells. The managed `rmux` shell function retains the client version compatible with the running server. See [RMUX](RMUX.md) for snapshot limits.

## Native tmux helpers

`zz-tmux.zsh` adds a separate helper family:

```sh
tt main       # exact attach; create only when absent
tr main       # interactive shortcut for tt main
tl            # list sessions without starting a server
td main       # delete the exact session
th            # help and restart warnings
ts            # save all sessions on this socket, confirm, restart, restore
```

`tr` is a shell function only in interactive zsh, not an executable or alias. It sends exactly one non-option argument to `tt`. Normal two-argument and option forms still call the text utility. Use `command tr` to request the utility explicitly.

Outside a multiplexer, native helpers use tmux's default socket. Inside native tmux, they use the current socket. `tt` refuses nested attachment from RMUX; detach first. Neither helper family auto-attaches a new tab.

For a new server, `tt`/`tr` use a detached bootstrap and verify **parent PID 1 before attachment**. Existing servers are reused without restart or forced reparenting. Quitting SonicTerm disconnects the client and leaves the server running; no `ts` is needed. Use `td` only for deliberate deletion. PID 1 does not preserve live processes through a server crash or reboot.

`ts` affects every session on the selected socket, including detached sessions. It requires a stable, valid snapshot, compatible binaries, successful preflight, and an explicit interactive `yes`. Restore opens fresh shells with saved names, directories, layouts, dimensions, and active selections. It does not replay processes or restore history. There is no autosave. Never run `ts` or `rs` automatically. Full socket and upgrade rules are in [Tmux](Tmux.md).

## Safe detach

The existing dispatcher in `zz-rmux.zsh` handles both engines. It checks `RMUX` first, because RMUX also exports `TMUX`, then checks native tmux.

Inside either engine:

- `exit` detaches;
- `logout` detaches;
- Ctrl+D at an empty prompt detaches;
- Ctrl+D with text keeps normal ZLE behavior.

Outside both engines, `exit`, `logout`, and Ctrl+D keep normal shell behavior.

## Titles

`cc [title]` and `gg [title]` print OSC 1 and OSC 2 titles, byte for byte, to their terminal. Outside a multiplexer that is SonicTerm; inside tmux, tmux builds the outer title itself from `set-titles-string`. They check RMUX first and rename its window directly. In native tmux, they use `tmux-store` to rename the current window on the current socket. When no title is given, they use the current path.

`cc` and `gg` always run the agent in the current terminal, on every OS. They never open tmux or RMUX, so the words only set the title. To run an agent in a session, start one first (`tt NAME`, or an Apollo pane) and run `cc` or `gg` there.

`acc [name]` opens Claude Code in [Apollo TUI](Apollo.md) with the current folder as its workspace. The name is that of the workspace; without one it is the folder's. Claude starts through `cc`, so it has the same defaults. If Claude already runs in this folder in Apollo, `acc` goes there and starts no second one. It needs `apollo` 1.0.0 or newer and `jq`.

The native path does not change `PATH` or replace the global `tmux` command. RMUX's private teammate shim remains separate. They set `DISABLE_AUTO_TITLE` while the CLI runs so oh-my-zsh does not replace the title.

`claude` and `cc` use the saved Claude model (`claude-opus-5.6[1m]`) and keep `--effort high` (`DOT_CONFIGS_CLAUDE_EFFORT` overrides the effort). `gg` uses the saved Copilot model (`gpt-6-astra`) and keeps long context and `xhigh` effort. None of these launchers adds a model flag. Open a new shell after installation or follow the reload steps in [Claude Code](Claude-Code.md).

With native tmux 3.7 and `status-keys vi`, Esc changes prompt mode; `C-g` cancels. This does not fix RMUX's separate [prompt issue #60](https://github.com/MOSconfig/dot-config/issues/60). See the [native keymap](Tmux-Keymap.md).

## Check

```sh
zsh -n config/zsh/*.zsh
zsh -ic 'type tt tr tl td th ts rr rd rl rh rs cc gg uu j; print -r -- "$ZSH_THEME $EZA_CONFIG_DIR $FAST_WORK_DIR"'
grep -F 'theme = "apollo"' ~/.sonicterm/sonicterm.toml
ls -l ~/.sonicterm/themes/apollo.toml ~/.config/eza-apollo-theme/theme.yml
scripts/check.sh rmux
scripts/check.sh tmux
```

See [Tmux](Tmux.md) and [RMUX](RMUX.md) for the session models.
