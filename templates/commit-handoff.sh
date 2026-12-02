#!/usr/bin/env bash
# Save a revision of the handoff locally, in a synced folder, or in a private Git store.
# Usage: commit-handoff.sh [--base-rev <N>] [--file <draft>] [--branch <name>] ["message"]
set -e
export GIT_TERMINAL_PROMPT=0
CALLER_DIR="${SPM_CALLER_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd -P)}"
MEM="$(cd -- "$(dirname "$0")" && pwd)"
MASTER="$MEM/handoff.md"
PROJREAL="$(cd -- "$MEM/.." && pwd -P)"
MEMREAL="$(cd -P -- "$MEM" && pwd -P)"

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

platform="$(uname -s)"
path_key() {
  local native
  case "$platform" in
    MINGW*|MSYS*|CYGWIN*)
      native="$(cygpath -am "$1")" || return 1
      printf '%s' "$native" | tr '[:upper:]' '[:lower:]' ;;
    Darwin) printf '%s' "$1" | tr '[:upper:]' '[:lower:]' ;;
    *) printf '%s' "$1" ;;
  esac
}
cloud_root="" MEMTOP="" TOPREAL=""
dir="$MEMREAL"
while :; do
  if [ -f "$dir/.workbench-memory.json" ]; then cloud_root="$dir"; break; fi
  parent="$(dirname -- "$dir")"
  [ "$parent" != "$dir" ] || break
  dir="$parent"
done
if [ -z "$cloud_root" ] && MEMTOP="$(git -C "$MEMREAL" rev-parse --show-toplevel 2>/dev/null)"; then
  TOPREAL="$(cd -P -- "$MEMTOP" && pwd -P)" || die "Could not resolve the Git memory store."
  if [ "$(path_key "$TOPREAL")" = "$(path_key "$PROJREAL")" ]; then TOPREAL=""; fi
fi
sync_key="$(path_key "${cloud_root:-${TOPREAL:-$MEMREAL}}")"
mem_key="$(path_key "$MEMREAL")"
outside_store() {
  local key
  key="$(path_key "$1")" || return 1
  case "$key/" in "${sync_key%/}/"*|"${mem_key%/}/"*) return 1 ;; esac
}
physical_dir() {
  local dir="$1" parent leaf
  case "$platform" in MINGW*|MSYS*|CYGWIN*) dir="${dir//\\//}" ;; esac
  if [ -d "$dir" ]; then
    (CDPATH= cd -P -- "$dir" && pwd -P)
  elif [ ! -e "$dir" ] && [ ! -L "${dir%/}" ]; then
    parent="$(dirname -- "$dir")"
    leaf="$(basename -- "$dir")"
    case "$leaf" in .|..|/) return 1 ;; esac
    [ "$parent" != "$dir" ] && parent="$(physical_dir "$parent")" || return 1
    printf '%s/%s\n' "${parent%/}" "$leaf"
  else
    return 1
  fi
}
home_dir="${HOME:-${USERPROFILE:-}}"
claim_base="${SPM_CAS_DIR:-${home_dir:+$home_dir/.cache/shared-project-memory/cas}}"
[ -n "$claim_base" ] && claim_base="$(physical_dir "$claim_base" 2>/dev/null)" && outside_store "$claim_base" \
  || die "Use a local claim directory (SPM_CAS_DIR) outside the memory store."
# shortcut: claims coordinate local writers, use store-side CAS for cross-machine writers.
if command -v sha256sum >/dev/null 2>&1; then
  digest="$(printf '%s' "$mem_key" | sha256sum)"
else
  digest="$(printf '%s' "$mem_key" | shasum -a 256)"
fi
claim_root="$(physical_dir "$claim_base/spm-cas-${digest%% *}" 2>/dev/null)" && outside_store "$claim_root" \
  || die "Use a local claim directory (SPM_CAS_DIR) outside the memory store."
temp_root=""
home_temp="${home_dir:+$home_dir/.cache/shared-project-memory/tmp}"
for dir in "${TMPDIR:-/tmp}" /tmp "${LOCALAPPDATA:+$LOCALAPPDATA/Temp}"; do
  if [ -d "$dir" ] && root="$(physical_dir "$dir" 2>/dev/null)" && outside_store "$root"; then
    temp_root="$root"
    break
  fi
done
if [ -z "$temp_root" ] && [ -n "$home_temp" ] &&
   root="$(physical_dir "$home_temp" 2>/dev/null)" && outside_store "$root"; then
  (umask 077; mkdir -p -- "$root") && temp_root="$root"
fi
[ -n "$temp_root" ] || die "Use a local temporary directory outside the memory store."

snapshot="" candidate="" stage="" owner_file="" owner_dir="" owned_claim="" held_guard=""
remove_claim() {
  if [ -d "$1" ] && [ ! -L "$1" ]; then
    rm -f -- "$1/pid"
    rmdir -- "$1"
  else
    rm -f -- "$1"
  fi
}
release_claim() {
  local releasing="$owned_claim"
  [ -n "$releasing" ] || return 0
  owned_claim=""
  if [ -d "$releasing" ]; then
    mv -- "$releasing" "$owner_file.released"
    remove_claim "$owner_file.released"
  else
    rm -f -- "$releasing"
  fi
}
release_guard() {
  local releasing="$held_guard"
  [ -n "$releasing" ] || return 0
  remove_claim "$releasing/dead"
  held_guard=""
  rmdir -- "$releasing"
}
cleanup() {
  release_claim
  release_guard
  if [ -n "$owner_dir" ]; then
    remove_claim "$owner_dir/rev-$next"
    rmdir -- "$owner_dir"
  fi
  rm -f -- "$snapshot" "$candidate" "$stage" "$owner_file"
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
claim_owner() {
  if [ -L "$claim" ]; then return 0
  elif [ -f "$claim" ]; then cat -- "$claim"
  elif [ -f "$claim/pid" ]; then cat -- "$claim/pid"
  fi 2>/dev/null || true
}
claim_exists() { [ -e "$claim" ] || [ -L "$claim" ]; }
take_guard() {
  mkdir -- "$guard" 2>/dev/null || return 1
  held_guard="$guard"
}
publish_claim() {
  if "${link_command[@]}" "$owner_file" "$claim" 2>/dev/null; then
    owned_claim="$claim"
    return 0
  fi
  if claim_exists; then return 1; fi
  if [ -z "$owner_dir" ]; then
    owner_dir="$(mktemp -d "$claim_root/.owner-dir.XXXXXX")" || die "Could not prepare handoff claim."
    mkdir -- "$owner_dir/rev-$next" &&
      cp -- "$owner_file" "$owner_dir/rev-$next/pid" || die "Could not prepare handoff claim owner."
  fi
  # A directory rename cannot replace another writer's nonempty claim.
  if mv -- "$owner_dir/rev-$next" "$claim_root/" 2>/dev/null; then
    owned_claim="$claim"
    return 0
  fi
  check_base
  claim_exists || die "Could not publish handoff claim."
  return 1
}
wait_for_claim() {
  local owner="$1" pid token deadline=$((SECONDS + 2))
  while claim_exists && [ "$(claim_owner)" = "$owner" ] && [ "$SECONDS" -lt "$deadline" ]; do
    check_base
    sleep 0.05
  done
  check_base
  claim_exists && [ "$(claim_owner)" = "$owner" ] || return 0
  read -r pid token <<< "$owner"
  if [[ ! "$pid" =~ ^[1-9][0-9]*$ || ! "$token" =~ ^[a-zA-Z0-9]*$ ]] || ! kill -0 "$pid" 2>/dev/null; then
    if take_guard; then
      # Another recoverer may already have replaced this claim.
      if claim_exists && [ "$(claim_owner)" = "$owner" ]; then
        mv -- "$claim" "$held_guard/dead" || die "Could not move stale handoff claim."
      fi
      release_guard
      return 0
    fi
    # Give the current recoverer time to replace the stale claim.
    deadline=$((SECONDS + 2))
    while [ -d "$guard" ] && [ "$SECONDS" -lt "$deadline" ]; do
      check_base
      sleep 0.05
    done
    [ -d "$guard" ] || return 0
  fi
  check_base
  die "Handoff revision $next is still being claimed. Keep your draft and retry."
}
(umask 077; mkdir -p -- "$claim_root")
claim="$claim_root/rev-$next"
guard="$claim_root/reap-$next"
owner_file="$(mktemp "$claim_root/.owner.XXXXXX")"
printf '%s %s\n' "$$" "${owner_file##*.}" > "$owner_file"
if command -v link >/dev/null 2>&1; then
  link_command=(link)
else
  link_command=(ln -T --)
fi
while ! publish_claim; do wait_for_claim "$(claim_owner)"; done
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

case "$mem_key" in
  "$(path_key "$PROJREAL/.project-memory")")
    echo "Not linked: the handoff is saved on this machine only. To share it between computers, run the plugin's memory-sync.sh link."
    exit 0 ;;
esac

if [ -n "$cloud_root" ]; then
  echo "Saved in the synced folder ($cloud_root); your cloud drive uploads it. Nothing else to do."
  exit 0
fi
[ -n "$TOPREAL" ] || die "The memory folder is linked but is neither a synced folder nor a git repository. Check it with memory-sync.sh status."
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
