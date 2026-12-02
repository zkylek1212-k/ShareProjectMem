#!/usr/bin/env bash
# Print tier-1 shared memory (INDEX + handoff), optionally after a safe fast-forward sync.
#
# TOOL-AGNOSTIC: this is the single source of truth for "what an agent sees at startup".
#   Claude Code  - run automatically by the shared-project-memory plugin's SessionStart hook.
#   Codex        - AGENTS.md instructs the agent to run it as its first command.
#   Antigravity  - .agents/rules/shared-memory.md instructs the same.
#   Human/other  - just run: bash .project-memory/status.sh
#
# Order matters: sync FIRST, then print - so what you read is the fresh memory.

export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND-ssh -o ConnectTimeout=5 -o BatchMode=yes}"
CALLER_DIR="${SPM_CALLER_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd -P)}"
CALLER_DIR="$(cd -- "$CALLER_DIR" && pwd -P)" || exit 0
MEM="$(cd -- "$(dirname "$0")" && pwd)"
[ -f "$MEM/handoff.md" ] || exit 0   # not a memory-enabled repo -> do nothing

# Safe auto-sync switch for the private MEMORY repository (never the project): 1 = fast-forward
# when safe (default), 0 = report only.
AUTOSYNC="${MEM_AUTOSYNC:-1}"

SYNC_NOTE=""
# Remote check only when the memory is linked to a private GitHub memory repository
# (set up with the plugin's memory-sync.sh). Memory sync off (a plain folder in the project) or a
# cloud-drive folder: no network access at all.
g() { git -C "$MEMREAL" "$@"; }
run_net() {
  "$net_timeout" -k 1 "${SPM_NET_TIMEOUT:-8}" git -C "$MEMREAL" "$@"
}
path_key() {
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*|Darwin) printf '%s' "$1" | tr '[:upper:]' '[:lower:]' ;; *) printf '%s' "$1" ;; esac
}
display_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -am "$1"; else printf '%s\n' "$1"; fi
}
MEMREAL="$(cd "$MEM" && pwd -P)"
PROJREAL="$(cd "$MEM/.." && pwd -P)"
sync_memory() {
  local net_timeout fetch_ok behind ahead dirty
  if command -v timeout >/dev/null 2>&1; then
    net_timeout=timeout
  elif command -v gtimeout >/dev/null 2>&1; then
    net_timeout=gtimeout
  else
    SYNC_NOTE="> Memory auto-sync skipped (no timeout command available). Showing local memory."
    return
  fi
  fetch_ok=1
  run_net -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=5 fetch --quiet 2>/dev/null || fetch_ok=0
  behind=$(g rev-list --count 'HEAD..@{u}' 2>/dev/null || echo 0)
  ahead=$(g rev-list --count '@{u}..HEAD' 2>/dev/null || echo 0)
  dirty=$(g status --porcelain 2>/dev/null)

  if [ "$ahead" -gt 0 ] && [ "$behind" -gt 0 ]; then
    SYNC_NOTE="> Memory sync: diverged (ahead=$ahead, behind=$behind)."
  elif [ "$behind" -gt 0 ]; then
    # Triple guard: switch on + clean tree + no divergent local commits.
    if [ "$AUTOSYNC" = "1" ] && [ -z "$dirty" ] && [ "${ahead:-0}" -eq 0 ]; then
      if [ "$fetch_ok" = 1 ] && run_net -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=5 pull --ff-only --quiet 2>/dev/null; then
        SYNC_NOTE="> Auto-synced: fast-forwarded $behind commit(s). Memory below is fresh."
      else
        SYNC_NOTE="> Auto-sync aborted. Memory below may be stale - tell the user to run memory-sync.sh sync."
      fi
    else
      SYNC_NOTE="> Behind remote by $behind commit(s) (ahead=$ahead, uncommitted=$([ -n "$dirty" ] && echo yes || echo no)). Do NOT auto-pull; report this and ask the user."
    fi
  elif [ "$ahead" -gt 0 ]; then
    if [ "$AUTOSYNC" = 1 ] && [ "${MEM_AUTOPUSH:-1}" = 1 ] && [ -z "$dirty" ]; then
      if [ "$fetch_ok" = 1 ] && run_net -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=5 push --quiet 2>/dev/null; then
        SYNC_NOTE="> Auto-pushed $ahead pending memory commit(s)."
      else
        SYNC_NOTE="> $ahead pending commit(s) not pushed (offline/conflict); run memory-sync.sh sync."
      fi
    fi
  fi
}

if [ "$(path_key "$MEMREAL")" != "$(path_key "$PROJREAL/.project-memory")" ] \
   && memtop="$(g rev-parse --show-toplevel 2>/dev/null)" \
   && [ "$(path_key "$(cd -- "$memtop" && pwd -P)")" != "$(path_key "$PROJREAL")" ] \
   && g rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
  sync_memory
fi

echo "# Shared project memory (tier 1)"
echo
if [ "$(path_key "$CALLER_DIR")" != "$(path_key "$PROJREAL")" ]; then
  printf 'Memory root: %s\nWorktree: %s\n\n' "$(display_path "$MEM")" "$(display_path "$CALLER_DIR")"
fi
branch="$(git -C "$CALLER_DIR" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
if [ -z "$branch" ] && branch="$(git -C "$CALLER_DIR" rev-parse --short HEAD 2>/dev/null)"; then branch="detached@$branch"; fi
handoff_branch="$(awk '/^- Branch:/ {sub(/^- Branch:[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); if (NF && $0 !~ /^</) {print; exit}}' "$MEM/handoff.md")"
if [ -n "$handoff_branch" ] && [ -n "$branch" ] && [ "$handoff_branch" != "$branch" ]; then
  printf "> Branch notice: handoff describes branch '%s', current worktree is on '%s'.\n\n" "$handoff_branch" "$branch"
fi
for file in "$MEM"/handoff*conflict* "$MEM"/handoff*Conflict* "$MEM"/handoff-*.md; do
  if [ -f "$file" ]; then
    printf '> Memory sync-conflict copy found: %s\n\n' "${file##*/}"
    break
  fi
done
echo "This is the canonical cross-agent memory. Do NOT re-read INDEX.md or handoff.md -"
echo "you already have them below. Read STATE.md / DECISIONS.md / PROTOCOL.md only on demand,"
echo "per the rules in INDEX.md."
[ -n "$SYNC_NOTE" ] && { echo; echo "$SYNC_NOTE"; }
echo
echo "## INDEX.md"
cat "$MEM/INDEX.md" 2>/dev/null
echo
echo "## handoff.md"
cat "$MEM/handoff.md" 2>/dev/null

# Handoff shape check (see PROTOCOL.md "Handoff format"): a missing section is easy to miss in
# free text, and an oversized Tier 1 gets truncated by context-injection hooks.
REQUIRED_SECTIONS=("## State" "## Verified" "## Not verified" "## Next" "## Risks / do not")
MISSING=()
for sec in "${REQUIRED_SECTIONS[@]}"; do
  grep -qF -- "$sec" "$MEM/handoff.md" 2>/dev/null || MISSING+=("$sec")
done
SIZE=$(LC_ALL=C tr -d '\200-\277' < "$MEM/handoff.md" | wc -c | tr -d '[:space:]')
if [ "${#MISSING[@]}" -gt 0 ] || [ "$SIZE" -gt 500 ]; then
  echo
  echo "> Handoff check:"
  [ "${#MISSING[@]}" -gt 0 ] && echo ">   missing section(s): ${MISSING[*]} - treat the handoff as incomplete and verify against Git."
  [ "$SIZE" -gt 500 ] && echo ">   handoff.md is $SIZE chars (limit 500) - tighten it and move finished-event detail to archive/."
fi

# The checks above are informational; reading memory itself succeeded.
exit 0
