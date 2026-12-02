#!/usr/bin/env bash
# Share .project-memory between computers. The memory lives in a store you pick once per machine
# (a OneDrive / Google Drive / Dropbox folder, or your own PRIVATE GitHub repository); each project
# links its .project-memory to <store>/<owner>/<repo> (a junction on Windows, a symlink elsewhere).
# The project repository never receives memory files.
#
#   memory-sync.sh link [<store>] [--prefer local|shared]   # run in a project; <store> is needed once per machine
#   memory-sync.sh sync                                     # git store: commit, pull --rebase, push
#   memory-sync.sh status
#
# <store>: a folder path (cloud-synced folder), owner/repo or a GitHub URL (private repo, cloned for
# you), or a folder that already is a clone of your private memory repo.
# Stores made by the former Agent Workbench memory sync use the same layout and keep working.

set -e
export GIT_TERMINAL_PROMPT=0
PLUGIN="$(cd "$(dirname "$0")/.." && pwd)"
T="$PLUGIN/templates"
CONF="${SPM_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/shared-project-memory}"
MARKER=".workbench-memory.json"
MEM=".project-memory"

die() { echo "memory-sync: $*" >&2; exit 1; }
. "$PLUGIN/scripts/project-root.sh"
. "$PLUGIN/scripts/install-hooks.sh"
windows() { case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) return 0;; esac; return 1; }
is_link() { [ -L "$1" ]; }   # Git Bash reports junctions as links too
make_link() {  # $1=target $2=link
  if windows; then MSYS2_ARG_CONV_EXCL='*' cmd /c mklink /J "$(cygpath -aw "$2")" "$(cygpath -aw "$1")" >/dev/null
  else ln -s "$1" "$2"; fi
}
safe() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_' | sed 's/^\./_/'; }
gh_remote_repo() {
  printf '%s\n' "$1" | sed -nE 's#^(https?://github\.com/|(ssh://)?git@github\.com[:/])([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/?$#\3/\4#p' | sed 's/\.git$//'
}
gh_repo() {  # Store arguments may also be explicit owner/repo shorthand.
  local repo
  repo="$(gh_remote_repo "$1")"
  if [ -n "$repo" ]; then printf '%s\n' "$repo"
  else printf '%s\n' "$1" | sed -nE 's#^([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/?$#\1/\2#p' | sed 's/\.git$//'; fi
}
store() { cat "$CONF/store" 2>/dev/null || true; }
is_git_store() { [ -d "$1/.git" ]; }
exclude_store_backups() {
  local exclude="$1/.git/info/exclude"
  is_git_store "$1" || return 0
  mkdir -p -- "$(dirname "$exclude")"
  grep -qxF '/.local-backups/' "$exclude" 2>/dev/null || printf '\n/.local-backups/\n' >> "$exclude"
}

# Memory is never public: a repo anonymous GitHub can read is refused. 404 = private or missing.
refuse_public() {
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' "https://api.github.com/repos/$1" || echo 000)"
  case "$code" in
    200) die "github.com/$1 is PUBLIC. Memory only goes into a private repository." ;;
    404) ;;
    *) die "could not check github.com/$1 (HTTP $code). Try again when online." ;;
  esac
}

set_store() {  # $1 = folder | owner/repo | URL
  local arg="$1" dir repo
  mkdir -p "$CONF"
  if [ -d "$arg" ]; then
    dir="$(real "$arg")"
    if is_git_store "$dir"; then
      repo="$(gh_remote_repo "$(git -C "$dir" config --get remote.origin.url)")"
      [ -n "$repo" ] && refuse_public "$repo"
    else
      [ -f "$dir/$MARKER" ] || printf '{"provider":"folder"}\n' > "$dir/$MARKER"
    fi
  else
    repo="$(gh_repo "$arg")"
    [ -n "$repo" ] || die "'$arg' is neither an existing folder nor a GitHub repository."
    refuse_public "$repo"
    dir="$CONF/repos/$(safe "${repo#*/}")"
    if [ ! -d "$dir/.git" ]; then
      if ! git ls-remote "https://github.com/$repo.git" >/dev/null 2>&1; then
        command -v gh >/dev/null 2>&1 || die "github.com/$repo not found. Create it as a PRIVATE repository, then run this again."
        gh repo create "$repo" --private >/dev/null || die "could not create github.com/$repo"
      fi
      git clone -q "https://github.com/$repo.git" "$dir"
    fi
  fi
  printf '%s\n' "$dir" > "$CONF/store"
  echo "Memory store: $dir"
}

# Memory content only: no scripts, entry templates, backups or .git
differs() {
  ! diff -rq -x '*.sh' -x entry -x .local-backups -x .git --strip-trailing-cr "$1" "$2" >/dev/null 2>&1
}

project_key() {
  local r; r="$(gh_remote_repo "$(git -C "$MAIN_ROOT" config --get remote.origin.url 2>/dev/null)")"
  if [ -n "$r" ]; then echo "$(safe "${r%%/*}")/$(safe "${r#*/}")"
  else echo "local/$(safe "$(basename "$MAIN_ROOT")")"; fi
}

entry_files() {
  [ ! -f "$MEM/sync-entry-files.sh" ] || bash "$MEM/sync-entry-files.sh" --all-worktrees >/dev/null
}

push_store() {  # $1 = store, $2 = message, $3 = pathspec (optional)
  is_git_store "$1" || return 0
  [ -n "$(git -C "$1" status --porcelain -- ${3:+"$3"})" ] || return 0
  git -C "$1" config user.email >/dev/null || git -C "$1" config user.email "memory@localhost"
  git -C "$1" config user.name >/dev/null || git -C "$1" config user.name "shared-project-memory"
  git -C "$1" add -A -- ${3:+"$3"}
  git -C "$1" diff --cached --quiet && return 0   # only line endings changed
  git -C "$1" commit -q -m "$2" -- ${3:+"$3"}
  if git -C "$1" push -q -u origin HEAD 2>/dev/null; then return 0; fi
  if git -C "$1" pull -q --rebase --autostash; then
    git -C "$1" push -q -u origin HEAD && return 0
  else
    git -C "$1" rebase --abort 2>/dev/null || true
  fi
  echo "Committed in $1 but the push failed; run 'memory-sync.sh sync' later."
}

cmd_link() {
  local prefer="" arg=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --prefer) prefer="$2"; shift 2 ;;
      *) arg="$1"; shift ;;
    esac
  done
  case "$prefer" in ""|local|shared) ;; *) die "--prefer takes local or shared" ;; esac
  project_roots || die "no normal Git main worktree found"
  [ -n "$arg" ] && set_store "$arg"
  cd "$MAIN_ROOT"
  local S; S="$(store)"
  [ -n "$S" ] && [ -d "$S" ] || die "no memory store on this machine yet: memory-sync.sh link <folder | owner/repo>"
  exclude_store_backups "$S"
  [ -z "$(git ls-files -- "$MEM")" ] || die "this repository tracks $MEM. Run: git rm -r --cached $MEM && git commit, then link again."

  local key target backup label="Linked" link_path="$MEM"
  key="$(project_key)"; target="$S/$key"
  if ! same "$MAIN_ROOT" "$CALLER_ROOT"; then
    label="Linked (main worktree)"
    link_path="$MAIN_ROOT/$MEM"
  fi
  if is_link "$MEM"; then
    same "$MEM" "$target" || die "$MEM already links to $(real "$MEM" || echo '?'). Remove that link (rm $MEM deletes only the link) and link again."
    if [ "$label" = Linked ]; then echo "Already linked: $MEM -> $target"
    else echo "$label: $link_path -> $target"; fi
  else
    local here=0 there=0
    [ -f "$MEM/handoff.md" ] && here=1
    [ -f "$target/handoff.md" ] && there=1
    [ $here = 1 ] || [ $there = 1 ] || die "no memory here or in the store. Run /memory-init (or install.sh) first."
    if [ $here = 1 ] && [ $there = 1 ] && [ -z "$prefer" ] && differs "$MEM" "$target"; then
      die "this clone's memory differs from the store's copy. Pick one: --prefer local | --prefer shared"
    fi
    if [ $here = 1 ]; then
      backup="$S/.local-backups/${key/\//__}/$(date +%Y-%m-%dT%H-%M-%S)"
      mkdir -p "$backup"; cp -R "$MEM/." "$backup/"
      if [ $there = 0 ] || [ "$prefer" = local ]; then
        [ $there = 1 ] && { mkdir -p "$backup-shared"; cp -R "$target/." "$backup-shared/"; rm -rf "$target"; }
        mkdir -p "$target"; cp -R "$MEM/." "$target/"
      fi
      rm -rf "$MEM"            # a real folder here (links were handled above), now copied and backed up
      echo "Backup of this clone's memory: $backup"
    elif [ -e "$MEM" ]; then
      rmdir "$MEM" 2>/dev/null || die "$MEM exists but has no handoff.md; move it away and link again."
    fi
    mkdir -p "$(dirname "$target")"
    make_link "$target" "$MEM"
    echo "$label: $link_path -> $target"
  fi

  # The store's scripts follow the plugin (an old commit-handoff.sh may predate today's rules)
  local f
  for f in status.sh sync-entry-files.sh commit-handoff.sh; do
    cmp -s "$T/$f" "$target/$f" || cp "$T/$f" "$target/$f"
    chmod +x "$target/$f"
  done
  bash "$MEM/sync-entry-files.sh" --upgrade "$T" >/dev/null
  install_hooks
  push_store "$S" "memory: link $key" "$key"
}

cmd_sync() {
  local S; S="$(store)"
  [ -n "$S" ] || die "no memory store on this machine yet: memory-sync.sh link <folder | owner/repo>"
  if is_git_store "$S"; then
    exclude_store_backups "$S"
    push_store "$S" "memory: sync from $(hostname 2>/dev/null || echo this computer)"
    git -C "$S" pull -q --rebase --autostash || { git -C "$S" rebase --abort 2>/dev/null || true; die "pull failed; resolve in $S"; }
    [ "$(git -C "$S" rev-list --count '@{u}..HEAD' 2>/dev/null || echo 0)" = 0 ] || git -C "$S" push -q
    echo "Synced: $S"
  else
    echo "Folder store ($S): your cloud client syncs it."
  fi
  if project_roots; then
    cd "$MAIN_ROOT"; is_link "$MEM" && entry_files
  fi
  return 0
}

cmd_status() {
  local S; S="$(store)"
  echo "Store:   ${S:-none (memory-sync.sh link <folder | owner/repo>)}"
  [ -n "$S" ] && { is_git_store "$S" && echo "Kind:    private git repo ($(git -C "$S" config --get remote.origin.url))" || echo "Kind:    synced folder"; }
  if project_roots; then
    cd "$MAIN_ROOT"
    echo "Main root: $MAIN_ROOT"
    echo "Worktree: $CALLER_ROOT"
    echo "Project key: $(project_key)"
    if is_link "$MEM"; then echo "Memory state: linked -> $(real "$MEM")"
    elif [ -d "$MEM" ]; then echo "Memory state: local only (not shared)"
    else echo "Memory state: none"; fi
  fi
}

case "${1:-}" in
  link) shift; cmd_link "$@" ;;
  sync) cmd_sync ;;
  status) cmd_status ;;
  *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
