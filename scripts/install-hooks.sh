# Source after resolving project_roots. Git resolves a relative hooksPath in each worktree.
install_hooks() {
  local local_path global_path dir root hook repo rel target pattern temp backup mode=local marker installed_dir=""
  local exclude="$GIT_COMMON_DIR/info/exclude"
  local_path="$(git -C "$MAIN_ROOT" config --local --get core.hooksPath || true)"
  global_path="$(git -C "$MAIN_ROOT" config --global --path --get core.hooksPath || true)"
  if [ "$local_path" = .githooks ] && [ -z "$(git -C "$MAIN_ROOT" ls-files -- .githooks)" ] \
     && [ -z "$(git -C "$CALLER_ROOT" ls-files -- .githooks)" ]; then
    git -C "$MAIN_ROOT" config --local --unset-all core.hooksPath || return 1
    local_path=""
  fi
  if [ -z "$local_path" ] && [ -n "$global_path" ]; then
    git -C "$MAIN_ROOT" config --local core.hooksPath "$GIT_COMMON_DIR/hooks" || return 1
    mode=global
  elif [ -n "$local_path" ]; then
    local_path="$(git -C "$MAIN_ROOT" config --local --path --get core.hooksPath)" || return 1
    if same "$local_path" "$GIT_COMMON_DIR/hooks"; then mode=global; fi
  fi

  for root in "$MAIN_ROOT" "$CALLER_ROOT"; do
    dir="${local_path:-$GIT_COMMON_DIR/hooks}"
    case "$dir" in /*|[A-Za-z]:/*|[A-Za-z]:\\*) ;; *) dir="$root/$dir" ;; esac
    mkdir -p -- "$dir" || return 1
    dir="$(real "$dir")" || return 1
    [ -z "$installed_dir" ] || ! same "$dir" "$installed_dir" || break
    installed_dir="$dir"
    repo="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || true)"
    if [ -n "$repo" ]; then repo="$(real "$repo")" || return 1; fi
    for hook in pre-commit post-checkout; do
      target="$dir/$hook"
      rel="${target#"$repo/"}"
      if [ -n "$repo" ] && [ "$rel" != "$target" ] && \
         { git -C "$repo" ls-files --error-unmatch -- "$rel" >/dev/null 2>&1 || git -C "$repo" cat-file -e "HEAD:$rel" 2>/dev/null; }; then
        marker="$GIT_COMMON_DIR/spm-manual-$hook"
        if [ ! -e "$marker" ]; then
          printf 'Tracked hook %s left in place. Chain the ShareProjectMem hook manually using "%s/%s".\n' "$target" "$T" "$hook" >&2
          touch "$marker" || return 1
        fi
        continue
      fi
      if [ -d "$target" ]; then
        printf 'Cannot install a hook over directory %s. Chain the ShareProjectMem hook manually.\n' "$target" >&2
        continue
      fi
      backup=0
      if { [ -e "$target" ] || [ -L "$target" ]; } && ! grep -qsxF '# ShareProjectMem hook' "$target"; then
        if [ -e "$target.pre-spm" ] || [ -L "$target.pre-spm" ]; then
          printf 'Cannot back up %s because %s.pre-spm already exists. Chain the ShareProjectMem hook manually.\n' "$target" "$target" >&2
          continue
        fi
        backup=1
      fi
      temp="$(mktemp "$dir/.$hook.spm-tmp.XXXXXX")" || return 1
      {
        printf '#!/usr/bin/env bash\n# ShareProjectMem hook\n'
        if [ "$mode" = global ]; then
          cat <<'HOOK'
global_path="$(git config --global --path --get core.hooksPath 2>/dev/null)"
if [ -n "$global_path" ]; then
  original="$global_path/${0##*/}"
  global_dir="$(cd -- "$global_path" 2>/dev/null && pwd -P)"
  hook_dir="$(cd -- "$(dirname "$0")" && pwd -P)"
  if [ "$(printf '%s' "$global_dir" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "$hook_dir" | tr '[:upper:]' '[:lower:]')" ] && [ -x "$original" ]; then
    "$original" "$@" || exit $?
  fi
fi
HOOK
        fi
        printf '%s\n' 'original="$0.pre-spm"' '[ ! -x "$original" ] || "$original" "$@" || exit $?'
        tail -n +2 "$T/$hook"
      } > "$temp" && chmod +x "$temp" || { rm -f -- "$temp"; return 1; }
      if [ "$backup" = 1 ] && ! mv -- "$target" "$target.pre-spm"; then
        rm -f -- "$temp"
        return 1
      fi
      if ! mv -f -- "$temp" "$target"; then
        rm -f -- "$temp"
        [ "$backup" = 0 ] || mv -- "$target.pre-spm" "$target"
        return 1
      fi
      if [ -n "$repo" ] && same "$repo" "$root" && [ "$rel" != "$target" ]; then
        pattern="$(printf '/%s' "$rel" | sed 's/[][?*\\]/\\&/g')"
        grep -qxF "$pattern" "$exclude" || printf '\n%s\n' "$pattern" >> "$exclude"
        if [ -e "$target.pre-spm" ] || [ -L "$target.pre-spm" ]; then
          grep -qxF "$pattern.pre-spm" "$exclude" || printf '%s\n' "$pattern.pre-spm" >> "$exclude"
        fi
      fi
    done
    same "$root" "$CALLER_ROOT" && break
  done
  return 0
}
