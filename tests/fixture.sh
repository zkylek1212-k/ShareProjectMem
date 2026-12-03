# Shared setup for Bash integration suites. Use only local, disposable repositories.
temp_root="$(cd -- "${TMPDIR:-/tmp}" && pwd -P)"
T="$(mktemp -d "$temp_root/spm test.XXXXXX")"
cleanup() {
  cd "$temp_root"
  # Remove junctions separately on Windows, keeping store data out of traversal.
  case "$T" in
    "$temp_root"/spm\ test.*)
      for dir in "$T"/*/.project-memory "$T"/*; do
        if [ -L "$dir" ]; then rm -- "$dir"; fi
      done
      rm -rf -- "$T" ;;
  esac
}
trap cleanup EXIT
export GIT_CONFIG_GLOBAL="$T/git config" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export SPM_CONFIG_DIR="$T/SPM config" CLAUDE_CONFIG_DIR="$T/Claude config" SPM_CAS_DIR="$T/CAS"
export GIT_TERMINAL_PROMPT=0 ORIGINAL_LOG="$T/original ran"
unset SPM_CALLER_ROOT MEM_AUTOSYNC MEM_AUTOPUSH ORIGINAL_EXIT
git -C "$T" config --global init.defaultBranch main
git -C "$T" config --global core.autocrlf false
fail() { echo "FAIL: $*" >&2; exit 1; }
expect() { grep -qF -- "$1" "$2" || fail "missing '$1' in $2"; }
display_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -am "$1"; else printf '%s\n' "$1"; fi
}
repo() {
  git init -q "$1"
  git -C "$1" commit -q --allow-empty -m init
}
make_hook() {
  cat > "$1" <<'HOOK'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$ORIGINAL_LOG"
exit "${ORIGINAL_EXIT:-0}"
HOOK
  chmod +x "$1"
}
