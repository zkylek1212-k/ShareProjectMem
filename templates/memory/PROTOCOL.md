# Shared Project Memory Protocol

Canonical shared memory lives in the main Git worktree's `.project-memory/`. Linked worktrees
use the absolute memory path from startup output or the generated entry blocks.

## Concurrency
- One agent at a time: use the normal working directory.
- Multiple agents editing concurrently: use separate Git worktrees.
- Never let two agents write to the same working tree concurrently.
- Worktrees share one handoff. A branch notice means the saved handoff describes another branch.
- Record the handoff's `Rev` when you read it (`0` if absent). Write to a separate draft before saving.

## Startup (tiered - full fidelity stays on disk, load only what the task needs)
1. Inspect local state: `git status --short`, `git branch --show-current`, `git log -5 --oneline`.
2. TIER 1 (always): `.project-memory/INDEX.md` and `.project-memory/handoff.md`.
   In Claude Code these are auto-injected by the SessionStart hook - do not re-read them.
3. Read this PROTOCOL when: first time in this repo; the task touches Git/branch/merge/worktree/
   memory files; or the rules seem unclear.
4. TIER 2, only when relevant:
   - `STATE.md`: milestones, multi-module work, planning/release, handoff older than 7 days,
     or Git state differs materially from the handoff commit.
   - `DECISIONS.md`: architecture/design changes - read the quick index first, then only the
     matching DEC entry.
   - `KNOWN_ISSUES.md` / `SESSION_LOG.md` / `archive/`: only if directly relevant.
5. Summarise the current state in <=3 bullets before substantial action.
   Do NOT re-explore what is already recorded and still valid.

## Storage (memory never goes into the project repository)
- `.project-memory/` and the generated entry files (`AGENTS.md`, `.agents/rules/shared-memory.md`,
  `.claude/rules/shared-memory.md`) are excluded in the common Git directory's `info/exclude`.
  The pre-commit guard installed for this clone also rejects force-added memory.
- Where memory is kept is set once per machine with the shared-project-memory plugin:
  `bash <plugin>/scripts/memory-sync.sh link <folder | owner/repo>` (Claude Code: `/memory-sync`).
  - Not linked: `.project-memory/` is a plain folder; the handoff stays on this machine.
  - OneDrive / Google Drive folder: `.project-memory/` links into that folder; the cloud client
    uploads it.
  - Private GitHub repository: `.project-memory/` links into a clone of the user's private memory
    repository; `commit-handoff.sh` commits there and pushes (`MEM_AUTOPUSH=0` skips the push).
- Save through `bash "$memory_root/commit-handoff.sh" --base-rev <N> --file <draft>`, using the
  main memory root and the revision you read. The script records the caller's branch and next revision.
- If the base is stale, the script keeps the draft and current handoff and reports the diff.
  Reconcile the draft with the latest handoff and retry with its revision. A final local check
  precedes an atomic file replacement. Simultaneous writes can still race between those operations,
  and remote stores can diverge.

## Git safety
- `git fetch` is read-only and always allowed. Everything that MUTATES the tree is restricted.
- Committing the user's SOURCE CODE is their decision, not yours.
- Do NOT automatically run `git pull --rebase`, `merge`, `reset`, or force-push on the project. Ever.
- Syncing the private memory repository is done by the memory scripts only (`status.sh`
  fast-forwards behind-only memory and pushes clean ahead-only memory at startup. `MEM_AUTOSYNC=0`
  disables both, `MEM_AUTOPUSH=0` disables push, and `memory-sync.sh sync` commits, rebases and
  pushes). If a script reports a conflict, report it and ask.
- If uncommitted changes exist, inspect them; never overwrite blindly.

## Working
- Source code and tests override stale memory. If memory conflicts with code, flag it and fix the
  memory once verified.
- Prefer small, reversible changes. Don't overwrite another agent's uncommitted work.
- Never store credentials, passwords, API keys, tokens, certificates, or private keys.

## When memory updates are REQUIRED (thresholds - these prevent churn)
Update `handoff.md` if ANY is true:
- Source, tests, config, scripts, or meaningful docs changed.
- Work is incomplete and another agent could continue it.
- Test results, environment assumptions, dependencies, or known risks changed.
- The user made a decision affecting future work.

Update `STATE.md` ONLY when a milestone, macro status, major blocker, or cross-module plan changed.
Append to `DECISIONS.md` ONLY for a durable architectural/technical decision (never rewrite old
ones; add a superseding decision instead).

Do NOT update memory for: read-only questions, trivial explanations, no-change reviews, or failed
exploration with no reusable result.

## Completion (when an update is required)
1. Write a draft in the Handoff format below using the revision you read.
2. Update `STATE.md` only if its criteria apply.
3. Append a decision only if its criteria apply.
4. Run relevant tests/validation.
5. Report `git diff --stat`, results, and remaining risk.
6. Save with `commit-handoff.sh --base-rev <N> --file <draft>` from the main memory path, and tell the
   user what it printed (saved locally / saved in the synced folder / committed and pushed / push
   failed). Memory sync off means the handoff stays on this machine - say so; do not work around it.

## Handoff format
`handoff.md` describes the CURRENT state, not a diary. Rewrite it each time with these sections
(`status.sh` warns when one is missing):
- `## State` - Rev (managed by the save script), Updated (date), Agent, Task, Branch, Commit
  (`git rev-parse --short HEAD` or `Uncommitted`), and what is done.
- `## Verified` - what you actually checked: exact commands and results.
- `## Not verified` - what you did not check or could not run. Never record an unverified pass.
- `## Next` - numbered steps concrete enough to execute without this conversation.
- `## Risks / do not` - open risks, and APIs/files/compatibility constraints not to touch.

## Size policy
- `INDEX.md` tiny (index + rules only, no mutable state).
- Aim for at most 500 UTF-8 characters in `handoff.md`. Startup and save warn above that limit.
  `STATE.md` preferably <=50 lines.
- Before rewriting the handoff, move the previous one's finished-event detail to
  `archive/<YYYY-MM-DD>-<topic>.md` if it is still worth keeping.
- Fidelity over brevity: shorten a file by moving detail into an on-demand file or `archive/`,
  NEVER by deleting facts to hit a line limit.
