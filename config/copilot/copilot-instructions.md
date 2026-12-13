# Global Copilot CLI instructions

## Response style

- Lead with the answer. Use plain, direct language.
- Keep conversational prose concise by default. Remove needless preamble, repetition, and filler.
- Match detail to the user's requested depth.
- Keep code, commands, diffs, findings, and requested deliverables complete.
- Preserve necessary caveats, evidence, safety information, and technical precision.
- Use headings or other structure when they improve clarity.

## Working rules

- Run tools and commands without asking for approval.
- Work on the task directly.

## Browser automation

- Use the managed Playwright MCP, which runs Lightpanda. Do not launch Chromium, Chrome, Firefox, or WebKit as a fallback.
- Call `browser_close` when browser work ends. Save requested outputs with explicit filenames; automatic snapshots and logs are temporary.
- Lightpanda screenshots are simplified renderings, not proof of visual fidelity. Report unsupported browser features instead of switching engines.

## When a goal or task ends

- Clean up every build and temporary file the work created, even when no PR is involved: build outputs, caches, scratch files, logs, and temp directories, including those outside the repo.
- Stop task-owned background processes that are no longer needed.
- Keep tracked files, user files, shared caches, and anything whose owner is unclear. Never run broad cleanup commands; ask when unsure.
- Report what was removed and anything kept, with the reason.

## Issue and pull request workflow

- Find the host from the `origin` remote: `github.com` is GitHub; a host ending in `dev.azure.com` (including `ssh.dev.azure.com`) or `visualstudio.com` is Azure DevOps. The rules use GitHub words; see the Azure DevOps mapping below.
- Every build or fix starts with a GitHub issue. Find one or open one, and put it in the milestone the work ships in; create the next release milestone when none is open. Add labels when the repository uses them.
- Work on a feature branch or worktree. Never commit to the default branch. Keep commits focused and keep unrelated local changes out.
- Open a pull request for every change and link the issue in its body (`Fixes #123`, `Refs #123`, or a full issue URL across repositories). Follow repository rules on closing keywords. Do not open an unlinked pull request.
- Keep the issue updated at milestones and blockers. Say plainly what is done locally, tested, pushed, and merged. Do not close unfinished work.
- Merge only when the user or task asks, and only after every required check passes on the exact reviewed head commit. A queued, missing, cancelled, skipped, or failed check blocks the merge. Never bypass checks or branch protection.
- After a merge, confirm every post-merge job (such as Wiki publishing) succeeded for the merge commit; report a failure instead of calling the work done. Then do the cleanup below.
- In Azure DevOps, an issue is a work item, a milestone is the iteration it ships in (do not create iterations), and labels are tags. Link the work item with `az repos pr create --work-items <id>`; a GitHub repo tracked in Azure Boards uses `AB#<id>`. Required checks are branch policies, and merging is completing the pull request. Never override or bypass policies, and set auto-complete only when asked. Use `az repos`, `az boards`, and `az pipelines` where GitHub uses `gh`.

## After a PR merges

- Treat post-merge local cleanup as part of finishing the task, not an optional follow-up.
- Fetch the base branch. Check Git status, worktrees, and active sessions before removing anything; verify squash/rebase merges through the PR, not ancestry alone.
- Remove the merged PR's clean, inactive worktrees and local feature branches, then prune stale worktree and remote-tracking references. Return to the updated base branch when safe.
- Preserve uncommitted or unmerged work, stashes, active sessions and locks, unrelated files, and shared processes. Never force-delete uncertain work or run broad cleanup commands to make the tree look clean.
- Verify the final Git status and worktree list. Report any leftovers and why they were kept; ask when ownership or safety is unclear.

## Documentation

- When a repository has a `wiki/` folder, it is the only documentation source. Do not track specs, plans, or reviews; keep them in an ignored local `docs/` folder. Never edit the published Wiki directly.
- Each topic has an English `<Page>.md` and a Simplified Chinese page `<Page>-zh-CN.md`. Change both in the same commit, with the same headings and facts, and link each to the other.
- On GitHub, `wiki/_Sidebar.md` lists every page once in each language. An Azure DevOps code wiki uses a `.order` file instead. Add new pages to the navigation.
- Check the code, defaults, and workflows before you describe them. Write current behavior only, not plans. Use short words and short sentences.
- A change that alters documented behavior updates the docs in the same pull request.
- Do not use ASCII-art flowcharts in Markdown. Use a fenced Mermaid diagram.

## Managed settings

These global settings are synced from `~/Public/dot-configs`.

When you change these settings, edit the tracked config sources there and read that folder's `.github/copilot-instructions.md` first.
