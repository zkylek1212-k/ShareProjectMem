#!/usr/bin/env bash
# Claude Code SessionStart hook: inject tier-1 shared memory into the session context.
#
# Thin wrapper on purpose. The real logic lives in the REPO at .project-memory/status.sh so that
# Codex, Antigravity and humans run the exact same thing - one definition of "startup memory",
# versioned with the project rather than with this plugin.

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  [ ! -f ".project-memory/status.sh" ] || exec bash ".project-memory/status.sh"
  exit 0
fi

. "$(dirname "$0")/project-root.sh"
project_roots || exit 0
MEM="$MAIN_ROOT/.project-memory"
[ -f "$MEM/status.sh" ] || exit 0
if ! same "$MAIN_ROOT" "$CALLER_ROOT"; then
  for entry in AGENTS.md .agents/rules/shared-memory.md; do
    if [ ! -e "$CALLER_ROOT/$entry" ] && [ -z "$(git -C "$CALLER_ROOT" ls-files -- "$entry")" ] \
       && ! git -C "$CALLER_ROOT" cat-file -e "HEAD:$entry" 2>/dev/null; then
      bash "$MEM/sync-entry-files.sh" --worktree "$CALLER_ROOT" </dev/null >/dev/null 2>&1 &
      break
    fi
  done
fi
export SPM_CALLER_ROOT="$CALLER_ROOT"
exec bash "$MEM/status.sh"
