---
description: Scaffold shared project memory for this clone (.project-memory/, entry files for all three agents, git hook) — never committed to the project repo
---

Set up cross-tool shared project memory in the current repository.

1. Run the scaffolding script. On Windows, use the bundled PowerShell installer so `bash`
   cannot resolve to WSL:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/install.ps1" "${PWD}"
```

On macOS/Linux, run:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/init-memory.sh"
```

2. Report what it created or refreshed. Existing memory content is preserved.

3. Then fill in the two placeholder files from what you can actually verify about this repo —
   read the README, package/build files, and recent `git log` first. Do NOT invent status:

   - `.project-memory/STATE.md` — current milestone, macro progress, long-term tasks. Mark
     anything you inferred rather than confirmed as `Unverified`.
   - Handoff draft — fill the Handoff format sections (`## State` with
     Agent/Branch/Commit from the real repo state, `## Verified`, `## Not verified`, `## Next`,
     `## Risks / do not`). If there is no work in flight, say so plainly rather than fabricating a task.
     Save the draft with the main memory root's `commit-handoff.sh --base-rev <N> --file <draft>`
     using the current `Rev` (initially `0`).

4. Tell the user:
   - The memory and the generated `AGENTS.md` / `.agents/` are local to this clone (listed in
     `.git/info/exclude`) and must never be committed to the project repository.
   - To share memory between computers, run `/memory-sync` (a OneDrive / Google Drive
     folder, or a private GitHub repository). Until then the handoff stays
     on this machine.
   - Hooks are installed for the clone, using the common Git directory by default. Run the installer
     on each clone. The `CLAUDE.md` block can be committed if the user wants these instructions shared.
