#!/usr/bin/env bash
set -e
HERE="$(cd -- "$(dirname "$0")/.." && pwd -P)"
SYNC="$HERE/scripts/memory-sync.sh"
source "$HERE/tests/fixture.sh"

MAIN="$T/Local project"; A="$T/Worktree A"; B="$T/Worktree B"
repo "$MAIN"
(cd "$MAIN" && bash "$HERE/install.sh" >/dev/null)
MEM="$MAIN/.project-memory"; MASTER="$MEM/handoff.md"
git -C "$MAIN" worktree add -qb branch-a "$A"
git -C "$MAIN" worktree add -qb branch-b "$B"
# Old handoffs without revision metadata still support the no-argument workflow.
printf '## State\n- Done: legacy handoff\n' > "$MASTER"
(cd "$MAIN" && bash "$MEM/commit-handoff.sh" > "$T/save output")
expect "- Rev: 1" "$MASTER"
expect "- Branch: main" "$MASTER"
expect "Not linked" "$T/save output"
cp "$MASTER" "$A/A draft.md"
cp "$MASTER" "$B/B draft.md"
printf '## Next\n- A completed the revision.\n' >> "$A/A draft.md"
printf '## Next\n- B draft retains these changes.\n' >> "$B/B draft.md"
cp "$B/B draft.md" "$T/B snapshot"
(cd "$A" && bash "$MEM/commit-handoff.sh" --file 'A draft.md' 'message in middle' --base-rev 1 >/dev/null)
expect "- Rev: 2" "$MASTER"
expect "- Branch: branch-a" "$MASTER"
expect "A completed the revision." "$B/AGENTS.md"
cp "$MASTER" "$T/master snapshot"
code=0
(cd "$B" && bash "$MEM/commit-handoff.sh" --base-rev 1 --file 'B draft.md' >"$T/conflict output") || code=$?
[ "$code" = 2 ] || fail "stale write exited $code"
[ "$(head -n1 "$T/conflict output")" = 'Conflict: handoff.md is now at rev 2 (you read rev 1).' ] || fail "wrong conflict message"
expect '+- B draft retains these changes.' "$T/conflict output"
expect '-- A completed the revision.' "$T/conflict output"
cmp -s "$MASTER" "$T/master snapshot" && cmp -s "$B/B draft.md" "$T/B snapshot" || fail "conflict changed master or draft"

code=0
(cd "$B" && bash "$MEM/commit-handoff.sh" --base-rev 2 --file 'missing draft.md' >"$T/save output" 2>&1) || code=$?
[ "$code" = 1 ] && cmp -s "$MASTER" "$T/master snapshot" || fail "missing draft was accepted"
(
  cd "$B"
  git checkout -q --detach
  bash "$MEM/commit-handoff.sh" --base-rev 2 --file 'B draft.md' >/dev/null
  expect "- Branch: detached@$(git rev-parse --short HEAD)" "$MASTER"
  SPM_CALLER_ROOT="$A" bash "$MEM/commit-handoff.sh" --base-rev 3 >/dev/null
  expect "- Branch: branch-a" "$MASTER"
  bash "$MEM/commit-handoff.sh" --branch explicit --base-rev 4 >/dev/null
  expect "- Branch: explicit" "$MASTER"
)

reject_secret() {
  local root="$1" file="$2" check_rev="$3" text="$4" code=0
  cp "$file" "$T/master snapshot"
  printf '## State\n- Done: before validation\n%s\n' "$text" > "$T/secret test draft"
  (cd "$root" && bash "$(dirname "$file")/commit-handoff.sh" --base-rev "$check_rev" --file "$T/secret test draft" >"$T/save output" 2>&1) || code=$?
  [ "$code" = 1 ] || fail "invalid draft exited $code in $root"
  expect 'Possible secret in the new memory content.' "$T/save output"
  cmp -s "$file" "$T/master snapshot" || fail "secret changed master in $root"
  if compgen -G "$(dirname "$file")/.handoff.md.tmp.*" >/dev/null; then fail "handoff temp leaked in $root"; fi
}
reject_secret "$MAIN" "$MASTER" 5 'api_key: synthetic-example-only'
reject_secret "$MAIN" "$MASTER" 5 '-----BEGIN PRIVATE KEY-----'

reject_legacy_secret() {
  local file="$1" code=0
  cp "$file" "$T/before direct write"
  printf 'password: synthetic-example-only\n' >> "$file"
  cp "$file" "$T/direct write"
  cp "$MAIN/AGENTS.md" "$T/entry snapshot"
  (cd "$MAIN" && bash "$MEM/commit-handoff.sh" >"$T/save output" 2>&1) || code=$?
  [ "$code" = 1 ] || fail "legacy secret exited $code"
  expect 'A direct write already occurred before this script ran.' "$T/save output"
  cmp -s "$file" "$T/direct write" || fail "legacy refusal rewrote the handoff"
  cmp -s "$MAIN/AGENTS.md" "$T/entry snapshot" || fail "legacy refusal refreshed startup memory"
  cp "$T/before direct write" "$file"
}
reject_legacy_secret "$MASTER"

# Pause the first writer at rename until the other writer reaches the claim.
RACE="$T/Racing project"; SHIMS="$T/Overlap commands"
CAS_HOME="$T/CAS home"
repo "$RACE"
(cd "$RACE" && bash "$HERE/install.sh" >/dev/null)
RACE_MEM="$RACE/.project-memory"
mkdir "$SHIMS" "$CAS_HOME"
mkdir "$T"/{left,right}-{tmp,runtime}
export REAL_MV="$(command -v mv)" REAL_SLEEP="$(command -v sleep)" REAL_GREP="$(command -v grep)"
export REAL_MKDIR="$(command -v mkdir)" REAL_RMDIR="$(command -v rmdir)"
export CAS_GATE="$T/Overlap gate" CHECK_MEM="$RACE_MEM"
cat > "$SHIMS/mv" <<'SH'
#!/usr/bin/env bash
case "$3" in
  */.handoff.md.tmp.*)
    if [ "${CAS_RECOVERER:-}" = left ]; then
      read -r pid token < "$CAS_STALE_CLAIM" &&
        [[ "$pid" =~ ^[1-9][0-9]*$ && "$token" =~ ^[a-zA-Z0-9]+$ && "$token" != stale ]] || exit 98
      printf '%s %s\n' "$pid" "$token" > "$CAS_GATE.owner"
    fi
    deadline=$((SECONDS + 25))
    while [ ! -f "$CAS_GATE" ] && [ "$SECONDS" -lt "$deadline" ]; do
      "$REAL_SLEEP" 0.05
    done
    [ -f "$CAS_GATE" ] || exit 99 ;;
esac
exec "$REAL_MV" "$@"
SH
cat > "$SHIMS/sleep" <<'SH'
#!/usr/bin/env bash
if [ "$1" = 0.05 ] && [ -z "${CAS_RECOVERER:-}" ]; then touch "$CAS_GATE"; fi
exec "$REAL_SLEEP" "$@"
SH
cat > "$SHIMS/grep" <<'SH'
#!/usr/bin/env bash
if [ "$1" = -qiE ] && compgen -G "$CHECK_MEM/.handoff.md.tmp.*" >/dev/null; then
  touch "$CAS_GATE"
fi
exec "$REAL_GREP" "$@"
SH
chmod +x "$SHIMS/"*
PATH="$SHIMS:$PATH" reject_secret "$RACE" "$RACE_MEM/handoff.md" 0 'token: synthetic-example-only'
[ ! -e "$CAS_GATE" ] || fail "memory directory contained an unvalidated temporary file during scanning"
rm "$SHIMS/grep"

race() {
  local base="$1" left_mode="$2" left right left_code=0 right_code=0 winner loser
  rm -f "$CAS_GATE"
  (
    cd "$RACE"
    export PATH="$SHIMS:$PATH" TMPDIR="$T/left-tmp" XDG_RUNTIME_DIR="$T/left-runtime"
    export HOME="$CAS_HOME" SPM_CAS_DIR=
    if [ "$left_mode" = legacy ]; then
      bash "$RACE_MEM/commit-handoff.sh" --base-rev "$base" --branch left
    else
      bash "$RACE_MEM/commit-handoff.sh" --base-rev "$base" --branch left --file "$T/left"
    fi
  ) >"$T/left log" 2>&1 &
  left=$!
  (cd "$RACE" && PATH="$SHIMS:$PATH" TMPDIR="$T/right-tmp" XDG_RUNTIME_DIR="$T/right-runtime" HOME="$CAS_HOME" SPM_CAS_DIR= \
    bash "$RACE_MEM/commit-handoff.sh" --base-rev "$base" --branch right --file "$T/right") >"$T/right log" 2>&1 &
  right=$!
  wait "$left" || left_code=$?
  wait "$right" || right_code=$?
  case "$left_code:$right_code" in
    0:2) winner=left; loser=right ;;
    2:0) winner=right; loser=left ;;
    *) cat "$T/left log" "$T/right log" >&2; fail "concurrent writers exited $left_code and $right_code" ;;
  esac
  [ -f "$CAS_GATE" ] || fail "writers never overlapped at rename"
  expect "Conflict: handoff.md is now at rev $((base + 1)) (you read rev $base)." "$T/$loser log"
  cmp -s "$T/$loser" "$T/$loser snapshot" || fail "losing draft changed"
  cmp -s "$RACE_MEM/handoff.md" <(printf '## State\n- Rev: %s\n- Branch: %s\n- Done: %s contents\n' "$((base + 1))" "$winner" "$winner") || fail "master did not contain exactly the winning draft"
}
for writer in left right; do
  printf '## State\n- Done: %s contents\n' "$writer" > "$T/$writer"
  cp "$T/$writer" "$T/$writer snapshot"
done
race 0 draft
printf '## State\n- Rev: 1\n- Done: left contents\n' > "$RACE_MEM/handoff.md"
race 1 legacy

# Several contenders can see the same stale PID. Only one may remove that claim.
race_dir="$(cd "$RACE_MEM" && pwd -P)"
platform="$(uname -s)"
case "$platform" in MINGW*|MSYS*|CYGWIN*) race_dir="$(display_path "$race_dir")" ;; esac
case "$platform" in
  MINGW*|MSYS*|CYGWIN*|Darwin) race_dir="$(printf '%s' "$race_dir" | tr '[:upper:]' '[:lower:]')" ;;
esac
if command -v sha256sum >/dev/null 2>&1; then
  digest="$(printf '%s' "$race_dir" | sha256sum)"
else
  digest="$(printf '%s' "$race_dir" | shasum -a 256)"
fi
race_claim_base="$CAS_HOME/.cache/shared-project-memory/cas"
race_claim_root="$race_claim_base/spm-cas-${digest%% *}"
race_claim="$race_claim_root/rev-3"
(exit 0) &
dead_pid=$!
wait "$dead_pid"
printf '%s stale\n' "$dead_pid" > "$race_claim"
rm -f "$CAS_GATE"
# Let both contenders reach the reap guard for the stale owner, then delay the
# second guard acquisition until the first writer publishes its replacement.
cat > "$SHIMS/mkdir" <<'SH'
#!/usr/bin/env bash
case "${CAS_RECOVERER:-}:$2" in
  left:*/reap-3) marker="$CAS_GATE.ready" ;;
  right:*/reap-3) touch "$CAS_GATE.ready"; marker="$CAS_GATE.owner" ;;
esac
if [ -n "${marker:-}" ]; then
  deadline=$((SECONDS + 25))
  while [ ! -e "$marker" ] && [ "$SECONDS" -lt "$deadline" ]; do "$REAL_SLEEP" 0.05; done
  [ -e "$marker" ] || exit 97
fi
exec "$REAL_MKDIR" "$@"
SH
cat > "$SHIMS/rmdir" <<'SH'
#!/usr/bin/env bash
case "${CAS_RECOVERER:-}:$2" in
  right:*/reap-3)
    read -r expected < "$CAS_GATE.owner" &&
      read -r actual < "$CAS_STALE_CLAIM" && [ "$actual" = "$expected" ] || exit 96
    touch "$CAS_GATE" ;;
esac
exec "$REAL_RMDIR" "$@"
SH
chmod +x "$SHIMS/mkdir" "$SHIMS/rmdir"
workers=() successes=0 conflicts=0
writers=(left right)
for writer in "${writers[@]}"; do
  printf '## State\n- Done: %s contents\n' "$writer" > "$T/$writer"
  (cd "$RACE" && PATH="$SHIMS:$PATH" CAS_RECOVERER="$writer" CAS_STALE_CLAIM="$race_claim" SPM_CAS_DIR="$race_claim_base" \
    bash "$RACE_MEM/commit-handoff.sh" --base-rev 2 --branch "$writer" --file "$T/$writer") >"$T/$writer recovery" 2>&1 &
  workers+=("$!")
done
for i in "${!writers[@]}"; do
  writer="${writers[i]}"
  code=0
  wait "${workers[i]}" || code=$?
  case "$code" in
    0) successes=$((successes + 1)); winner="$writer" ;;
    2) conflicts=$((conflicts + 1)) ;;
    *) cat "$T/$writer recovery" >&2; fail "stale-claim contender exited $code" ;;
  esac
done
[ "$successes:$conflicts" = 1:1 ] || fail "stale-claim recovery had $successes winners and $conflicts conflicts"
[ -f "$CAS_GATE" ] || fail "delayed recoverer did not leave the replacement claim intact"
[ -z "$(ls -A "$race_claim_root")" ] || fail "recovered claim remained"
cmp -s "$RACE_MEM/handoff.md" <(printf '## State\n- Rev: 3\n- Branch: %s\n- Done: %s contents\n' "$winner" "$winner") || fail "wrong recovered winner"

touch "$race_claim_root/rev-4"
mkdir "$race_claim_root/rev-5"
for base in 3 4; do
  (cd "$RACE" && SPM_CAS_DIR="$race_claim_base" bash "$RACE_MEM/commit-handoff.sh" --base-rev "$base" --file "$T/left" >/dev/null)
  expect "- Rev: $((base + 1))" "$RACE_MEM/handoff.md"
  [ ! -e "$race_claim_root/rev-$((base + 1))" ] || fail "empty claim remained after recovery"
done
[ -z "$(ls -A "$race_claim_root")" ] || fail "recovery files remained"

# Force the initialized-directory fallback and overlap two publishers.
for cmd in ln link; do
  printf '#!/usr/bin/env bash\nexit 1\n' > "$SHIMS/$cmd"
  chmod +x "$SHIMS/$cmd"
done
for writer in left right; do cp "$T/$writer" "$T/$writer snapshot"; done
race 5 draft
[ -z "$(ls -A "$race_claim_root")" ] || fail "fallback claim files remained"
rm -- "$SHIMS/ln" "$SHIMS/link"

# Compare exact codepoint counts when every payload character consumes three UTF-8 bytes.
for n in 200 466 550; do
  printf -v chars '%*s' "$n" ''
  printf '## State\n%s\n' "${chars// /字}" > "$T/Unicode draft"
  (cd "$MAIN" && bash "$MEM/commit-handoff.sh" --file "$T/Unicode draft" >"$T/save output")
  (cd "$MAIN" && bash "$MEM/status.sh" >"$T/status output")
  if [ "$n" = 550 ]; then
    expect 'Warning: handoff.md is 584 chars (recommended limit 500) - consider tightening it and moving detail to archive/.' "$T/save output"
    expect '>   handoff.md is 584 chars (limit 500) - tighten it and move finished-event detail to archive/.' "$T/status output"
  else
    ! grep -qF 'chars (' "$T/save output" "$T/status output" || fail "unexpected size warning for $n Chinese letters"
  fi
done
touch "$MEM/.handoff.md.tmp.recovery"
(cd "$MAIN" && bash "$MEM/status.sh" >"$T/status output")
! grep -qF 'sync-conflict copy' "$T/status output" || fail "temp reported as conflict"
for variant in 'handoff conflict.md' 'handoff Conflict.md' 'handoff-other.md'; do
  touch "$MEM/$variant"
  (cd "$MAIN" && bash "$MEM/status.sh" >"$T/status output")
  expect "Memory sync-conflict copy found: $variant" "$T/status output"
  rm -- "$MEM/$variant"
done
rm "$MEM/.handoff.md.tmp.recovery"

CLOUD="$T/Cloud folder"
mkdir -p "$CLOUD/tmp"
(cd "$MAIN" && bash "$SYNC" link "$CLOUD" >/dev/null)
CLOUD_ALIAS="$T/Cloud alias"
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) MSYS2_ARG_CONV_EXCL='*' cmd /c mklink /J "$(cygpath -aw "$CLOUD_ALIAS")" "$(cygpath -aw "$CLOUD")" >/dev/null ;;
  *) ln -s "$CLOUD" "$CLOUD_ALIAS" ;;
esac
export REAL_MKTEMP="$(command -v mktemp)" MKTEMP_LOG="$T/mktemp log"
cat > "$SHIMS/mktemp" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MKTEMP_LOG"
exec "$REAL_MKTEMP" "$@"
SH
chmod +x "$SHIMS/mktemp"
PATH="$SHIMS:$PATH" TMPDIR="$CLOUD/tmp" reject_secret "$A" "$MASTER" 8 '++password=synthetic-example-only'
reject_legacy_secret "$MASTER"
printf '## State\n- Done: cloud save\n' > "$T/cloud draft"
(cd "$A" && PATH="$SHIMS:$PATH" TMPDIR="$CLOUD_ALIAS/tmp" \
  bash "$MEM/commit-handoff.sh" --base-rev 8 --file "$T/cloud draft" >"$T/save output")
expect 'Saved in the synced folder' "$T/save output"
expect 'cloud save' "$CLOUD/local/Local_project/handoff.md"
if grep -qF -e "$CLOUD/tmp/" -e "$CLOUD_ALIAS/tmp/" "$MKTEMP_LOG" || [ -n "$(ls -A "$CLOUD/tmp")" ]; then
  fail "temporary files entered the cloud store's tmp directory"
fi
: > "$MKTEMP_LOG"
for claim_base in "$CLOUD/tmp" "$CLOUD_ALIAS/new/nested/cas"; do
  code=0
  (cd "$A" && PATH="$SHIMS:$PATH" SPM_CAS_DIR="$claim_base" \
    bash "$MEM/commit-handoff.sh" --base-rev 9 --file "$T/cloud draft" >"$T/save output" 2>&1) || code=$?
  [ "$code" = 1 ] && [ ! -s "$MKTEMP_LOG" ] || fail "unsafe claim base was used: $claim_base"
  expect 'SPM_CAS_DIR) outside the memory store' "$T/save output"
done
[ ! -e "$CLOUD/new" ] || fail "unsafe claim path was created through an alias"
expect '- Rev: 9' "$MASTER"
rm -- "$CLOUD_ALIAS"

# Git store using a local bare repository for all fetches and pushes.
BARE="$T/Bare memory.git"; STORE="$T/Memory clone A"; STORE_B="$T/Memory clone B"
GA="$T/Git project A"; GB="$T/Git project B"
git init -q --bare "$BARE"
git clone -q "$BARE" "$STORE" 2>/dev/null
repo "$GA"
git -C "$GA" remote add origin https://github.com/org/git-project.git
(cd "$GA" && bash "$HERE/install.sh" >/dev/null && bash "$SYNC" link "$STORE" >/dev/null)
GM="$GA/.project-memory"; GM_B="$GB/.project-memory"
mkdir "$STORE/tmp"
PATH="$SHIMS:$PATH" TMPDIR="$STORE/tmp" reject_secret "$GA" "$GM/handoff.md" 0 'token: synthetic-example-only'
if grep -qF "$STORE/tmp/" "$MKTEMP_LOG" || [ -n "$(ls -A "$STORE/tmp")" ]; then
  fail "temporary files entered the private Git store"
fi
[ -z "$(git -C "$STORE" status --porcelain)" ] || fail "secret altered the store"

save() {
  local root="$1" text="$2"
  printf '## State\n- Done: %s\n' "$text" > "$T/Git draft"
  (cd "$root" && bash .project-memory/commit-handoff.sh --file "$T/Git draft" >"$T/save output")
}
status() { (cd "$1" && bash .project-memory/status.sh >"$T/status output"); }

MEM_AUTOPUSH=0 save "$GA" 'pending commit'
expect 'Not pushed (MEM_AUTOPUSH=0).' "$T/save output"
MEM_AUTOPUSH=0 status "$GA"
MEM_AUTOSYNC=0 status "$GA"
[ "$(git -C "$STORE" rev-list --count '@{u}..HEAD')" = 1 ] || fail "autopush disable flags ignored"
cat > "$T/stalled-ssh" <<'SH'
#!/usr/bin/env bash
printf 'called\n' >> "$SSH_LOG"
exec sleep 30
SH
chmod +x "$T/stalled-ssh"
git -C "$STORE" remote set-url origin 'ssh://git@127.0.0.1/stalled'
TIMED="$T/Timed commands"
mkdir "$TIMED"
export REAL_TIMEOUT="$(command -v timeout)" TIMEOUT_LOG="$T/timeout log"
cat > "$TIMED/timeout" <<'SH'
#!/usr/bin/env bash
code=0
"$REAL_TIMEOUT" "$@" || code=$?
printf '%s %s\n' "$code" "$SECONDS" >> "$TIMEOUT_LOG"
exit "$code"
SH
chmod +x "$TIMED/timeout"
PATH="$TIMED:$PATH" SSH_LOG="$T/ssh log" GIT_SSH_VARIANT=ssh GIT_SSH_COMMAND="'$T/stalled-ssh'" SPM_NET_TIMEOUT=1 status "$GA"
read -r code elapsed < "$TIMEOUT_LOG"
[ "$code" -ne 0 ] && [ "$elapsed" -lt 8 ] || fail "stalled SSH fetch exited $code after $elapsed seconds"
[ "$(cat "$T/ssh log")" = called ] || fail "status retried the stalled transport"
expect '## INDEX.md' "$T/status output"
expect '## handoff.md' "$T/status output"
expect 'pending commit' "$T/status output"

NO_TIMEOUT="$T/Commands without timeout"
mkdir "$NO_TIMEOUT"
for cmd in awk bash cat cygpath dirname git grep sleep tr uname wc; do
  command_path="$(command -v "$cmd")" || continue
  printf '#!/bin/bash\nexec "%s" "$@"\n' "$command_path" > "$NO_TIMEOUT/$cmd"
  chmod +x "$NO_TIMEOUT/$cmd"
done
started=$SECONDS
PATH="$NO_TIMEOUT" SSH_LOG="$T/no timeout ssh log" GIT_SSH_VARIANT=ssh GIT_SSH_COMMAND="'$T/stalled-ssh'" status "$GA"
[ ! -e "$T/no timeout ssh log" ] || fail "status contacted SSH without a timeout"
[ "$((SECONDS - started))" -lt 25 ] || fail "status took $((SECONDS - started)) seconds without a timeout"
expect '> Memory auto-sync skipped (no timeout command available). Showing local memory.' "$T/status output"
memory_output="$(printf '## INDEX.md\n'; cat "$GM/INDEX.md"; printf '\n## handoff.md\n'; cat "$GM/handoff.md")"
[[ "$(cat "$T/status output")" == *"$memory_output"* ]] || fail "status did not print complete local memory"
cat > "$NO_TIMEOUT/gtimeout" <<'SH'
#!/bin/bash
printf '%s\n' "$*" > "$TIMEOUT_LOG"
exit 124
SH
chmod +x "$NO_TIMEOUT/gtimeout"
PATH="$NO_TIMEOUT" SSH_LOG="$T/gtimeout ssh log" TIMEOUT_LOG="$T/gtimeout log" \
  GIT_SSH_VARIANT=ssh GIT_SSH_COMMAND="'$T/stalled-ssh'" SPM_NET_TIMEOUT=1 status "$GA"
expect '-k 1 1 git' "$T/gtimeout log"
expect 'fetch --quiet' "$T/gtimeout log"
[ ! -e "$T/gtimeout ssh log" ] || fail "status bypassed gtimeout"

git -C "$STORE" remote set-url origin "$T/Missing origin.git"
status "$GA"
expect '> 1 pending commit(s) not pushed (offline/conflict); run memory-sync.sh sync.' "$T/status output"
expect '## INDEX.md' "$T/status output"
expect 'pending commit' "$T/status output"
git -C "$STORE" remote set-url origin "$BARE"
status "$GA"
expect '> Auto-pushed 1 pending memory commit(s).' "$T/status output"
[ "$(git -C "$STORE" rev-list --count '@{u}..HEAD')" = 0 ] || fail "pending commit was not pushed"

git clone -q "$BARE" "$STORE_B"
repo "$GB"
git -C "$GB" remote add origin https://github.com/org/git-project.git
(cd "$GB" && bash "$SYNC" link "$STORE_B" >/dev/null)
save "$GB" 'remote advancement'
status "$GA"
expect 'Auto-synced: fast-forwarded 1 commit(s).' "$T/status output"
expect 'remote advancement' "$T/status output"

save "$GB" 'B wrote competing change'
save "$GA" 'A wrote competing change'
expect 'Push failed (offline, or a conflict with another machine).' "$T/save output"
expect 'A wrote competing change' "$GM/handoff.md"
expect 'B wrote competing change' "$GM_B/handoff.md"
! git -C "$STORE" rev-parse -q --verify REBASE_HEAD || fail "REBASE_HEAD retained"
[ ! -d "$STORE/.git/rebase-merge" ] && [ ! -d "$STORE/.git/rebase-apply" ] || fail "rebase still in progress"
before="$(git -C "$STORE" rev-parse HEAD)"
status "$GA"
expect 'diverged (ahead=1, behind=1)' "$T/status output"
expect 'A wrote competing change' "$T/status output"
[ "$before" = "$(git -C "$STORE" rev-parse HEAD)" ] || fail "status altered a diverged store"
echo "handoff-cas: all checks passed"
