# CLAUDE.md

Read `wiki/README.md` first.

The Wiki is the full source of truth for this repo. Do not copy its full help into this file.

## Repo map

- `config/` has config used now.
- `scripts/` has code that runs and external release pins.
- `wiki/` has all full help.
- `local/` belongs to forks and private overlays. Upstream never tracks it; see `wiki/Customization.md`.
- `install.sh` stays at the root.

`config/manifest.tsv` is the install list. A new managed file needs a manifest row.

Tool-required files stay at fixed paths: `.claude/CLAUDE.md`, `.github/copilot-instructions.md`, `.github/workflows/*.yml`, `.gitignore`.

## Instruction scope

`config/` holds the globally synced config for every project. Globals keep reusable behavior plus one conditional pointer back here. Anything repo-only stays in this file.

## Model policy

The `/model` picker lists GPT-6.2 Astra, Claude Opus 5.5, Grok 4.7, and Gemini 4 Neon, all through copilot-relay. `ANTHROPIC_MODEL` and the launchers start `claude-opus-5-5[1m]` at `high` (a user's `DOT_CONFIGS_CLAUDE_EFFORT` overrides the launchers' effort); the saved `model` stays on one of the picker rows (`claude-opus-5.5[1m]` in the tracked config, or the first row after `copilot-relay setup`). Aliases map Opus to `claude-opus-5-5[1m]`, Fable to `gpt-6.2-astra[1m]`, Sonnet to `gemini-4-neon[1m]`, and Haiku and small-fast to `grok-4.7`.

copilot-relay 0.9.1 reads one ordered `models:` list: `gpt-6.2-astra`, `claude-opus-5.5`, `grok-4.7`, `gemini-4-neon`. It matches the exact id first, then the Claude family. `copilot-relay setup` owns the picker rows and their stamps; keep what it writes.

GPT ids and picker labels are allowed in Claude settings. Keep Opus native; never point Opus at GPT.

## Before an edit

Read the matching Wiki page:

- config and links: `wiki/Repository-Operations.md`
- Claude: `wiki/Claude-Code.md`
- Copilot: `wiki/Copilot-CLI.md`
- tmux and RMUX: `wiki/Tmux.md` and `wiki/RMUX.md`. Windows uses RMUX; macOS and Linux use native tmux, where `rr`/`rl`/`rd`/`rh`/`rs` run `tt`/`tl`/`td`/`th`/`ts`. Keep RMUX out of the macOS installer.
- terminal and zsh: `wiki/SonicTerm-and-Shell.md`
- services: `wiki/Services-and-Automation.md`
- checks and release: `wiki/Development-and-Releases.md`

Keep English and `-zh-CN` Wiki pages together. Keep the root README short.

Keep the status-line layout and cache aligned. Preserve the documented provider metrics and live-subagent differences. Launchd files under `config/launchd/` are templates; run `install.sh` to render them.

## Check

```sh
scripts/check.sh all
```

For a config change, run `./install.sh` twice after checks pass. Then verify the links and launchd jobs named in the Wiki.

## Safety

This repo is public. Do not commit tokens, keys, auth files, logs, runtime state, SonicTerm save locks, or `.claude/worktrees/`.

Do not force-push. Do not use `--no-verify` unless the user asks.
After merging a PR, complete the branch/worktree cleanup in `wiki/Development-and-Releases.md`, preserving active and unmerged work.
