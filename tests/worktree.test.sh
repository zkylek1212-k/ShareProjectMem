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
  printf 'legacy hook\n' > .githooks/pre-commit
  make_hook .git/hooks/pre-commit
  bash "$HERE/install.sh" >/dev/null
  [ -f .githooks/pre-commit ] || fail "legacy hook removed"
  ! git config --local --get core.hooksPath || fail "legacy hooksPath retained"
  [ -x .git/hooks/pre-commit ] && [ -x .git/hooks/post-checkout ] || fail "common hooks missing"
  [ -f .git/hooks/pre-commit.pre-spm ] || fail "existing common hook was lost"
  printf '## State\n- Rev: 1\n- Branch: main\n- Done: main memory fixture\n' > .project-memory/handoff.md
  rm AGENTS.md
  git worktree add -qb linked "$LINK"
  [ ! -e AGENTS.md ] || fail "main checkout entry unexpectedly regenerated"
  ! grep -qF 'AUTO-MEMORY' .project-memory/entry/AGENTS.md || fail "template includes generated memory"
  cmp -s .githooks/pre-commit <(printf 'legacy hook\n') || fail "legacy hook changed"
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

# Custom untracked targets are chained once; tracked targets and entries stay untouched.
CUSTOM="$T/Custom hooks repo"
repo "$CUSTOM"
(
  cd "$CUSTOM"
  mkdir -p 'custom hooks' .agents/rules
  printf 'team AGENTS\n' > AGENTS.md
  printf 'team rule\n' > .agents/rules/shared-memory.md
  make_hook 'custom hooks/pre-commit'
  make_hook 'custom hooks/post-checkout'
  git add AGENTS.md .agents/rules/shared-memory.md 'custom hooks/pre-commit'
  git commit -qm custom
  git config core.hooksPath 'custom hooks'
  bash "$HERE/install.sh" >"$T/install output" 2>"$T/install errors"
  expect "Tracked hook" "$T/install errors"
  [ "$(git config core.hooksPath)" = 'custom hooks' ] || fail "changed custom path"
  [ -f 'custom hooks/post-checkout.pre-spm' ] || fail "untracked hook not preserved"
  cmp -s 'custom hooks/post-checkout.pre-spm' 'custom hooks/pre-commit' || fail "untracked hook backup changed"
  'custom hooks/post-checkout' old new 1
  expect "old new 1" "$T/original ran"
  code=0
  ORIGINAL_EXIT=42 'custom hooks/post-checkout' old new 1 || code=$?
  [ "$code" = 42 ] || fail "custom hook exit code was $code"
  bash "$HERE/install.sh" >"$T/install output" 2>"$T/install errors"
  [ ! -s "$T/install errors" ] || fail "tracked hook guidance repeated"
  git diff --exit-code HEAD || fail "tracked hook or entry changed"
  git add CLAUDE.md
  git commit -qm init-instructions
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
  export ORIGINAL_EXIT=42
  if git commit -q --allow-empty -m blocked; then fail "global pre-commit exit was ignored"; fi
  unset ORIGINAL_EXIT
  [ ! -e "$GLOBAL/pre-commit.pre-spm" ] || fail "global hook was moved"
  git config --global core.hooksPath "$(display_path "$OTHER")"
  git worktree add -qb global-wt "$T/Global worktree"
  grep -Eq '^[0-9a-f]+ [0-9a-f]+ 1$' "$T/original ran" || fail "global checkout original did not receive Git args"
  expect "AUTO-MEMORY" "$T/Global worktree/AGENTS.md"
)

repo "$T/No memory"
(cd "$T/No memory" && [ -z "$(bash "$START")" ]) || fail "no-memory startup was noisy"
git init -q --bare "$T/Bare repo"
(cd "$T/Bare repo" && [ -z "$(bash "$START")" ]) || fail "bare startup was noisy"
mkdir "$T/No Git"
(cd "$T/No Git" && [ -z "$(GIT_CEILING_DIRECTORIES="$(display_path "$T")" bash "$START")" ]) || fail "non-Git startup was noisy"
echo "worktree: all checks passed"
