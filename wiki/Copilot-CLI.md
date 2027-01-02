# Copilot CLI

English | [简体中文](Copilot-CLI-zh-CN.md)

Copilot CLI files live under `config/copilot/`. They install under `~/.copilot/`.

## Defaults

`config/copilot/settings.json` uses:

```text
model:       gpt-6-astra
context:     long_context
effort:      xhigh
permissions: allow-all
theme:       default (terminal Base-16)
keep alive:  busy
streaming:   on
```

Run `copilot`, then enter `/model` inside its interactive session to see your account's available models and their effort choices. Astra advertises `low`, `medium`, `high`, `xhigh`, and `max`; availability depends on the account and organization policy. The CLI uses canonical `gpt-6-astra`, without Claude Code's `[1m]` suffix.

Change the managed model in `config/copilot/settings.json`; `gg` does not add a model flag. For context or effort changes, also update the matching `--context` or `--effort` flag in `config/zsh/gg.zsh`. Run `scripts/check.sh all` afterward. For an unmanaged installation, `/config model` changes the Copilot user default; here, edit the tracked sources so the next install does not undo your choice.

The custom footer hides built-in fields and runs `~/.copilot/statusline.sh`.

Copilot can add or remove a `staff` field at runtime. Keep that field out of the tracked file. In `statusLine`, `padding` is the only spacing field that works. Per-side spacing belongs in the shell script. `refreshInterval` is `2` seconds, so the status line follows a window resize.

## Global instructions

`config/copilot/copilot-instructions.md` installs as `~/.copilot/copilot-instructions.md`. Copilot loads this native user-global file automatically.

It makes conversational prose direct and concise by default. Requests for more detail still win; code, commands, findings, evidence, caveats, safety information, and technical precision stay complete. It also keeps the working rules: run tools and commands without asking, and work on the task directly.

The file holds reusable behavior and a conditional pointer to `~/Public/dot-configs`. Changes to these managed settings start by reading that folder's `.github/copilot-instructions.md`. Repo-only rules stay there, so unrelated projects do not load them.

No duplicate global `AGENTS.md` or shell-injected instruction directory is needed. Any user-supplied `COPILOT_CUSTOM_INSTRUCTIONS_DIRS` value stays untouched.

Browser automation uses the managed Playwright MCP with Lightpanda only, without an engine fallback. The global rules require `browser_close` at the end of browser work and explicit filenames for outputs to keep. `agentStop` and `sessionEnd` hooks request client-scoped cleanup; subagent-stop hooks do not close the browser. See [Services and automation](Services-and-Automation.md) for lifecycle behavior and [Repository operations](Repository-Operations.md) for screenshot limits.

When a goal or task ends, the global rules require cleanup of every build and temporary file the work created, even without a PR, including files outside the repo. Task-owned background processes that are no longer needed stop too. Tracked files, user files, shared caches, and anything with an unclear owner stay; the agent reports what it removed and kept.

After a PR merges, the global rules require local cleanup before the task is called complete: confirm the merge, remove clean inactive PR worktrees and local branches, prune stale references, remove task-created temporary files, and stop unneeded task-owned processes. Preserve uncommitted or unmerged work, stashes, active sessions and locks, unrelated files, and shared processes. Verify the final state and report anything kept. This is an agent instruction, not an unattended merge hook.

Issues and pull requests follow one workflow, the same in Claude Code and Copilot CLI. `scripts/check.sh instructions` fails if the two files differ in it:

- Every build or fix starts with an issue in the milestone it ships in. If no milestone is open, the agent creates the next release milestone. Labels are added when the repository uses them.
- Work happens on a feature branch or worktree, never on the default branch.
- Every change goes through a pull request that links its issue.
- The agent updates the issue at milestones and blockers.
- The agent merges only when asked, and only after every required check passes on the exact reviewed head commit. It never bypasses checks.
- After a merge, it checks the post-merge jobs and then cleans up.

The agent finds the host from the `origin` remote. On Azure DevOps, the same rules use work items, iterations, tags, branch policies, and `az repos pr create --work-items`. A GitHub repository tracked in Azure Boards links with `AB#<id>`.

The documentation rules follow SonicTerm. In a repository with `wiki/`, the Wiki is the only documentation source. Each page has an English file and a `-zh-CN` file, changed together. The sidebar lists every page once per language; an Azure DevOps code wiki uses `.order`. Docs describe current behavior, checked against the code, and use Mermaid instead of ASCII art.

## GitHub access

Copilot's built-in `github-mcp-server` uses its existing GitHub login. No separate GitHub MCP entry or PAT is needed for this setup. Claude uses authenticated `gh`; see [Repository operations](Repository-Operations.md) for other MCP servers.

## Terminal identity

SonicTerm and RMUX use their real terminal names. Copilot does not know every RMUX or SonicTerm capability path.

The `copilot` wrapper and `gg` start only the Copilot child with:

```text
TERM_PROGRAM=WezTerm
COLORTERM=truecolor
FORCE_COLOR=3
```

This turns on Copilot's supported terminal path. The managed `default` theme uses the terminal's Base-16 colors, so it inherits SonicTerm's Apollo ANSI palette. It does not install or run WezTerm. Other programs still see `SonicTerm` or `rmux`.

## Launch commands

```sh
copilot          # allow-all / YOLO Copilot alias
gg my-project    # titled, unrestricted Copilot session
```

The managed `copilot` alias calls a helper that adds `--yolo` and forwards your arguments unchanged. `gg` also passes `--yolo`. This is identical to `--allow-all`, or `--allow-all-tools --allow-all-paths --allow-all-urls`: tools, paths, and URLs do not ask for approval. No default flags need to be typed. Explicit deny rules and organization policy still apply.

`settings.json` also sets `defaultPermissionMode: "allow-all"` for new interactive sessions launched without the alias. The alias covers resumed sessions and `-p` runs too. This changes permissions, not autopilot mode. GPT-6 Astra is the saved model default; `gg` leaves model selection to settings while still passing long context and xhigh effort. These settings are separate from [Claude Code](Claude-Code.md), which saves `claude-opus-5.6[1m]` and uses `high` launch effort by default. For a one-off override, use `copilot --effort <level>`; `gg` arguments are a title, not CLI flags.

Open a new shell after installation, or reload both launchers in the current shell:

```sh
source ~/.oh-my-zsh/custom/copilot.zsh
source ~/.oh-my-zsh/custom/gg.zsh
```

Remove any later `alias copilot=...` from `~/.zshrc`; it would override the managed alias after oh-my-zsh loads. In particular, the old tools-and-paths-only alias omits URL permissions and bypasses the terminal wrapper and update cleanup. The installer does not edit `~/.zshrc`.

`gg` sends OSC title codes to SonicTerm. Inside RMUX, it also runs `rmux rename-window`; inside native tmux, it renames the window through `tmux-store`. `gg` always runs Copilot CLI in the current terminal; it never opens tmux or RMUX. `gg [words]` only sets the title. See [SonicTerm and Shell](SonicTerm-and-Shell.md).

## Status line

The Copilot status line shares the two-line design and the terminal's ANSI colors with Claude. A padding row comes first, then:

1. model, effort, requests, tasks (hidden when no subagent runs), venv, Cache (the `cache_pct` segment: the share of this session's input read from the prompt cache, such as `88%`: green from 60%, yellow from 30%, red below), and context last (a ten-cell bar, the percentage, and the capacity)
2. branch first, with its indicators (✓ clean or ● dirty, ahead/behind, and a stash icon with the count when there are stashes), then Worktrees (how many the repository has besides the main one, whoever made them; hidden at 0), then Diff (this session's `+added` in green and `-removed` in red, only the nonzero parts, hidden when both are 0), then btw (mermaid-tty's `/btw` item, shared with Claude's status line; hidden here, as mermaid-tty runs only in Claude Code), and the folder path at the right end

Every item is an accent-colored Nerd Font icon, a muted label, and its value; a thin rule separates items, and an item without data is hidden. With `COLUMNS` known, the path is right-aligned and shortened from the left (`…/`) to fit; otherwise it follows the other items. Live-subagent rows stay below the two lines.

The layout follows the window or pane size. Below 80 columns or 30 rows, both status lines use a compact layout: one line with model and effort as one item without a label (`Opus 5.6 · high`), context, branch, and Diff, and no padding row. Context shows only its percentage there, without the bar and the capacity. The other items and the live-subagent rows are not shown there. After a resize the layout changes at the next refresh, within about two seconds. Copilot does not send the size, so the script asks the terminal (`stty size` on `/dev/tty`). When the size is unknown, the two lines show. Setting `COPILOT_STATUSLINE_SEGMENTS` turns the compact layout off.

It reads session JSON with one `jq` call. Both provider status scripts use only the terminal's 16 ANSI colors, so they follow the terminal theme. Git data is cached for five seconds per working directory. GitHub auth data is cached for five minutes.

The `waka` (WakaTime), `wall` (session time), `skills`, and `agent` segments are not in the default list; add them with `COPILOT_STATUSLINE_SEGMENTS`. `skills` and `agent` count user and project files plus the skills and agents of each enabled plugin. The script reads `installedPlugins[]` (`cache_path`, `enabled`) from `~/.copilot/config.json`, skipping its `//` comment lines, and counts `skills/*/SKILL.md` and `agents/*.md` there. The plugin counts are cached until that file changes.

Copilot uses one color that Claude's status line does not: bright white. Model, Effort, Path, and Branch print their values in the bright foreground role, so the identity of the session stands out from ordinary values. Labels use the inactive foreground role; the icon before each label carries its accent: Model and Path are aqua, Branch is orange (ANSI yellow), Context is blue. Segment separators, the empty context cells, and the context capacity suffix also use the inactive foreground role rather than the plain dim attribute. The live-subagent rows and their separator are unchanged. Labels are bright black, the ANSI gray.

Useful environment switches:

| Variable | Work |
|---|---|
| `COPILOT_STATUSLINE_NO_ICONS=1` | Hide icons |
| `COPILOT_STATUSLINE_NO_COLOR=1` | Hide colors |
| `COPILOT_STATUSLINE_MIN_COLS=N` | Set the columns the two lines need (default 80; `0` turns the limit off) |
| `COPILOT_STATUSLINE_MIN_ROWS=N` | Set the rows the two lines need (default 30; `0` turns the limit off) |
| `COPILOT_STATUSLINE_PAD_TOP=N` | Set padding rows (default 1, or 0 in the compact layout) |
| `COPILOT_STATUSLINE_PAD_LEFT=N` | Add left space |
| `COPILOT_STATUSLINE_PAD_RIGHT=N` | Add right space |
| `COPILOT_STATUSLINE_SEGMENTS="..."` | Set segment order; turns the compact layout off |
| `COPILOT_STATUSLINE_GIT_TTL=N` | Set Git cache seconds |
| `COPILOT_STATUSLINE_MAX_SUBAGENTS=N` | Limit live rows |

Run the glyph test:

```sh
~/.copilot/statusline.sh --test
```

## Live subagents

Copilot keeps custom live-subagent UI. Hooks call `~/.copilot/subagent-state.sh`:

- session start/end resets rows;
- subagent start adds a row;
- subagent stop removes the matching row.

The status line reads hook rows first. It can use the session event log when rows are missing.

Claude's sibling status line does not copy this part because Claude Code has native agent UI.

## Cleanup

`scripts/copilot/cleanup-legacy.sh` installs as `~/.copilot/cleanup-legacy.sh`.

It keeps the current Copilot package payload, removes old payloads, removes old backup files, and keeps only the newest process log. `install.sh` runs it after linking. A successful `copilot update` runs it too.

## WakaTime

`install.sh` installs or updates the official plugin:

```text
wakatime/copilot-cli-wakatime
```

It uses the API key from `~/.wakatime.cfg`. The plugin manages its own WakaTime CLI.

The installer removes the old WakaTime MCP, old Homebrew `wakatime-cli`, and old third-party npm plugin when found.

## Feature-Crew

`install.sh` adds the Feature-Crew marketplace and installs or updates its plugin:

```text
feature-crew@feature-crew  (marketplace D0n9X1n/feature-crew)
```

`config/copilot/settings.json` declares the marketplace in `extraKnownMarketplaces`, so later runs update it instead of re-adding it; re-adding would replace the settings link with a plain file. The same step runs for Claude Code. Skills keep their `/fc-*` names; agents register as `feature-crew:fc-*`.

## Check

```sh
copilot --version
copilot plugin list
~/.copilot/statusline.sh --test
scripts/check.sh instructions
scripts/check.sh all
```

See [SonicTerm and shell](SonicTerm-and-Shell.md) for wrapper and title details.
