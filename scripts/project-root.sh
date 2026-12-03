# Resolve both roots from the caller. Older Git reports the common dir relative to cwd.
real() { (cd -- "$1" 2>/dev/null && pwd -P); }
path_key() {
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*|Darwin) printf '%s' "$1" | tr '[:upper:]' '[:lower:]' ;; *) printf '%s' "$1" ;; esac
}
same() {
  local a b
  a="$(real "$1")" && b="$(real "$2")" || return 1
  [ "$(path_key "$a")" = "$(path_key "$b")" ]
}

project_roots() {
  local top
  [ "$(git rev-parse --is-bare-repository 2>/dev/null)" = false ] || return 1
  CALLER_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" && CALLER_ROOT="$(real "$CALLER_ROOT")" || return 1
  GIT_COMMON_DIR="$(git rev-parse --git-common-dir 2>/dev/null)" && GIT_COMMON_DIR="$(real "$GIT_COMMON_DIR")" || return 1
  [ "${GIT_COMMON_DIR##*/}" = .git ] || return 1
  MAIN_ROOT="$(dirname "$GIT_COMMON_DIR")"
  top="$(git -C "$MAIN_ROOT" rev-parse --show-toplevel 2>/dev/null)" && same "$top" "$MAIN_ROOT"
}
