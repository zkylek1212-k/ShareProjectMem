#!/usr/bin/env bash
set -e
HERE="$(cd -- "$(dirname "$0")/.." && pwd -P)"
SYNC="$HERE/scripts/memory-sync.sh"
START="$HERE/scripts/session-start.sh"
source "$HERE/tests/fixture.sh"

MAIN="$T/Main repo"; LINK="$T/Linked checkout"; NONE="$T/No checkout"
STORE="$T/Folder store"
mkdir -p "$STORE"
repo "$MAIN"
(
  cd "$MAIN"
  printf 'project file\n' > tracked.txt
  git add tracked.txt
  git commit -qm tracked
  # Upgrade the old per-clone installation without removing its files.
  git config core.hooksPath .githooks
  mkdir .githooks
  make_hook .githooks/pre-commit
  make_hook .githooks/commit-msg
  cp .githooks/pre-commit "$T/legacy hook"
  make_hook .git/hooks/pre-commit
  bash "$HERE/install.sh" >/dev/null
  [ -f .githooks/pre-commit ] || fail "legacy hook removed"
  [ "$(git config --local --get spm.chainedHooksPath)" = .githooks ] || fail "legacy hooksPath not chained"
  [ -x .git/hooks/pre-commit ] && [ -x .git/hooks/post-checkout ] || fail "common hooks missing"
  [ -f .git/hooks/pre-commit.pre-spm ] || fail "existing common hook was lost"
  printf '## State\n- Rev: 1\n- Branch: main\n- Done: main memory fixture\n' > .project-memory/handoff.md
  rm AGENTS.md
  git worktree add -qb linked "$LINK"
  [ ! -e AGENTS.md ] || fail "main checkout entry unexpectedly regenerated"
  ! grep -qF 'AUTO-MEMORY' .project-memory/entry/AGENTS.md || fail "template includes generated memory"
  cmp -s .githooks/pre-commit "$T/legacy hook" || fail "legacy hook changed"
  for hook in pre-commit commit-msg; do
    code=0
    ORIGINAL_EXIT=42 ".git/hooks/$hook" "$hook ran" || code=$?
    [ "$code" = 42 ] || fail "legacy $hook exited $code"
    expect "$hook ran" "$ORIGINAL_LOG"
  done
  git commit -q --allow-empty -m legacy-chains
  expect 'COMMIT_EDITMSG' "$ORIGINAL_LOG"
)
MAIN_MEM="$(display_path "$MAIN/.project-memory")"
for f in AGENTS.md .agents/rules/shared-memory.md .claude/rules/shared-memory.md; do
  expect "$MAIN_MEM" "$LINK/$f"
  expect "main memory fixture" "$LINK/$f"
  expect "Branch notice: handoff describes branch 'main', current worktree is on 'linked'." "$LINK/$f"
done
for p in /.project-memory /AGENTS.md /.agents/rules/shared-memory.md /.claude/rules/shared-memory.md; do
  grep -qxF "$p" "$MAIN/.git/info/exclude" || fail "missing exclude $p"
done
[ ! -e "$LINK/.project-memory" ] || fail "linked checkout has a memory link"
(
  cd "$LINK"
  out="$(bash "$START")"
  [[ "$out" == *"Memory root: $MAIN_MEM"* && "$out" == *"Worktree: $(display_path "$LINK")"* && "$out" == *"main memory fixture"* ]] || fail "linked session-start: $out"
  rm AGENTS.md
  git checkout -- tracked.txt
  [ ! -e AGENTS.md ] || fail "file checkout unexpectedly writes AGENTS.md"
  git checkout -qb linked-next
  expect "current worktree is on 'linked-next'" AGENTS.md
  git checkout -q --detach
  head="$(git rev-parse --short HEAD)"
  expect "current worktree is on 'detached@$head'" AGENTS.md
  mkdir .project-memory
  cp "$MAIN/.project-memory/handoff.md" .project-memory/
  git add -f .project-memory/handoff.md
  if git commit -qm forbidden >"$T/hook log" 2>&1; then fail "linked worktree committed memory"; fi
  expect "Project memory must not be committed" "$T/hook log"
  git reset -q HEAD -- .project-memory
  rm .project-memory/handoff.md
  rmdir .project-memory
)
git -C "$MAIN" worktree add -qb no-checkout --no-checkout "$NONE"
[ ! -e "$NONE/AGENTS.md" ] || fail "no-checkout created AGENTS.md before startup"
(cd "$NONE" && bash "$START" > "$T/session output")
expect "main memory fixture" "$T/session output"
for ((attempt=0; attempt<60; attempt++)); do
  [ ! -f "$NONE/.claude/rules/shared-memory.md" ] || break
  sleep 1
done
expect "main memory fixture" "$NONE/.agents/rules/shared-memory.md"
expect "main memory fixture" "$NONE/.claude/rules/shared-memory.md"
[ ! -e "$NONE/.project-memory" ] || fail "no-checkout has a memory link"

# Gitea, lookalike hosts and shorthand origins all fall back to the main folder.
for origin in 'https://gitea.example/app' 'https://gitea.example/org/app.git' \
              'git@gitea.example:org/app.git' 'ssh://git@gitea.example/org/app.git' \
              'https://github.com.example/org/app.git' 'org/app'; do
  git -C "$MAIN" config remote.origin.url "$origin"
  (cd "$LINK" && bash "$SYNC" status > "$T/status output")
  expect "Project key: local/Main_repo" "$T/status output"
done
git -C "$MAIN" config --unset remote.origin.url
(cd "$MAIN" && bash "$SYNC" status > "$T/status output")
expect "Project key: local/Main_repo" "$T/status output"
git -C "$MAIN" config remote.origin.url https://gitea.example/org/app.git
(cd "$LINK" && bash "$SYNC" link "$STORE" > "$T/link output")
expect "Linked (main worktree):" "$T/link output"
expect "local/Main_repo" "$T/link output"
[ -L "$MAIN/.project-memory" ] && [ ! -e "$LINK/.project-memory" ] || fail "unexpected link locations"
git -C "$MAIN" config remote.origin.url ssh://git@gitea.example/org/app.git
(cd "$LINK" && bash "$SYNC" link > "$T/link output")
expect "local/Main_repo" "$T/link output"
(cd "$LINK" && bash "$SYNC" sync > "$T/sync output")
expect "Folder store" "$T/sync output"
git -C "$MAIN" worktree remove "$LINK"
expect "main memory fixture" "$STORE/local/Main_repo/handoff.md"
# Check the physical path immediately before directly deleting the disposable fixture.
[ "$(cd "$NONE" && pwd -P)" = "$T/No checkout" ] || fail "wrong direct-deletion target"
rm -rf -- "$NONE"
expect "main memory fixture" "$MAIN/.project-memory/handoff.md"

# Use a fresh main checkout for a GitHub key and seed it by linking from its worktree.
GH="$T/GitHub repo"; GH_LINK="$T/GitHub worktree"
repo "$GH"
git -C "$GH" worktree add -qb branch "$GH_LINK"
(cd "$GH_LINK" && bash "$HERE/install.sh" >/dev/null)
[ -f "$GH/.project-memory/handoff.md" ] && [ ! -e "$GH_LINK/.project-memory" ] || fail "linked init created wrong memory"
[ ! -e "$GH/.git/hooks/commit-msg" ] || fail "plain install added unused dispatchers"
for origin in 'https://github.com/org/app.git' 'git@github.com:org/app.git' 'ssh://git@github.com/org/app.git'; do
  git -C "$GH" config remote.origin.url "$origin"
  for root in "$GH" "$GH_LINK"; do
    (cd "$root" && bash "$SYNC" status > "$T/status output")
    expect "Project key: org/app" "$T/status output"
  done
done
(cd "$GH_LINK" && bash "$SYNC" link "$STORE" > "$T/link output")
expect "Linked (main worktree):" "$T/link output"
[ -f "$STORE/org/app/handoff.md" ] || fail "GitHub origin used the wrong store key"
(cd "$GH_LINK" && bash "$SYNC" status > "$T/status output")
expect "Main root: $GH" "$T/status output"
expect "Worktree: $GH_LINK" "$T/status output"
expect "Memory state: linked" "$T/status output"
git -C "$GH" config remote.origin.url https://github.com/org/app.git
(cd "$GH" && bash "$SYNC" link > "$T/link output")
expect "Already linked:" "$T/link output"

# Relative hooks dispatch from a newly created checkout without rewriting originals.
CUSTOM="$T/Custom hooks repo"
repo "$CUSTOM"
(
  cd "$CUSTOM"
  mkdir -p 'custom hooks' .agents/rules
  printf 'team AGENTS\n' > AGENTS.md
  printf 'team rule\n' > .agents/rules/shared-memory.md
  printf 'team Claude instructions\n' > CLAUDE.md
  cat > 'custom hooks/pre-commit' <<'HOOK'
#!/usr/bin/env bash
printf 'tracked pre-commit %s\n' "$*" >> "$TRACKED_LOG"
exit "${TRACKED_EXIT:-0}"
HOOK
  chmod +x 'custom hooks/pre-commit'
  export TRACKED_LOG="$T/tracked ran"
  make_hook 'custom hooks/post-checkout'
  make_hook 'custom hooks/commit-msg'
  for hook in pre-commit post-checkout commit-msg; do cp "custom hooks/$hook" "$T/custom $hook"; done
  git add AGENTS.md .agents/rules/shared-memory.md CLAUDE.md 'custom hooks/pre-commit'
  git commit -qm custom
  git config core.hooksPath 'custom hooks'
  bash "$HERE/install.sh" >"$T/install output" 2>"$T/install errors"
  expect 'Chain the ShareProjectMem hook manually' "$T/install errors"
  expect 'custom hooks/pre-commit left in place' "$T/install errors"
  [ "$(grep -cF 'custom hooks/pre-commit left in place' "$T/install errors")" = 1 ] || fail "manual guidance repeated"
  expect "Tracked CLAUDE.md" "$T/install errors"
  [ "$(git config spm.chainedHooksPath)" = 'custom hooks' ] || fail "custom path lost"
  [ "$(cd "$(git config core.hooksPath)" && pwd -P)" = "$CUSTOM/.git/hooks" ] || fail "missing common dispatcher"
  for hook in pre-commit post-checkout commit-msg; do
    [ ! -e "custom hooks/$hook.pre-spm" ] || fail "rewrote original $hook"
    cmp -s "custom hooks/$hook" "$T/custom $hook" || fail "original $hook changed"
  done
  CUSTOM_WT="$T/New custom worktree"
  git worktree add -qb custom-wt "$CUSTOM_WT"
  grep -Eq '^[0-9a-f]+ [0-9a-f]+ 1$' "$ORIGINAL_LOG" || fail "custom checkout did not chain original"
  expect 'AUTO-MEMORY' "$CUSTOM_WT/.claude/rules/shared-memory.md"
  make_hook 'custom hooks/prepare-commit-msg'
  code=0
  ORIGINAL_EXIT=42 git -C "$CUSTOM_WT" hook run prepare-commit-msg -- 'late chained hook' || code=$?
  [ "$code" = 42 ] || fail "late chained hook returned $code"
  expect 'late chained hook' "$ORIGINAL_LOG"
  rm -- 'custom hooks/prepare-commit-msg'
  (
    cd "$CUSTOM_WT"
    bash "$HERE/install.sh" >"$T/install output" 2>"$T/install errors"
    [ ! -s "$T/install errors" ] || fail "manual guidance repeated from linked install"
    [ -z "$(git status --porcelain)" ] || fail "custom linked checkout is dirty"
    code=0
    TRACKED_EXIT=42 "$CUSTOM/.git/hooks/pre-commit" 'linked pre-commit' || code=$?
    [ "$code" = 42 ] || fail "custom linked pre-commit exited $code"
    expect 'tracked pre-commit linked pre-commit' "$TRACKED_LOG"
    git commit -q --allow-empty -m relative-chains
    expect 'COMMIT_EDITMSG' "$ORIGINAL_LOG"
    mkdir .project-memory
    printf 'blocked\n' > .project-memory/forced.txt
    git add -f .project-memory/forced.txt
    "$CUSTOM/.git/hooks/pre-commit" 'staged memory is for the manual hook' || fail "SPM ran after the tracked hook"
    expect 'tracked pre-commit staged memory is for the manual hook' "$TRACKED_LOG"
    git reset -q HEAD -- .project-memory
    git checkout -qb custom-deleted
    git rm -q 'custom hooks/pre-commit'
    git -c core.hooksPath="$T/no hooks" commit -qm 'delete tracked hook'
    [ -x "$CUSTOM/custom hooks/pre-commit" ] && [ ! -e 'custom hooks/pre-commit' ] || fail "missing deleted-hook setup"
    : > "$TRACKED_LOG"
    TRACKED_EXIT=42 git commit -q --allow-empty -m 'no main fallback'
    [ ! -s "$TRACKED_LOG" ] || fail "ran the deleted tracked hook from main"
    git add -f .project-memory/forced.txt
    if TRACKED_EXIT=42 git commit -qm forbidden >"$T/hook log" 2>&1; then fail "relative dispatcher allowed memory"; fi
    expect 'Project memory must not be committed' "$T/hook log"
    [ ! -s "$TRACKED_LOG" ] || fail "ran the deleted tracked hook before checking staged memory"
    git reset -q HEAD -- .project-memory
  )
  [ -z "$(git status --porcelain)" ] || fail "custom test worktree is dirty"
)

# The global original stays untouched across migration and is resolved anew on hook invocation.
GLOBAL="$T/Global hooks"; OTHER="$T/Other global hooks"; GLOBAL_REPO="$T/Global hooks repo"
mkdir "$GLOBAL" "$OTHER"
make_hook "$GLOBAL/pre-commit"
make_hook "$OTHER/post-checkout"
repo "$GLOBAL_REPO"
git -C "$T" config --global core.hooksPath "$(display_path "$GLOBAL")"
(
  cd "$GLOBAL_REPO"
  git config --local core.hooksPath .githooks
  bash "$HERE/install.sh" >/dev/null
  [ "$(cd "$(git config --local --get core.hooksPath)" && pwd -P)" = "$GLOBAL_REPO/.git/hooks" ] || fail "global migration did not select common hooks"
  [ ! -e "$GLOBAL/commit-msg" ] || fail "commit-msg existed before the late-hook test"
  cat > "$GLOBAL/commit-msg" <<'HOOK'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$ORIGINAL_LOG"
exit 42
HOOK
  chmod +x "$GLOBAL/commit-msg"
  before="$(git rev-parse HEAD)"
  if git commit -q --allow-empty -m late-hook; then fail "late global commit-msg did not block the commit"; fi
  [ "$(git rev-parse HEAD)" = "$before" ] || fail "late global commit-msg allowed a new commit"
  expect 'COMMIT_EDITMSG' "$ORIGINAL_LOG"
  code=0
  git hook run commit-msg -- 'late global commit-msg' || code=$?
  [ "$code" = 42 ] || fail "late global commit-msg returned $code"
  expect 'late global commit-msg' "$ORIGINAL_LOG"
  make_hook "$GLOBAL/commit-msg"
  export ORIGINAL_EXIT=42
  if git commit -q --allow-empty -m blocked; then fail "global pre-commit exit was ignored"; fi
  code=0
  .git/hooks/commit-msg 'global commit-msg' || code=$?
  [ "$code" = 42 ] || fail "global commit-msg exited $code"
  expect 'global commit-msg' "$ORIGINAL_LOG"
  unset ORIGINAL_EXIT
  git commit -q --allow-empty -m global-chains
  expect 'COMMIT_EDITMSG' "$ORIGINAL_LOG"
  [ ! -e "$GLOBAL/pre-commit.pre-spm" ] || fail "global hook was moved"
  git config --global core.hooksPath "$(display_path "$OTHER")"
  git worktree add -qb global-wt "$T/Global worktree"
  grep -Eq '^[0-9a-f]+ [0-9a-f]+ 1$' "$T/original ran" || fail "global checkout original did not receive Git args"
  expect "AUTO-MEMORY" "$T/Global worktree/AGENTS.md"
)
git config --global --unset core.hooksPath

# A tracked relative hooks path overrides the global hooks path.
RELATIVE="$T/Relative override repo"; RELATIVE_GLOBAL="$T/Relative override global hooks"
mkdir "$RELATIVE_GLOBAL"
make_hook "$RELATIVE_GLOBAL/commit-msg"
repo "$RELATIVE"
(
  cd "$RELATIVE"
  mkdir .githooks
  printf '#!/usr/bin/env bash\nexit 0\n' > .githooks/pre-commit
  chmod +x .githooks/pre-commit
  git add .githooks/pre-commit
  git commit -qm 'track relative hook'
  git config --local core.hooksPath .githooks
  git config --global core.hooksPath "$(display_path "$RELATIVE_GLOBAL")"
  bash "$HERE/install.sh" >/dev/null
  ORIGINAL_LOG="$T/unexpected global commit-msg" ORIGINAL_EXIT=42 \
    git commit -q --allow-empty -m relative-overrides-global || fail "relative hooks ran the global commit-msg"
  [ ! -e "$T/unexpected global commit-msg" ] || fail "relative hooks invoked the global commit-msg"
)
git config --global --unset core.hooksPath

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)
    ABS="$T/Absolute repo"
    repo "$ABS"
    (
      cd "$ABS"
      mkdir HookDir
      make_hook HookDir/pre-commit
      make_hook HookDir/post-checkout
      git add HookDir/pre-commit
      git commit -qm absolute
      configured="$(display_path "$ABS/hookdir")"
      git config core.hooksPath "$configured"
      bash "$HERE/install.sh" >"$T/install output" 2>"$T/install errors"
      expect 'Tracked hook' "$T/install errors"
      [ "$(git config core.hooksPath)" = "$configured" ] || fail "absolute hooksPath changed"
      [ ! -e HookDir/pre-commit.pre-spm ] && git diff --exit-code HEAD -- HookDir/pre-commit || fail "absolute tracked hook was modified"
      expect '/HookDir/post-checkout' .git/info/exclude
      expect '/HookDir/post-checkout.pre-spm' .git/info/exclude
      cmp -s HookDir/post-checkout.pre-spm HookDir/pre-commit || fail "absolute hook backup was modified"
      code=0
      ORIGINAL_EXIT=42 HookDir/post-checkout old new 1 || code=$?
      [ "$code" = 42 ] || fail "absolute custom post-checkout exited $code"
      expect 'old new 1' "$ORIGINAL_LOG"
      git add CLAUDE.md && git commit -qm claude
      [ -z "$(git status --porcelain)" ] || fail "absolute hook path became dirty"
    )
    ;;
esac

CASED="$T/CaseRepo"; CASED_LINK="$T/caserepo"
repo "$CASED"
if [ ! -e "$CASED_LINK" ]; then
  (cd "$CASED" && bash "$HERE/install.sh" >/dev/null)
  git -C "$CASED" worktree add -qb case-wt "$CASED_LINK"
  (cd "$CASED_LINK" && bash "$START" > "$T/status output")
  expect "Worktree: $CASED_LINK" "$T/status output"
  expect "Memory root: \`$CASED/.project-memory\`" "$CASED_LINK/AGENTS.md"
fi

# Exercise upgrades using the exact stock v1.4.0 files, plus independent custom bodies.
OLD="$T/Old defaults"; OLD_PLUGIN="$T/Old plugin"; OLD_STORE="$T/Old store"
mkdir "$OLD_PLUGIN" "$OLD_STORE"
git -C "$HERE" archive ae06253 | tar -xf - -C "$OLD_PLUGIN"
repo "$OLD"
(
  cd "$OLD"
  bash "$OLD_PLUGIN/install.sh" >/dev/null
  mkdir -p .project-memory/entry
  cp "$OLD_PLUGIN/templates/AGENTS.md" .project-memory/entry/
  cp "$OLD_PLUGIN/templates/shared-memory.md" .project-memory/entry/
  bash "$HERE/install.sh" >"$T/install output" 2>"$T/install errors"
  [ ! -s "$T/install errors" ] || fail "stock migration warned"
  for f in AGENTS.md .agents/rules/shared-memory.md .project-memory/entry/{AGENTS.md,shared-memory.md} .project-memory/PROTOCOL.md; do
    expect '--base-rev' "$f"
    ! grep -qF '8000 bytes' "$f" || fail "legacy instructions in $f"
  done
  cp "$OLD_PLUGIN/templates/memory/PROTOCOL.md" .project-memory/
  cp "$OLD_PLUGIN/templates/AGENTS.md" AGENTS.md
  cp "$OLD_PLUGIN/templates/shared-memory.md" .agents/rules/shared-memory.md
  cp "$OLD_PLUGIN/templates/shared-memory.md" .project-memory/entry/
  printf '\nTeam-specific protocol\n' >> .project-memory/PROTOCOL.md
  printf '\nMain checkout customization\n' >> .agents/rules/shared-memory.md
  printf '\nPortable customization\n' >> .project-memory/entry/shared-memory.md
  cp .project-memory/PROTOCOL.md "$T/custom proto"
  cp .project-memory/entry/shared-memory.md "$T/custom portable"
  bash "$SYNC" link "$OLD_STORE" >"$T/link output" 2>"$T/install errors"
  expect 'Older handoff instructions' "$T/install errors"
  expect '--base-rev' AGENTS.md
  expect 'Main checkout customization' .agents/rules/shared-memory.md
  expect '8000 bytes' .agents/rules/shared-memory.md
  cmp -s .project-memory/PROTOCOL.md "$T/custom proto" || fail "custom protocol overwritten"
  cmp -s .project-memory/entry/shared-memory.md "$T/custom portable" || fail "custom portable entry overwritten"
  bash "$HERE/install.sh" >"$T/install output" 2>"$T/install errors"
  [ ! -s "$T/install errors" ] || fail "custom migration warning repeated"
)

repo "$T/No memory"
(cd "$T/No memory" && [ -z "$(bash "$START")" ]) || fail "no-memory startup was noisy"
git init -q --bare "$T/Bare repo"
mkdir "$T/Bare repo/.project-memory"
printf 'echo unexpected memory\n' > "$T/Bare repo/.project-memory/status.sh"
(cd "$T/Bare repo" && [ -z "$(bash "$START")" ]) || fail "bare startup was noisy"
repo "$T/Submodule"
git -C "$T/No memory" -c protocol.file.allow=always submodule add -q "$T/Submodule" sub
mkdir "$T/No memory/sub/.project-memory"
cp "$T/Bare repo/.project-memory/status.sh" "$T/No memory/sub/.project-memory/status.sh"
(cd "$T/No memory/sub" && [ -z "$(bash "$START")" ]) || fail "submodule startup was noisy"
mkdir "$T/No Git"
(cd "$T/No Git" && [ -z "$(GIT_CEILING_DIRECTORIES="$(display_path "$T")" bash "$START")" ]) || fail "non-Git startup was noisy"
echo "worktree: all checks passed"
