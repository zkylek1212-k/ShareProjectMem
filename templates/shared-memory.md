# Shared Project Memory

The main worktree owns `.project-memory/`. In a linked worktree, use the absolute memory path
and startup command in the generated block below.

## Startup — run this ONE command first, every session

```bash
bash .project-memory/status.sh
```

It prints tier-1 memory (`INDEX.md` + `handoff.md`) and reports remote drift. Do not read those two
files separately — you already have their contents.

Then inspect `git status --short` and `git branch --show-current`, and summarise the context in
<=3 bullets before substantial work. Read `.project-memory/PROTOCOL.md` on first entry to this repo,
for Git/worktree work, for memory changes, or when uncertain. Read `STATE.md` and `DECISIONS.md`
only on demand.

## Before finishing

Apply the memory-update criteria in `PROTOCOL.md`. Prepare a handoff draft when the work meets the
threshold; skip memory updates for read-only questions and trivial, no-change work.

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

Never commit `.project-memory/`, `AGENTS.md` or `.agents/` to the project repository.
Do not auto pull, rebase, merge, reset, or force-push without user authorization.
Do not commit the user's source code on your own initiative.
Never store secrets in project memory. Never rewrite historical decisions — supersede them.
