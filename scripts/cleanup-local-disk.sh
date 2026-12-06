#!/usr/bin/env bash
# macOS のローカル開発環境で肥大化しやすい再生成可能データを整理する。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# ~/.local/bin へコピーされて git 管理外から実行される場合もあるため失敗を許容する
DEFAULT_REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null || true)"

APPLY=0
VERBOSE=0
CLEAN_CRASHPAD=1
CLEAN_CRUDE_BACKUPS=1
CLEAN_TERRAFORM=1
CLEAN_HOMEBREW=1

HOME_ROOT="${DOTFILES_CLEANUP_HOME:-$HOME}"
REPO_ROOT="${DOTFILES_CLEANUP_REPO_ROOT:-$DEFAULT_REPO_ROOT}"
# WORKSPACE_ROOT は明示指定 (CLI / 環境変数) を優先し、未指定時は安全な $HOME_ROOT/agent を使う。
# $REPO_ROOT/../.. のような相対遡上は dotfiles が ~/dotfiles にあると "/" に解決されるため使わない。
WORKSPACE_ROOT_SET=0
if [[ "${DOTFILES_CLEANUP_WORKSPACE_ROOT+x}" == "x" ]]; then
  WORKSPACE_ROOT="$DOTFILES_CLEANUP_WORKSPACE_ROOT"
  WORKSPACE_ROOT_SET=1
elif [[ "${DOTFILES_WORKSPACE_ROOT+x}" == "x" ]]; then
  WORKSPACE_ROOT="$DOTFILES_WORKSPACE_ROOT"
  WORKSPACE_ROOT_SET=1
else
  WORKSPACE_ROOT=""
fi

usage() {
  cat <<'EOF'
Usage: scripts/cleanup-local-disk.sh [--apply] [--repo-root PATH] [options]

Options:
  --apply                 実際に整理する。指定しない場合は dry-run。
  --repo-root PATH        dotfiles repo root。
  --workspace-root PATH   agent workspace root。環境変数 DOTFILES_CLEANUP_WORKSPACE_ROOT / DOTFILES_WORKSPACE_ROOT でも指定可能 (既定: $HOME/agent)。
  --no-crashpad           Codex Crashpad dump の整理をスキップする。
  --no-crude-backups      crude-morning-report の analysis-history backup 削除をスキップする。
  --no-terraform          aws-cliniconnect-terraform の .terraform 削除をスキップする。
  --no-homebrew           Homebrew cache cleanup をスキップする。
  --verbose               実行コマンドの補足を表示する。
  -h, --help              このヘルプを表示する。

既定では dry-run で、容量と実行予定だけを表示する。
EOF
}

log() {
  printf '%s\n' "$*"
}

warn() {
  printf 'warn: %s\n' "$*" >&2
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

run_or_print() {
  if [[ "$WORKSPACE_ROOT_SET" -eq 0 ]]; then
    WORKSPACE_ROOT="$HOME_ROOT/agent"
  fi
  validate_workspace_root "$WORKSPACE_ROOT"

  if [[ "$APPLY" -eq 1 ]]; then
    if [[ "$VERBOSE" -ne 0 ]]; then
      local arg
      printf '+' >&2
      for arg in "$@"; do
        printf ' %q' "$arg" >&2
      done
      printf '\n' >&2
    fi
    "$@"
  else
    printf 'dry-run:'
    local arg
    for arg in "$@"; do
      printf ' %q' "$arg"
    done
    printf '\n'
  fi
}

print_size() {
  local path="$1"
  if [[ -e "$path" ]]; then
    du -sh "$path" 2>/dev/null || true
  else
    printf 'missing\t%s\n' "$path"
  fi
}

print_disk() {
  if [[ -d /System/Volumes/Data ]]; then
    df -h /System/Volumes/Data
  else
    df -h "$HOME_ROOT"
  fi
}

truncate_crashpad() {
  local pending="$HOME_ROOT/Library/Application Support/com.openai.codex/web/Crashpad/pending"
  log
  log "=== Codex Crashpad pending dumps ==="
  [[ -d "$pending" ]] || return 0

  if [[ "$WORKSPACE_ROOT_SET" -eq 0 ]]; then
    WORKSPACE_ROOT="$HOME_ROOT/agent"
  fi
  validate_workspace_root "$WORKSPACE_ROOT"

  if [[ "$APPLY" -eq 1 ]]; then
    print_size "$pending"
    find "$pending" -maxdepth 1 -type f -name '*.dmp' -size +0c -exec truncate -s 0 {} +
  else
    log "path=$pending"
    log "size=dry-run-skipped"
    log "dry-run: find \"$pending\" -maxdepth 1 -type f -name '*.dmp' -size +0c -exec truncate -s 0 '{}' +"
  fi
}

validate_workspace_root() {
  local raw="$1"
  [[ -n "$raw" ]] || die "workspace_root が空です"

  # 末尾スラッシュをすべて取り除いた結果が空ならルートディレクトリ (/) 扱いとして拒否する
  local normalized="$raw"
  while [[ "$normalized" == */ ]]; do
    normalized="${normalized%/}"
  done
  if [[ -z "$normalized" ]]; then
    die "workspace_root にルートディレクトリ (/) は指定できません"
  fi

  if [[ -d "$raw" ]]; then
    local resolved
    resolved="$(cd "$raw" && pwd -P)"
    if [[ "$resolved" == "/" ]]; then
      die "workspace_root にルートディレクトリ (/) は指定できません"
    fi
  fi
}

delete_crude_backups() {
  local state="$WORKSPACE_ROOT/projects/crude-morning-report/state"
  log
  log "=== crude-morning-report analysis history backups ==="
  if [[ ! -d "$state" ]]; then
    log "skip: directory not found ($state)"
    return 0
  fi
  print_size "$state"

  local backups=()
  while IFS= read -r -d '' path; do
    backups+=("$path")
  done < <(find "$state" -maxdepth 1 -type f -name 'analysis-history.sqlite.backup-*' -print0)

  if [[ "${#backups[@]}" -eq 0 ]]; then
    log "backup_files=0"
    return 0
  fi

  du -sh "${backups[@]}" 2>/dev/null || true
  run_or_print rm -f "${backups[@]}"
}

clean_terraform_caches() {
  local repo="$WORKSPACE_ROOT/projects/aws-cliniconnect-terraform"
  log
  log "=== aws-cliniconnect-terraform .terraform caches ==="
  if [[ ! -d "$repo" ]]; then
    log "skip: directory not found ($repo)"
    return 0
  fi
  print_size "$repo/environments"
  [[ -d "$repo/.git" ]] || {
    warn "git repo not found: $repo"
    return 0
  }

  local caches=()
  while IFS= read -r -d '' path; do
    caches+=("${path#"$repo/"}")
  done < <(find "$repo/environments" -maxdepth 2 -type d -name .terraform -print0 2>/dev/null || true)

  if [[ "${#caches[@]}" -eq 0 ]]; then
    log "terraform_caches=0"
    return 0
  fi

  local abs=()
  local rel
  for rel in "${caches[@]}"; do
    abs+=("$repo/$rel")
  done
  du -sh "${abs[@]}" 2>/dev/null || true
  run_or_print git -C "$repo" clean -fdX -- "${caches[@]}"
}

clean_homebrew() {
  log
  log "=== Homebrew cleanup ==="
  local cache="$HOME_ROOT/Library/Caches/Homebrew"
  print_size "$cache"

  local brew_cmd="${DOTFILES_CLEANUP_BREW:-}"
  if [[ -z "$brew_cmd" ]]; then
    if ! brew_cmd="$(command -v brew 2>/dev/null)"; then
      warn "brew not found"
      return 0
    fi
  fi

  run_or_print "$brew_cmd" cleanup --prune=all -s
}

main() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --apply)
        APPLY=1
        ;;
      --repo-root)
        [[ $# -ge 2 ]] || die "--repo-root requires PATH"
        REPO_ROOT="$2"
        shift
        ;;
      --workspace-root)
        [[ $# -ge 2 ]] || die "--workspace-root requires PATH"
        WORKSPACE_ROOT="$2"
        WORKSPACE_ROOT_SET=1
        shift
        ;;
      --no-crashpad)
        CLEAN_CRASHPAD=0
        ;;
      --no-crude-backups)
        CLEAN_CRUDE_BACKUPS=0
        ;;
      --no-terraform)
        CLEAN_TERRAFORM=0
        ;;
      --no-homebrew)
        CLEAN_HOMEBREW=0
        ;;
      --verbose)
        VERBOSE=1
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "unknown option: $1"
        ;;
    esac
    shift
  done

  if [[ "$WORKSPACE_ROOT_SET" -eq 0 ]]; then
    WORKSPACE_ROOT="$HOME_ROOT/agent"
  fi
  validate_workspace_root "$WORKSPACE_ROOT"

  if [[ "$APPLY" -eq 1 ]]; then
    log "mode=apply"
  else
    log "mode=dry-run"
  fi
  log "repo_root=$REPO_ROOT"
  log "workspace_root=$WORKSPACE_ROOT"

  log
  log "=== disk before ==="
  print_disk

  [[ "$CLEAN_CRASHPAD" -eq 0 ]] || truncate_crashpad
  [[ "$CLEAN_CRUDE_BACKUPS" -eq 0 ]] || delete_crude_backups
  [[ "$CLEAN_TERRAFORM" -eq 0 ]] || clean_terraform_caches
  [[ "$CLEAN_HOMEBREW" -eq 0 ]] || clean_homebrew

  log
  log "=== disk after ==="
  print_disk
}

main "$@"
