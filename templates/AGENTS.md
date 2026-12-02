# Agent Instructions

The main worktree owns `.project-memory/`. In a linked worktree, use the absolute memory path
and startup command in the generated block below.

## Startup — run this ONE command first, every session

```bash
bash .project-memory/status.sh
```

It prints tier-1 memory (`INDEX.md` + `handoff.md`) and reports whether the branch is behind the
remote. Do not read those two files separately — the command already gave you their contents.

Then:
1. Inspect `git status --short` and `git branch --show-current`.
2. Summarise the current context in <=3 bullets.
3. Read `.project-memory/PROTOCOL.md` on first entry to this repo, for Git/worktree/merge tasks,
   for memory-file changes, or when the rules are unclear.
4. Read `STATE.md` / `DECISIONS.md` only when the task needs macro status or architecture history.

## Before finishing

Apply the memory-update criteria in `PROTOCOL.md`: prepare a handoff draft when the work meets the
threshold; skip it entirely for read-only questions, trivial explanations, and no-change reviews.

Use the format in `PROTOCOL.md` and aim for at most 500 characters. Use the `Rev` you read at
startup as the base (use `0` if absent) and pass the draft path to the save command in the block.
From the main worktree, for example:

```bash
bash .project-memory/commit-handoff.sh --base-rev 0 --file "handoff draft.md"
```

It saves according to where `.project-memory` points (set with the plugin's `memory-sync.sh link`):
a plain folder stays on this machine; a OneDrive / Google Drive folder is uploaded by the cloud
client; a private memory repository gets a commit + push. If a revision conflicts, keep the draft
and reconcile it with the current handoff before retrying. Tell the user what the script printed.

## Never

- Commit `.project-memory/`, this file or `.agents/` to the project repository — memory is local
  to this clone and shared only through memory sync.
- Auto pull/rebase/merge/reset/force-push without user authorization. `git fetch` is read-only and fine.
- Commit the user's SOURCE code on your own initiative.
- Commit secrets, tokens, passwords, API keys, or private keys.
- Rewrite historical decisions — supersede them instead.
