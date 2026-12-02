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
require_secret_free() {
  local result=0
  has_secret || result=$?
  case "$result" in
    0) die "$1" ;;
    1) return 0 ;;
    *) die "Could not scan the handoff for secrets." ;;
  esac
}
added_lines() {
  awk '/^diff --git / { hunk=0 } /^@@ / { hunk=1 } hunk && /^\+/ {print substr($0, 2)}'
}
char_count() { LC_ALL=C tr -d '\200-\277' < "$1" | wc -c | tr -d '[:space:]'; }

path_key() {
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*|Darwin) printf '%s' "$1" | tr '[:upper:]' '[:lower:]' ;; *) printf '%s' "$1" ;; esac
}
temp_root="$(cd -- "${TMPDIR:-/tmp}" && pwd -P)"
runtime_root="$(cd -- "${XDG_RUNTIME_DIR:-$temp_root}" && pwd -P)"
for dir in "$temp_root" "$runtime_root"; do
  case "$(path_key "$dir")/" in "$(path_key "$MEMREAL")/"*) die "Use a local temporary directory outside the memory store." ;; esac
done
snapshot="" candidate="" stage="" claim="" owned_claim="" recovery=""
release_claim() {
  if [ -n "$owned_claim" ]; then
    rm -f -- "$owned_claim/pid"
    rmdir -- "$owned_claim"
    owned_claim=""
  fi
}
release_recovery() {
  if [ -n "$recovery" ]; then
    if [ -d "$recovery/dead" ]; then
      rm -f -- "$recovery/dead/pid"
      rmdir -- "$recovery/dead"
    fi
    rmdir -- "$recovery"
    recovery=""
  fi
}
cleanup() {
  rm -f -- "$snapshot" "$candidate" "$stage"
  release_claim
  release_recovery
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
snapshot="$(mktemp "$temp_root/spm-handoff.XXXXXX")"
candidate="$(mktemp "$temp_root/spm-candidate.XXXXXX")"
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
' "${draft:-$snapshot}" > "$candidate"

if [ -z "$draft" ]; then
  require_secret_free "Possible secret in handoff.md. A direct write already occurred before this script ran. Save, entry refresh and push stopped. Remove the secret and use --file." < "$candidate"
else
  changes="$(diff -au -- "$snapshot" "$candidate")" || [ "$?" = 1 ] || die "Could not compare the handoff draft."
  additions="$(added_lines <<< "$changes")"
  require_secret_free "Possible secret in the new memory content. Remove it, then run this again." <<< "$additions"
fi

check_base() {
  current="$(rev "$MASTER")"
  [ "$base" = "$current" ] || conflict "$current"
}
wait_for_claim() {
  local deadline=$((SECONDS + 2))
  while [ "$SECONDS" -lt "$deadline" ] && [ -d "$claim" ]; do
    check_base
    sleep 0.05
  done
  check_base
}
# shortcut: claims are local to this runtime directory, use store-side CAS for cross-machine writers.
if command -v sha256sum >/dev/null 2>&1; then
  digest="$(path_key "$MEMREAL" | sha256sum)"
else
  digest="$(path_key "$MEMREAL" | shasum -a 256)"
fi
claim_root="$runtime_root/spm-cas-${digest%% *}"
(umask 077; mkdir -p -- "$claim_root")
claim="$claim_root/rev-$next"
if ! mkdir -- "$claim" 2>/dev/null; then
  initial_owner="$(cat -- "$claim/pid" 2>/dev/null || true)"
  wait_for_claim
  owner="$(cat -- "$claim/pid" 2>/dev/null || true)"
  read -r pid token <<< "$owner"
  if [[ "$pid" =~ ^[1-9][0-9]*$ && "$token" =~ ^[a-zA-Z0-9]*$ ]] && ! kill -0 "$pid" 2>/dev/null; then
    # Serialize recovery for this particular owner and recheck after winning it.
    guard="$claim_root/reap-$next-$pid-$token"
    if mkdir -- "$guard" 2>/dev/null; then
      recovery="$guard"
      if [ "$(cat -- "$claim/pid" 2>/dev/null)" = "$owner" ]; then
        mv -- "$claim" "$recovery/dead"
      fi
      release_recovery
    fi
  fi
  if ! mkdir -- "$claim" 2>/dev/null; then
    if [ -n "${guard:-}" ] || [ -z "$owner" ] || [ "$owner" != "$initial_owner" ]; then
      # Another contender may be installing the recovered revision.
      wait_for_claim
    fi
    check_base
    die "Handoff revision $next is still being claimed. Keep your draft and retry."
  fi
fi
owned_claim="$claim"
printf '%s %s\n' "$$" "${candidate##*.}" > "$owned_claim/pid"
check_base
stage="$(mktemp "$MEM/.handoff.md.tmp.XXXXXX")"
cat -- "$candidate" > "$stage"
mv -f -- "$stage" "$MASTER"
release_claim
size="$(char_count "$candidate")"
if [ "$size" -gt 500 ]; then
  printf 'Warning: handoff.md is %s chars (recommended limit 500) - consider tightening it and moving detail to archive/.\n' "$size"
fi
[ ! -f "$MEM/sync-entry-files.sh" ] || bash "$MEM/sync-entry-files.sh" --all-worktrees >/dev/null

case "$(path_key "$MEMREAL")" in
  "$(path_key "$PROJREAL/.project-memory")")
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
if [ -z "$MEMTOP" ] || [ "$(path_key "$(cd -- "$MEMTOP" && pwd -P)")" = "$(path_key "$PROJREAL")" ]; then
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
if g pull --rebase --autostash --quiet 2>/dev/null; then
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
