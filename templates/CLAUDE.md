## Shared project memory

The main worktree owns `.project-memory/`. In a linked worktree, use the absolute `Memory root`
shown in the startup output or in the generated `.claude/rules/shared-memory.md` entry.

Tier-1 memory (`INDEX.md` + `handoff.md`) is auto-injected at session start by the
shared-project-memory plugin. If it is present in your context, do NOT re-read those files.
If it is absent, use the startup command in the generated rule, or run
`bash .project-memory/status.sh` from the main worktree.

Before substantial work:
1. Have `.project-memory/INDEX.md` and `.project-memory/handoff.md` in context.
2. Inspect `git status --short` and `git branch --show-current`.
3. Summarise the current context in <=3 bullets.
4. Read `.project-memory/PROTOCOL.md` on first entry, for Git/worktree/merge work, for memory
   changes, or when rules are unclear.
5. Read `STATE.md` / `DECISIONS.md` only when the task needs macro status or architecture history.

Before finishing, apply the memory-update criteria in `PROTOCOL.md` (or run `/handoff`). When an
update is due, write a draft of at most 500 characters and save it using the memory root's
`commit-handoff.sh --base-rev <N> --file <draft>`, with the `Rev` you read (default `0`). Keep your
draft and reconcile with the current handoff if it reports a conflict.
Never commit `.project-memory/`, `AGENTS.md` or `.agents/` to this repository; memory is shared
only through the plugin's `memory-sync.sh` (a cloud folder or a private memory repository).

Do NOT auto pull/rebase/merge/reset/push without user authorization. `git fetch` is fine.
