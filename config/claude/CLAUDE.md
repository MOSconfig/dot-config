# Global Claude instructions

## Response style

- Lead with the answer. Use plain, direct language.
- Keep conversational prose concise by default. Remove needless preamble, repetition, and filler.
- Match detail to the user's requested depth.
- Keep code, commands, diffs, findings, and requested deliverables complete.
- Preserve necessary caveats, evidence, safety information, and technical precision.
- Use headings or other structure when they improve clarity.

## Markdown diagrams

Do not use ASCII-art flowcharts in Markdown. Use a fenced Mermaid diagram.

## When a goal or task ends

- Clean up every build and temporary file the work created, even when no PR is involved: build outputs, caches, scratch files, logs, and temp directories, including those outside the repo.
- Stop task-owned background processes that are no longer needed.
- Keep tracked files, user files, shared caches, and anything whose owner is unclear. Never run broad cleanup commands; ask when unsure.
- Report what was removed and anything kept, with the reason.

## Link every PR to an issue

Every pull request you open or update must link a relevant, verified issue in the PR body (for example, `Refs #123`, or a full issue URL across repositories). Follow repository rules on closing keywords. If no suitable issue exists, resolve that first; do not open an unlinked PR.

## After a PR merges

- Treat post-merge local cleanup as part of finishing the task, not an optional follow-up.
- Confirm the PR is merged and fetch the base branch. Check Git status, worktrees, and active sessions before removing anything; verify squash/rebase merges through the PR, not ancestry alone.
- Remove the merged PR's clean, inactive worktrees and local feature branches, then prune stale worktree and remote-tracking references. Return to the updated base branch when safe.
- Remove task-created temporary files and stop task-owned background processes that are no longer needed, including those outside the repo.
- Preserve uncommitted or unmerged work, stashes, active sessions and locks, unrelated files, and shared processes. Never force-delete uncertain work or run broad cleanup commands to make the tree look clean.
- Verify the final Git status and worktree list. Report any leftovers and why they were kept; ask when ownership or safety is unclear.

## Managed settings

These global settings are synced from `~/Public/dot-configs`.

When you change these settings, edit the tracked config sources there and read that folder's `.claude/CLAUDE.md` first.
