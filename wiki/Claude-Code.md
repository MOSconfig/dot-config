# Claude Code

English | [简体中文](Claude-Code-zh-CN.md)

Claude Code uses a local copilot-relay service in this setup.

```mermaid
flowchart LR
    C[Claude Code] --> R[127.0.0.1:4142]
    R --> G[GitHub Copilot]
```

The source files are under `config/claude/`. They install under `~/.claude/`.

## One-time setup

```sh
./install.sh
npx copilot-relay auth
./install.sh
```

The first Claude Code launch asks if the custom `dummy` API key is allowed. Choose yes. The value is a placeholder required by Claude Code. copilot-relay owns the real GitHub login.

## Model routing

The tracked default is:

```text
Claude-facing name: gpt-6-astra[1m]
Saved picker model: claude-opus-5.5[1m]
Saved Astra effort: high
Saved Opus effort:  high
Launcher effort:    high
Relay match:        exact model id
Upstream model:     gpt-6-astra
```

Claude Code, `claude`, and `cc` use the saved `model`, which defaults to native Claude Opus 5.5 (`claude-opus-5.5[1m]`). The managed config does not set `ANTHROPIC_MODEL`, and the launchers do not add a model flag. `/model` can change the saved choice; `copilot-relay setup` can reset it to the first picker row. An explicit CLI model flag or a caller-provided `ANTHROPIC_MODEL` still overrides saved settings.

copilot-relay 0.9.7 reads one ordered `models:` list in `config/copilot-relay/config.yaml`:

| Order | Upstream | Picker row | Claude-facing name |
|---|---|---|---|
| 1 (relay default) | `gpt-6-astra` | GPT-6 Astra (1M context) | `gpt-6-astra[1m]`; also Fable |
| 2 | `mai-code-2` | MAI Code 2 (1M context) | `mai-code-2[1m]`; also Haiku, small-fast |
| 3 | `gemini-4-neon` | Gemini 4 Neon (1M context) | `gemini-4-neon[1m]`; also Sonnet |
| 4 | `claude-opus-5.5` | Claude Opus 5.5 (1M context) | `claude-opus-5.5[1m]`; native Opus and saved Claude default |

The relay matches exact selected ids, then exact upstream catalog ids (ignoring `[1m]` and case), then a selected Claude family such as `opus`. An unmatched id falls back to the first selected model. Opus is the fourth selected model and picker row. Its alias keeps exact catalog id `claude-opus-5.5[1m]` rather than relying on family matching. Catalog passthrough requires an available upstream catalog entry; the picker is not an allowlist. Version 0.9.1 replaced the old `gptModel`, `opusModel`, `claudeSetup`, and `codexSetup` keys with this list and migrates them on start. Its Codex provider block is marked as written by `copilot-relay setup`; this machine has no `~/.codex`.

The `[1m]` suffix keeps Claude Code's one-million-token context accounting; the relay sends canonical ids upstream without that suffix. Context accounting does not guarantee a full 1M-token conversation history; automatic compaction also depends on model and output budgets. Claude's saved `modelSettings` efforts are `high` (including GPT-6 Astra; no top-level `effortLevel` is set); the launchers pass `--effort high` unless `DOT_CONFIGS_CLAUDE_EFFORT` or an explicit `--effort` overrides it (see [Launch wrappers](#launch-wrappers)), the status-line fallback uses `high`, and the relay uses `thinkEffort: high` only for requests that carry no effort.

The native Opus 5.5 identity is recognized by Claude Code 2.1.281. Change the saved model only in `config/claude/settings.json`. Keep effort changes aligned with `config/zsh/claude.zsh` and `config/zsh/cc.zsh`; their `--effort` defaults still override saved effort preferences. Relay `thinkEffort` (`high`) is the separate fallback for requests without effort. The blank `webSearchBackend` uses the first compatible model in `models:`.

Run `copilot` and enter `/model` to check account availability and effort choices before changing models. That is Copilot's picker, not Claude Code's picker or the relay's local `/v1/models`. To change the list, run `copilot-relay setup`, then commit what it writes to both linked files. After `scripts/check.sh all` passes, apply through `./install.sh` twice and start a new shell and Claude Code session. The installer leaves a healthy relay running; recovery of an unhealthy relay may interrupt requests.

`ANTHROPIC_DEFAULT_OPUS_MODEL` still resolves the Opus alias to native Opus 5.5, the same model as the saved default. Fable calls GPT-6 Astra, Sonnet calls Gemini 4 Neon, and Haiku and small-fast call MAI Code 2 directly; never point Opus at GPT. Relay list and effort changes hot-reload without a restart.

[Upstream Opus 5.5 verification](https://github.com/D0n9X1n/copilot-relay/issues/81) found that automatic tool use works, but forced `tool_choice` values `tool` and `any` return HTTP 400. The relay preserves that error instead of silently switching to automatic selection.

## Main settings

`config/claude/settings.json` sets:

| Key | Value or job |
|---|---|
| `ANTHROPIC_BASE_URL` | `http://127.0.0.1:4142` |
| `ANTHROPIC_AUTH_TOKEN` | local placeholder `dummy` |
| `ANTHROPIC_DEFAULT_OPUS_MODEL` | `claude-opus-5.5[1m]`; exact native Opus catalog id |
| `ANTHROPIC_DEFAULT_FABLE_MODEL` | `gpt-6-astra[1m]`; resolves the Fable alias |
| `ANTHROPIC_DEFAULT_SONNET_MODEL` | `gemini-4-neon[1m]`; resolves the Sonnet alias |
| `ANTHROPIC_DEFAULT_HAIKU_MODEL` | `mai-code-2[1m]`; resolves the Haiku alias |
| `ANTHROPIC_SMALL_FAST_MODEL` | `mai-code-2[1m]`; aligned with the Haiku alias |
| `model` | `claude-opus-5.5[1m]`; saved startup default, unless an explicit CLI or environment override is provided |
| `modelPicker` | four relay rows; replaces the built-in list |
| `modelSettings.claude-opus-5-5.effortLevel` | `high`; Opus 5.5's saved effort preference |
| `modelSettings.gpt-6-astra.effortLevel` | `high`; GPT-6 Astra's saved effort preference |
| `modelSettings.claude-sonnet-5.effortLevel` | `high`; Sonnet 5's saved effort preference |
| `MODEL_REASONING_EFFORT` | `high`; status-line fallback, aligned with the launchers' tracked default `--effort high` |
| `COPILOT_RELAY_MANAGED_DESCRIPTIONS` | sha256 stamps copilot-relay setup uses to know which picker descriptions it wrote; keep them |
| `CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS` | `16` |
| `statusLine.refreshInterval` | `2`; seconds, so mermaid-tty's `/btw` item shows while the answer runs. The script takes about 30 ms |
| `theme` | `custom:apollo`; generated theme assets stay local |
| `CLAUDE_CODE_TMUX_TRUECOLOR` | `"1"`; skip Claude's tmux 256-color cap |
| `autoCompactEnabled` | `true` |
| `autoCompactWindow` | `770000`; retained configured window, not a measured trigger |
| `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE` | `"100"`; retained percentage override |
| `feedbackDrafts` | `off` |
| `enableWorkflows` | `true`; enables multi-agent Workflow scripts |
| `outputStyle` | `Concise`; short replies that lead with the result |
| `tui` | `fullscreen`; the full-screen terminal UI |
| `crossSessionInbound` | `accept`; take messages from other local Claude sessions without a prompt |
| `cleanupPeriodDays` | `7`; delete session transcripts after 7 days of inactivity to save disk space (default 30) |
| `MERMAID_TTY_BTW_STATUS` | `"file"`; mermaid-tty marks a `/btw` it is answering for the status line's btw item, not with its own row |
| `CLAUDE_CODE_AUTO_MODE_SERVER` | `"0"`; auto mode uses classifier requests from Claude Code itself instead of server-side review. Permission checks stay on |

`refreshInterval` belongs inside `statusLine`. The saved Opus, Sonnet, and GPT-6 Astra preferences use `high`. `MODEL_REASONING_EFFORT` is a status-line fallback, not an API effort control. The launchers pass `--effort high` by default; `DOT_CONFIGS_CLAUDE_EFFORT` and an explicit effort on the `claude` command override it. No top-level `effortLevel` is managed. [Copilot CLI](Copilot-CLI.md) keeps its separate Astra/`xhigh` defaults.

### Model picker

`/model` offers four relay rows, written by `copilot-relay setup`:

| Row | Model | Description |
|---|---|---|
| GPT-6 Astra (1M context) | `gpt-6-astra[1m]` | Via Copilot Relay · $10 input / $50 output per 1M tokens |
| MAI Code 2 (1M context) | `mai-code-2[1m]` | Via Copilot Relay · $1 input / $5 output per 1M tokens |
| Gemini 4 Neon (1M context) | `gemini-4-neon[1m]` | Via Copilot Relay · $3 input / $15 output per 1M tokens |
| Claude Opus 5.5 (1M context) | `claude-opus-5.5[1m]` | Via Copilot Relay · $4 input / $20 output per 1M tokens |

`modelPicker.replaceBuiltInOptions` hides the built-in rows, including Haiku and `opusplan`. Claude Code also adds its built-in **Default** row, which cannot be hidden. The saved Opus 5.5 choice is the explicit Claude Opus 5.5 row; it is not the built-in Default row. No row sets `behavesAs`.

The relay stamps each description it wrote in `COPILOT_RELAY_MANAGED_DESCRIPTIONS`. A later `setup` refreshes stamped rows and keeps a description you edited. This is a picker change, not a hard block. No `availableModels` list is set. `modelPicker` needs Claude Code 2.1.242 or later.

### Automatic compaction

The configured window is not the compaction trigger. `autoCompactWindow: 770000` and the `100` percentage override are retained. The earlier 750,000-token calculation used Claude Code 2.1.261's Sonnet output reserve; it is not a verified Opus 5.5 threshold. The current offline Opus request allowed 128,000 output tokens, but that request cap alone does not establish the compaction reserve or trigger.

CLI version, model, output budgets, and environment overrides can change when compaction runs. A turn can cross a trigger before compaction starts. Do not treat these settings as a hard transcript-size limit or guaranteed retained history. Start a new Claude Code session after editing the source settings.

`~/.claude/settings.json` and `~/.claude.json` are different files:

- `settings.json` is linked config, including the `custom:apollo` theme preference.
- `~/.claude.json` is local state. It holds onboarding, API-key approval, the installer's matching Apollo theme selection, project data, and imported MCP servers.

`install.sh` generates `~/.claude/themes/apollo.json` from the verified canonical Apollo release and preserves every unrelated field when it selects `custom:apollo`. The generated theme is local state, not a Git source.

Do not put the local state file in Git.

## Global instructions

`config/claude/CLAUDE.md` installs as `~/.claude/CLAUDE.md` and sets user-wide response style. Conversational prose is direct and concise by default. Requests for more detail still win, and code, commands, findings, evidence, caveats, safety information, and technical precision stay complete.

The global file holds only reusable behavior plus one conditional pointer: these settings are synced from `~/Public/dot-configs`, and a change to them starts by reading that folder's `.claude/CLAUDE.md`. Repo-only rules — the manifest, checks, model policy, and this repo's page list — stay in this repo's own `.claude/CLAUDE.md`, so an unrelated project never loads them. The Wiki and bilingual page rules are global; see below.

Browser automation uses the managed Playwright MCP with Lightpanda only, without an engine fallback. The global rules require `browser_close` at the end of browser work and explicit filenames for outputs to keep. `Stop`, `StopFailure`, and `SessionEnd` hooks also request client-scoped cleanup. See [Services and automation](Services-and-Automation.md) for the turn boundary, idle timeout, and screenshot limits in [Repository operations](Repository-Operations.md).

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

## Launch wrappers

`config/zsh/claude.zsh` wraps `claude` and adds:

```text
--permission-mode bypassPermissions
--effort high
```

Explicit `--model` and `--model=` arguments pass through unchanged. An explicit `--effort` or `--effort=` suppresses the effort default.

If an old shell still starts Opus, check `printenv ANTHROPIC_MODEL`. Remove an unwanted export from its source and run `unset ANTHROPIC_MODEL`, then reload the launchers or open a new shell and start a new Claude session. The wrappers do not erase intentional environment overrides.

### Your own effort

`high` is the tracked default. To start `claude` and `cc` at another effort on your machine, set `DOT_CONFIGS_CLAUDE_EFFORT` in your [overlay](Customization.md):

```zsh
# local/zsh/claude-effort.zsh
export DOT_CONFIGS_CLAUDE_EFFORT=medium
```

The order is:

1. An explicit `--effort` or `--effort=` on `claude` wins. `cc` takes title words, not flags.
2. A non-empty `DOT_CONFIGS_CLAUDE_EFFORT` comes next.
3. Otherwise the launchers pass `high`.

The wrappers pass the value as it is. Claude Code checks it; it warns about an unknown level and uses its own default. The saved `modelSettings` and `MODEL_REASONING_EFFORT` stay `high`. The status line shows the live effort from Claude Code. When Claude Code sends no effort, it shows the `high` fallback, which may not match the live effort. When you first add the file, run `./install.sh` to link it, then open a new shell. After you edit a file that is already linked, open a new shell.

Open a new shell after installation, or reload both launchers at an idle shell prompt before starting a new Claude session:

```zsh
source ~/.oh-my-zsh/custom/claude.zsh
source ~/.oh-my-zsh/custom/cc.zsh
```

The binary rejects `permissions.defaultMode: bypassPermissions` in settings. The command-line flag works. The wrapper also pins model and effort because Claude Code can rewrite settings at runtime.

Because `settings.json` is a symlink, CLI-persisted preferences can appear as source changes. Review `git diff -- config/claude/settings.json` before committing, reconcile only the changed keys with the supported settings above, and rerun `scripts/check.sh all`. Do not restore the whole file and lose other intentional edits.

`cc [words]` sets the SonicTerm title and starts Claude Code with the same defaults. It checks RMUX first and renames its window directly. In native tmux, it uses `tmux-store` to rename the current window on the current socket, without a `PATH` shim. It does not replace the real global `tmux` executable. See [Tmux](Tmux.md). `cc` always runs Claude Code in the current terminal; it never opens tmux or RMUX. The words only set the title. See [SonicTerm and Shell](SonicTerm-and-Shell.md).

Use `rmux claude` only when Claude Code should create agent-team panes. RMUX gives that process a private tmux-compatible shim. No global tmux shim is installed.

## Agent limit

Claude Code v2.1.217 or later is required.

The native admission value is 16. It is not a hard global ceiling:

- a user-started `/subtask` uses a slot but is not blocked by the same boundary;
- a resumed agent can pass the configured count;
- ultracode is exempt;
- workflow agents and team workers use separate limits.

Do not restore the old lifecycle counter hook.

## Status line

Claude and Copilot status lines share the same two-line design, locally generated Apollo colors, and five-second per-directory Git cache. A padding row comes first, then:

1. model, effort, WakaTime, venv, and context last (a ten-cell bar, the percentage, and the capacity, such as `45% of 1.0M`)
2. branch first, with its indicators (✓ clean or ● dirty, ahead/behind, and a stash icon with the count when there are stashes), then Diff (this session's `+added` in green and `-removed` in red, only the nonzero parts, hidden when both are 0), then btw (`answering Ns` while mermaid-tty answers a `/btw` in this session), and the folder path at the right end

Every item is an accent-colored Nerd Font icon, a muted label, and its value; a thin rule separates items, and an item without data is hidden. With `COLUMNS` known, the path is right-aligned and shortened from the left (`…/`) to fit; otherwise it follows the other items. `CLAUDE_STATUSLINE_PAD_TOP` sets the padding rows (default 1).

WakaTime's figure is cached for five minutes, and a fetch is tried at most once in five minutes, failed or not, so the two-second refresh never starts a failing `wakatime-cli` on every render. Both scripts source the same generated Apollo color include. If it is missing or color is disabled, they remain readable without colors. Claude's custom status line has no live-subagent count or tree because Claude Code has native subagent UI. Copilot keeps the custom rows.

The btw item reads mermaid-tty's marker, `~/.cache/mermaid-tty/btw-<session_id>`, keyed by the top-level `session_id` in the status line's input, a lowercase UUID; an id with any other character gets no marker, so a disk that ignores case never gives two sessions one file. Only that one marker is read, so the render costs the same however many empty markers past sessions left. The id is read straight from the text when the payload names `session_id` once and escapes nothing; otherwise `jq` resolves the top-level id first, so key order never decides which marker is read. `jq` also confirms the id is the top-level one once that marker says a `/btw` is being answered. It shows while the marker holds exactly `1` (a trailing newline aside) and was changed less than 300 seconds ago, with the seconds since then, and is hidden otherwise. A crashed session's marker therefore stops showing within five minutes. mermaid-tty writes the marker instead of its own row under the prompt because the tracked `env` sets `MERMAID_TTY_BTW_STATUS=file`. A `/btw` adds no reply, which would rerun the status line, so `refreshInterval` is 2 seconds. Copilot's status line has the same item for the shared layout, but mermaid-tty runs only in Claude Code, so it stays hidden there.

## Plugins

The tracked settings enable:

- `frontend-design@claude-plugins-official`
- `rust-analyzer-lsp@claude-plugins-official`
- `clangd-lsp@claude-plugins-official`
- `swift-lsp@claude-plugins-official`
- `claude-code-wakatime@wakatime`
- `feature-crew@feature-crew`
- `mermaid-tty@mermaid-tty`

The WakaTime marketplace points to the official `wakatime/claude-code-wakatime` Git repository. The Feature-Crew marketplace points to the GitHub repository `D0n9X1n/feature-crew`; `install.sh` also installs or updates that plugin in each CLI on PATH. An old script install of Feature-Crew in `~/.claude` would shadow the plugin. After Claude Code lists the plugin enabled, `install.sh` removes the old `fc-*` agents in `~/.claude/agents/`, the old `fc-*` skills in `~/.claude/skills/`, and `~/.claude/feature-crew.sha256`. It removes only those exact names and skips a linked `agents` or `skills` folder. Older non-`fc-` files from very early releases are not removed; run `./install.sh` from a Feature-Crew clone for those.

The mermaid-tty marketplace points to the GitHub repository `D0n9X1n/mermaid-tty`. The plugin redraws closed `mermaid` fences in Claude's replies as colored box-drawing diagrams, and shows the source for anything it can't draw exactly. `install.sh` installs or updates it in Claude Code. It saves the default theme, which follows the Claude Code theme, unless a theme is already set, so Claude Code does not report the option as unset; `/mermaid-tty source` shows diagrams as source.

Every `install.sh` run, and so every `uu`, also refreshes all Claude Code marketplaces and updates each enabled user plugin, including the official LSP and WakaTime plugins. Project and local plugins are left to their repos. Claude Code's built-in `@builtin` plugins ship with Claude Code and are skipped. During the Plugins step, `uu` names the active CLI and plugin and shows the installed version for unchanged plugins. Its final recap lists successful changes and counts unchanged plugins. A plugin update applies after Claude Code restarts.

## Common fixes

### Colors differ inside RMUX

Claude Code 2.1.278 caps color output at 256 colors when `TMUX` is present, even with `COLORTERM=truecolor` and `FORCE_COLOR=3`. RMUX exports `TMUX` for compatibility, but supports truecolor. The managed `env.CLAUDE_CODE_TMUX_TRUECOLOR: "1"` skips that client-side cap and keeps the Apollo palette unchanged. Without `TMUX`, native SonicTerm has no such cap to bypass.

Start a new Claude Code process after applying the setting; an existing process has already initialized its colors. You can use `claude --continue` to resume the conversation. Do not restart the RMUX server: it already supports truecolor, and restarting it stops pane applications. Reloading or reconnecting RMUX does not reinitialize a running Claude process. Keep `TERM=tmux-256color`, `TERM_PROGRAM=rmux`, and the private `rmux claude` teammate shim unchanged.

### Claude asks for onboarding every time

`hasCompletedOnboarding` is missing from local `~/.claude.json`. Complete onboarding once on that Mac.

### The `dummy` key is rejected

The first prompt was answered no. In local `~/.claude.json`, move `dummy` from `customApiKeyResponses.rejected` to `approved`, or complete the approval flow again.

### Small jobs get `model_not_supported`

Keep the Haiku and small-fast aliases set to `mai-code-2[1m]`, the same model as the MAI picker row. Check that bare `mai-code-2` is still in the relay's `models:` list and that the relay base URL is right.

### Relay rewrites settings

`~/.claude/settings.json` and `~/.copilot-relay/config.yaml` link into this repo, so the relay writes the tracked files. It saves a backup under `~/.copilot-relay/backups` first. Review `git diff`: keep the picker rows, their stamps, and the `models:` list it wrote, and restore anything else.

### Relay token expired

```sh
npx copilot-relay auth
./install.sh
```

A deep relay check that exits with code 2 normally needs login again, not a restart.

## Check

```sh
launchctl print "gui/$(id -u)/com.d0n9x1n.copilot-relay" | grep state
curl -fsS http://127.0.0.1:4142/healthz
scripts/check.sh instructions
scripts/check.sh all
```

See [Services and automation](Services-and-Automation.md) for launchd and health checks.
