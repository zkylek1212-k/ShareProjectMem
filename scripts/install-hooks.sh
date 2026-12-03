# Source after resolving project_roots.
tracked_hook() {
  git -C "$1" ls-files --error-unmatch -- "$2" >/dev/null 2>&1 ||
    git -C "$1" cat-file -e "HEAD:$2" 2>/dev/null
}

manual_hook() {
  if [ ! -e "$GIT_COMMON_DIR/spm-manual-$2" ]; then
    printf 'Tracked hook %s left in place. Chain the ShareProjectMem hook manually using "%s/%s".\n' "$1" "$T" "$2" >&2
    touch "$GIT_COMMON_DIR/spm-manual-$2" || return 1
  fi
}

install_hooks() {
  local configured chained global_path dir root hook repo prefix rel target temp backup mode=absolute search original use_common=0
  local exclude="$GIT_COMMON_DIR/info/exclude"
  local -a hooks=(pre-commit post-checkout) sources=()
  configured="$(git -C "$MAIN_ROOT" config --local --path --get core.hooksPath || true)"
  global_path="$(git -C "$MAIN_ROOT" config --global --path --get core.hooksPath || true)"
  dir="${configured:-$GIT_COMMON_DIR/hooks}"
  case "$dir" in /*|[A-Za-z]:/*|[A-Za-z]:\\*) ;; *) dir="$MAIN_ROOT/$dir" ;; esac
  if [ -z "$configured" ] || same "$dir" "$GIT_COMMON_DIR/hooks"; then
    mode=global
    chained="$(git -C "$MAIN_ROOT" config --local --path --get spm.chainedHooksPath || true)"
    case "$configured" in ''|/*|[A-Za-z]:/*|[A-Za-z]:\\*) ;; *) use_common=1 ;; esac
  else
    case "$configured" in
      /*|[A-Za-z]:/*|[A-Za-z]:\\*) ;;
      *) chained="$configured"; dir="$GIT_COMMON_DIR/hooks" ;;
    esac
  fi

  mkdir -p -- "$dir" "$(dirname "$exclude")" || return 1
  dir="$(real "$dir")" || return 1
  if [ -n "$chained" ]; then
    mode=legacy
    for root in "$MAIN_ROOT" "$CALLER_ROOT"; do
      if [ -n "$(git -C "$root" ls-files -- "$chained"; git -C "$root" ls-tree -r --name-only HEAD -- "$chained" 2>/dev/null)" ]; then
        mode=relative
      fi
      for hook in pre-commit post-checkout; do
        if tracked_hook "$root" "$chained/$hook"; then
          manual_hook "$root/$chained/$hook" "$hook" || return 1
        fi
      done
    done
    if [ "$chained" != .githooks ]; then mode=relative; fi
    sources+=("$MAIN_ROOT/$chained" "$CALLER_ROOT/$chained")
    for search in "${sources[@]}"; do
      [ -d "$search" ] || continue
      prefix="$(git -C "$search" rev-parse --show-prefix 2>/dev/null || true)"
      repo="$(git -C "$search" rev-parse --show-toplevel 2>/dev/null || true)"
      if [ -n "$repo" ] && { same "$repo" "$MAIN_ROOT" || same "$repo" "$CALLER_ROOT"; }; then
        for original in "$search"/*; do
          if [ -f "$original" ] && [ -x "$original" ]; then exclude_hook "$prefix${original##*/}" || return 1; fi
        done
      fi
    done
  fi
  if { [ "$mode" = global ] || [ "$mode" = legacy ]; } && [ -n "$global_path" ]; then
    case "$global_path" in
      /*|[A-Za-z]:/*|[A-Za-z]:\\*) sources+=("$global_path") ;;
      *) sources+=("$MAIN_ROOT/$global_path" "$CALLER_ROOT/$global_path") ;;
    esac
  fi
  if [ -n "$chained" ] || [ "$use_common" = 1 ] || { [ "$mode" = global ] && [ -n "$global_path" ]; }; then
    hooks+=(applypatch-msg pre-applypatch post-applypatch pre-merge-commit prepare-commit-msg
      commit-msg post-commit pre-rebase post-merge pre-push pre-receive update proc-receive
      post-receive post-update reference-transaction push-to-checkout pre-auto-gc post-rewrite
      sendemail-validate fsmonitor-watchman p4-changelist p4-prepare-changelist p4-post-changelist
      p4-pre-submit post-index-change)
  fi
  for search in "${sources[@]}"; do
    for original in "$search"/*; do
      [ -f "$original" ] && [ -x "$original" ] || continue
      hook="${original##*/}"
      case "$hook" in *.sample|*.pre-spm) continue ;; esac
      if [[ " ${hooks[*]} " != *" $hook "* ]]; then hooks+=("$hook"); fi
    done
  done

  repo=""
  prefix=""
  if [ "$(git -C "$dir" rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then
    repo="$(git -C "$dir" rev-parse --show-toplevel)" || return 1
    prefix="$(git -C "$dir" rev-parse --show-prefix)" || return 1
  fi
  for hook in "${hooks[@]}"; do
    target="$dir/$hook"
    rel="$prefix$hook"
    if [ -n "$repo" ] && tracked_hook "$repo" "$rel"; then
      manual_hook "$target" "$hook" || return 1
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
      printf 'mode=%s\n' "$mode"
      declare -f tracked_hook
      cat <<'HOOK'
hook="${0##*/}"
hook_dir="$(cd -- "$(dirname "$0")" && pwd -P)"
path_key() {
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*|Darwin) printf '%s' "$1" | tr '[:upper:]' '[:lower:]' ;; *) printf '%s' "$1" ;; esac
}
run_original() {
  local original="$1" original_dir digest
  shift
  if [ -f "$original" ] && [ -x "$original" ]; then
    original_dir="$(cd -- "$(dirname "$original")" && pwd -P)"
    if [ "$(path_key "$original_dir")" != "$(path_key "$hook_dir")" ]; then
      # The stock v1.4.0 guard is superseded by the current guard below.
      if [ "$mode" = legacy ] && [ "$hook" = pre-commit ]; then
        if command -v sha256sum >/dev/null 2>&1; then
          digest="$(sed $'s/\r$//' "$original" | sha256sum)"
        else
          digest="$(sed $'s/\r$//' "$original" | shasum -a 256)"
        fi
        if [ "${digest%% *}" = 96b1c0c5e71548ee92b22d41a24e9092fdb91ab041050746de14e6276412070e ]; then return 0; fi
      fi
      "$original" "$@" || exit $?
    fi
  fi
}
if [ "$mode" != absolute ]; then
  chained="$(git config --local --path --get spm.chainedHooksPath 2>/dev/null)"
  if [ -n "$chained" ]; then
    relative="$chained/$hook"
    original="$PWD/$relative"
    if [ -e "$original" ] || [ -L "$original" ]; then
      run_original "$original" "$@"
      if tracked_hook "$PWD" "$relative"; then exit 0; fi
    else
      IFS= read -r main < <(git worktree list --porcelain)
      main="${main#worktree }"
      original="$main/$relative"
      if [ -n "$main" ] && [ -f "$original" ] && [ -x "$original" ] &&
         ! (unset $(git rev-parse --local-env-vars); tracked_hook "$main" "$relative"); then
        run_original "$original" "$@"
      fi
    fi
  fi
  if [ "$mode" = global ] || [ "$mode" = legacy ]; then
    global_path="$(git config --global --path --get core.hooksPath 2>/dev/null)"
    if [ -n "$global_path" ]; then run_original "$global_path/$hook" "$@"; fi
  fi
fi
original="$0.pre-spm"
if [ -f "$original" ] && [ -x "$original" ]; then "$original" "$@" || exit $?; fi
HOOK
      case "$hook" in
        pre-commit|post-checkout) tail -n +2 "$T/$hook" ;;
        *) printf 'exit 0\n' ;;
      esac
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
    if [ -n "$repo" ] && { same "$repo" "$MAIN_ROOT" || same "$repo" "$CALLER_ROOT"; }; then
      exclude_hook "$rel" || return 1
      if [ -e "$target.pre-spm" ] || [ -L "$target.pre-spm" ]; then
        exclude_hook "$rel.pre-spm" || return 1
      fi
    fi
  done

  if [ -n "$chained" ]; then
    git -C "$MAIN_ROOT" config --local spm.chainedHooksPath "$chained" || return 1
  fi
  if [ -n "$chained" ] || [ "$use_common" = 1 ] || { [ -z "$configured" ] && [ -n "$global_path" ]; }; then
    git -C "$MAIN_ROOT" config --local core.hooksPath "$GIT_COMMON_DIR/hooks" || return 1
  fi
  return 0
}

exclude_hook() {
  local pattern
  pattern="$(printf '/%s' "$1" | sed 's/[][?*\\]/\\&/g')"
  grep -qxF "$pattern" "$exclude" 2>/dev/null || printf '\n%s\n' "$pattern" >> "$exclude"
}
