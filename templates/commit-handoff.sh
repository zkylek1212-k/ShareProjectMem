#!/usr/bin/env bash
# Save a revision of the handoff locally, in a synced folder, or in a private Git store.
# Usage: commit-handoff.sh [--base-rev <N>] [--file <draft>] [--branch <name>] ["message"]
set -e
export GIT_TERMINAL_PROMPT=0
CALLER_DIR="${SPM_CALLER_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd -P)}"
MEM="$(cd -- "$(dirname "$0")" && pwd)"
MASTER="$MEM/handoff.md"
PROJREAL="$(cd -- "$MEM/.." && pwd -P)"
MEMREAL="$(cd -- "$MEM" && pwd -P)"

die() { printf '%s\n' "$*" >&2; exit 1; }
base="" draft="" branch="" message=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --base-rev|--file|--branch)
      [ "$#" -gt 1 ] && [ -n "$2" ] || die "$1 requires a value."
      case "$1" in
        --base-rev) [[ "$2" =~ ^[0-9]+$ ]] || die "--base-rev requires a nonnegative integer."; base="$2" ;;
        --file) draft="$2" ;;
        --branch) branch="$2" ;;
      esac
      shift 2 ;;
    --*) die "Unknown option: $1" ;;
    *) [ -z "$message" ] || die "Expected a single commit message."; message="$1"; shift ;;
  esac
done
if [ -n "$draft" ]; then
  case "$draft" in /*|[A-Za-z]:/*|[A-Za-z]:\\*) ;; *) draft="$PWD/$draft" ;; esac
  [ -f "$draft" ] || die "Draft not found: $draft"
fi

rev() {
  local value
  value="$(awk '
    { sub(/\r$/, "") }
    /^## State[[:space:]]*$/ { state=1; next }
    /^## / { state=0 }
    state && /^- Rev:[[:space:]]*[0-9]+[[:space:]]*$/ {
      sub(/^- Rev:[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); print; exit
    }
  ' "$1")" || return 1
  decimal "$value"
}
decimal() { printf '%s\n' "$1" | sed 's/^0*//; s/^$/0/'; }

conflict() {
  printf 'Conflict: handoff.md is now at rev %s (you read rev %s).\n' "$1" "$base"
  if [ -n "$draft" ]; then diff -u -- "$MASTER" "$draft" || true; fi
  exit 2
}
has_secret() {
  grep -qiE '(api[_-]?key|secret|password|passwd|token)[[:space:]]*[:=][[:space:]]*[^[:space:]]{12,}|BEGIN ([A-Z0-9]+ )?PRIVATE KEY'
}
added_lines() {
  awk '/^diff --git / { hunk=0 } /^@@ / { hunk=1 } hunk && /^\+/ {print substr($0, 2)}'
}
char_count() { LC_ALL=C tr -d '\200-\277' < "$1" | wc -c | tr -d '[:space:]'; }

snapshot="$(mktemp)"
temp="$MEM/.handoff.md.tmp.$$.$RANDOM"
trap 'rm -f -- "$snapshot" "$temp"' EXIT
cp -- "$MASTER" "$snapshot"
current="$(rev "$snapshot")"
base="$(decimal "${base:-$current}")"
[ "$base" = "$current" ] || conflict "$current"
if [ "${#current}" -gt 19 ] || [[ "$current" = 9223372036854775807 ]] \
   || { [ "${#current}" = 19 ] && [[ "$current" > 9223372036854775807 ]]; }; then
  die "Handoff revision is too large to increment."
fi
next="$((current + 1))"
if [ -z "$branch" ]; then
  branch="$(git -C "$CALLER_DIR" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
  if [ -z "$branch" ] && branch="$(git -C "$CALLER_DIR" rev-parse --short HEAD 2>/dev/null)"; then branch="detached@$branch"; fi
fi

# Emit a single Rev and Branch within State. Restore the section for legacy free-form handoffs.
SPM_HANDOFF_BRANCH="$branch" awk -v next_rev="$next" '
  { sub(/\r$/, "") }
  function state() {
    print "## State"
    print "- Rev: " next_rev
    if (length(ENVIRON["SPM_HANDOFF_BRANCH"])) print "- Branch: " ENVIRON["SPM_HANDOFF_BRANCH"]
    seen=in_state=1
  }
  /^## State[[:space:]]*$/ && !seen {state(); next}
  /^## / {in_state=0}
  in_state && /^- Rev:/ {next}
  in_state && /^- Branch:/ && length(ENVIRON["SPM_HANDOFF_BRANCH"]) {next}
  {print}
  END {if (!seen) {print ""; state()}}
' "${draft:-$snapshot}" > "$temp"

changes="$(diff -au -- "$snapshot" "$temp")" || [ "$?" = 1 ] || die "Could not compare the handoff draft."
if added_lines <<< "$changes" | has_secret; then
  die "Possible secret in the new memory content. Remove it, then run this again."
fi

# shortcut: the revision check and rename are separate, use a store-side lock or CAS for stronger concurrency.
current="$(rev "$MASTER")"
[ "$base" = "$current" ] || conflict "$current"
mv -f -- "$temp" "$MASTER"
size="$(char_count "$MASTER")"
if [ "$size" -gt 500 ]; then
  printf 'Warning: handoff.md is %s chars (recommended limit 500) - consider tightening it and moving detail to archive/.\n' "$size"
fi
[ ! -f "$MEM/sync-entry-files.sh" ] || bash "$MEM/sync-entry-files.sh" --all-worktrees >/dev/null

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
case "$(lower "$MEMREAL")" in
  "$(lower "$PROJREAL/.project-memory")")
    echo "Not linked: the handoff is saved on this machine only. To share it between computers, run the plugin's memory-sync.sh link."
    exit 0 ;;
esac

d="$MEMREAL"
while [ -n "$d" ] && [ "$d" != "/" ] && [ "$d" != "$(dirname "$d")" ]; do
  if [ -f "$d/.workbench-memory.json" ]; then
    echo "Saved in the synced folder ($d); your cloud drive uploads it. Nothing else to do."
    exit 0
  fi
  d="$(dirname "$d")"
done

MEMTOP="$(git -C "$MEMREAL" rev-parse --show-toplevel 2>/dev/null || true)"
if [ -z "$MEMTOP" ] || [ "$(lower "$(cd -- "$MEMTOP" && pwd -P)")" = "$(lower "$PROJREAL")" ]; then
  die "The memory folder is linked but is neither a synced folder nor a git repository. Check it with memory-sync.sh status."
fi
TOPREAL="$(cd -- "$MEMTOP" && pwd -P)"
REL="${MEMREAL#"$TOPREAL"/}"
g() { git -C "$MEMTOP" "$@"; }

if [ -z "$(g status --porcelain -- "$REL")" ]; then
  echo "No memory changes to commit."
  exit 0
fi
g add -A -- "$REL"
if g diff --cached --text -U0 -- "$REL" | added_lines | has_secret; then
  g reset -q -- "$REL"
  die "Possible secret in the staged memory content. Remove it, then run this again."
fi

MSG="${message:-docs(memory): update handoff}"
g commit -q -m "$MSG" -- "$REL"
echo "Committed memory to the private repository: $(g rev-parse --short HEAD) $MSG"

if [ "${MEM_AUTOPUSH:-1}" != 1 ]; then
  echo "Not pushed (MEM_AUTOPUSH=0)."
  exit 0
fi
if g push --quiet 2>/dev/null; then
  echo "Pushed."
  exit 0
fi
if g pull --rebase --quiet 2>/dev/null; then
  [ ! -f "$MEM/sync-entry-files.sh" ] || bash "$MEM/sync-entry-files.sh" --all-worktrees >/dev/null
  if g push --quiet 2>/dev/null; then
    echo "Pushed (after rebasing onto the other machine's memory)."
    exit 0
  fi
else
  g rebase --abort 2>/dev/null || true
fi
echo "Push failed (offline, or a conflict with another machine). The commit is kept locally;"
echo "run the plugin's memory-sync.sh sync, or resolve in: $MEMTOP"
