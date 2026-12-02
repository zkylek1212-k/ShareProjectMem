---
name: shared-project-memory
description: Manually initialize shared project memory in the current Git repository. Use only when the user explicitly invokes this skill or asks to initialize this project's shared memory.
---

# Shared Project Memory initializer

Use this skill only after the user explicitly invokes `$shared-project-memory` or asks to initialize shared project memory. Do not initialize a project just because it is new or because memory is mentioned.

1. Work only in the requested project. Check whether the main worktree already has `.project-memory/`. The installer preserves existing memory content and refreshes scripts and hooks.
2. Confirm the target is a Git repository with `git rev-parse --git-dir`. If it is not, ask before running `git init`; initialization requires Git hooks.
3. Run the bundled installer from the plugin root. On Windows, use
   `powershell.exe -NoProfile -ExecutionPolicy Bypass -File <plugin-root>/install.ps1 <target-repository>`
   so Windows cannot resolve `bash` to WSL. On macOS/Linux, run
   `<plugin-root>/install.sh <target-repository>`.
4. Report created files and the installed hooks. Hooks are installed per clone, using the common Git directory by default. Do not commit or push unless asked.
5. Populate `STATE.md` and prepare a handoff draft using verifiable project files and history. Follow the main worktree's `.project-memory/PROTOCOL.md` and save the draft using `commit-handoff.sh --base-rev <N> --file <draft>`.
6. To share memory between computers (only when the user asks), run `bash <plugin-root>/scripts/memory-sync.sh link <store>` in the project, where `<store>` is a OneDrive / Google Drive folder or the user's private GitHub repository (`owner/repo`). The store is remembered per machine, so later projects need only `memory-sync.sh link`. It refuses a public repository and never touches the project repository.
