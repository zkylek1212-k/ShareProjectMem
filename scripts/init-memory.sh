#!/usr/bin/env bash
# Scaffold shared project memory for the current clone.
# Idempotent: preserves memory content and refreshes installed scripts. Memory stays out of the project
# repository: it stays local (.git/info/exclude) and is shared with scripts/memory-sync.sh.
set -e

ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
T="$ROOT/templates"
MEM=".project-memory"

. "$ROOT/scripts/project-root.sh"
. "$ROOT/scripts/install-hooks.sh"
project_roots || {
  echo "No normal Git main worktree found. Run 'git init' first."
  exit 1
}
cd "$MAIN_ROOT"

copy_if_absent() {  # $1=src $2=dst
  if [ -e "$2" ]; then
    echo "  skip (exists): $2"
  else
    mkdir -p "$(dirname "$2")"
    cp "$1" "$2"
    echo "  created:       $2"
  fi
}

echo "Scaffolding shared project memory..."
mkdir -p "$MEM/archive"

for f in INDEX.md handoff.md STATE.md DECISIONS.md PROTOCOL.md; do
  copy_if_absent "$T/memory/$f" "$MEM/$f"
done
for f in status.sh sync-entry-files.sh commit-handoff.sh; do
  cmp -s "$T/$f" "$MEM/$f" || cp "$T/$f" "$MEM/$f"
  chmod +x "$MEM/$f"
done
bash "$MEM/sync-entry-files.sh" --upgrade "$T"
install_hooks

# CLAUDE.md: append the memory block only if not already referenced
if ! grep -q 'project-memory' CLAUDE.md 2>/dev/null; then
  if git ls-files --error-unmatch -- CLAUDE.md >/dev/null 2>&1 || git cat-file -e HEAD:CLAUDE.md 2>/dev/null; then
    marker="$GIT_COMMON_DIR/spm-manual-claude-md"
    if [ ! -e "$marker" ]; then
      printf 'Tracked CLAUDE.md was left in place. Add the shared memory instructions from "%s/CLAUDE.md" manually.\n' "$T" >&2
      touch "$marker"
    fi
  else
    printf '\n' >> CLAUDE.md
    cat "$T/CLAUDE.md" >> CLAUDE.md
    echo "  updated:       CLAUDE.md"
  fi
else
  echo "  skip (exists): CLAUDE.md block"
fi

echo
echo "Done. Next:"
echo "  1. Fill in $MEM/STATE.md and $MEM/handoff.md for this project."
echo "  2. Never commit $MEM, AGENTS.md or .agents to this repository. To share memory between"
echo "     computers: bash \"$ROOT/scripts/memory-sync.sh\" link <cloud folder | owner/private-repo>"
echo "     (Claude Code: /memory-sync). Until then the handoff stays on this machine."
echo "  3. Run this installer on each clone to set up its Git hooks. CLAUDE.md instructions can be committed."
