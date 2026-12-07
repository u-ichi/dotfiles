#!/usr/bin/env bash
# mise によるグローバル CLI ツール・言語ランタイムの同期・更新・読み取り監査関数群（install.sh から読み込み）

# リポジトリのルートディレクトリを解決する
_dotfiles_mise_root() {
  printf '%s' "${DOTFILES_DIR:-${SCRIPT_DIR:-}}"
}

# mise のグローバル設定ディレクトリを解決する
_dotfiles_mise_config_dir() {
  printf '%s' "${MISE_CONFIG_DIR:-$HOME/.config/mise}"
}

# 実行対象の mise バイナリを解決する（テスト時は DOTFILES_MISE_BIN で差し替え可能）
_dotfiles_mise_bin() {
  if [ -n "${DOTFILES_MISE_BIN:-}" ]; then
    if [ -x "$DOTFILES_MISE_BIN" ]; then
      printf '%s' "$DOTFILES_MISE_BIN"
      return 0
    fi
    command -v "$DOTFILES_MISE_BIN" 2>/dev/null && return 0
    return 1
  fi
  command -v mise 2>/dev/null
}

# リポジトリの .config/mise/global.lock が存在する場合のみ、3-way ハッシュ保護付きで
# ~/.config/mise/mise.lock へ同期する。未作成の場合は何もせず終了する。
sync_mise_lock() {
  local root_dir repo_lock live_lock
  root_dir="$(_dotfiles_mise_root)"
  repo_lock="$root_dir/.config/mise/global.lock"
  live_lock="$(_dotfiles_mise_config_dir)/mise.lock"

  if [ ! -f "$repo_lock" ]; then
    return 0
  fi

  if ! declare -F copy_file >/dev/null 2>&1; then
    echo "エラー: copy_file が読み込まれていません (lib/copy.sh を先に source してください)" >&2
    return 1
  fi

  copy_file "$repo_lock" "$live_lock" ".config/mise/global.lock"
}

# mise のグローバル設定・ロックファイルを同期し、宣言済みツールを導入・reshim する
ensure_mise_tools() {
  local mise_bin
  if ! mise_bin="$(_dotfiles_mise_bin)"; then
    echo "エラー: mise が見つかりません。./install.sh brew mise を実行してから再実行してください" >&2
    return 1
  fi

  echo "--- mise グローバルツール ---"
  if declare -F sync_copy_group >/dev/null 2>&1; then
    sync_copy_group mise || return 1
  fi
  sync_mise_lock || return 1

  local live_lock
  live_lock="$(_dotfiles_mise_config_dir)/mise.lock"
  if [ -f "$live_lock" ]; then
    echo "導入:     mise install --locked"
    "$mise_bin" install --locked || return 1
  else
    echo "導入:     mise install (ロックファイル未配置)"
    "$mise_bin" install || return 1
  fi

  "$mise_bin" reshim || return 1
  echo ""
}

# グローバルロックファイルを最新へ更新し、locked 導入・reshim を行う。
# オプション: --write-lock (更新後の mise.lock を .config/mise/global.lock へ書き戻す)
upgrade_mise_tools() {
  local write_lock=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --write-lock)
        write_lock=1
        ;;
      *)
        echo "エラー: upgrade_mise_tools の未知のオプションです: $1" >&2
        return 2
        ;;
    esac
    shift
  done

  local mise_bin
  if ! mise_bin="$(_dotfiles_mise_bin)"; then
    echo "エラー: mise が見つかりません。./install.sh brew mise を実行してから再実行してください" >&2
    return 1
  fi

  echo "--- mise グローバルツール更新 ---"
  if declare -F sync_copy_group >/dev/null 2>&1; then
    sync_copy_group mise || return 1
  fi
  sync_mise_lock || return 1

  echo "更新:     mise lock --global --bump"
  "$mise_bin" lock --global --bump || return 1
  echo "導入:     mise install --locked"
  "$mise_bin" install --locked || return 1
  "$mise_bin" reshim || return 1

  local root_dir repo_lock live_lock
  root_dir="$(_dotfiles_mise_root)"
  repo_lock="$root_dir/.config/mise/global.lock"
  live_lock="$(_dotfiles_mise_config_dir)/mise.lock"

  if [ "$write_lock" -eq 1 ]; then
    if [ -f "$live_lock" ]; then
      mkdir -p "$(dirname "$repo_lock")"
      cp -p "$live_lock" "$repo_lock"
      if declare -F _record_applied_hash >/dev/null 2>&1; then
        _record_applied_hash "$repo_lock" "$live_lock" ".config/mise/global.lock"
      fi
      echo "反映:     $live_lock → $repo_lock"
    else
      echo "警告:     更新後のロックファイルが見つかりません: $live_lock" >&2
    fi
  elif [ -f "$live_lock" ]; then
    echo "案内:     更新されたロックファイルをリポジトリへ反映するには次を実行してください:"
    echo "          cp \"$live_lock\" \"$repo_lock\""
  fi
  echo ""
}

# mise のロックファイル同期・整合性・未導入ツールを読み取り専用で検査する
# 戻り値: 問題なし=0, 差分/警告あり=1, スキップ=2
check_mise_audit() {
  if [ "${DOTFILES_CHECK_SKIP_MISE:-0}" = "1" ]; then
    echo "スキップ: mise 監査 (DOTFILES_CHECK_SKIP_MISE=1)"
    return 2
  fi

  local mise_bin
  if ! mise_bin="$(_dotfiles_mise_bin)"; then
    echo "スキップ: mise がインストールされていません"
    return 2
  fi

  local issues=0
  local root_dir repo_lock live_lock
  root_dir="$(_dotfiles_mise_root)"
  repo_lock="$root_dir/.config/mise/global.lock"
  live_lock="$(_dotfiles_mise_config_dir)/mise.lock"

  # 1. リポジトリの global.lock と実機 mise.lock の同期状態
  if [ -f "$repo_lock" ]; then
    if declare -F classify_copy_file >/dev/null 2>&1; then
      local lock_status
      lock_status="$(classify_copy_file "$repo_lock" "$live_lock")"
      if [ "$lock_status" = "match" ]; then
        echo "済み:     mise ロックファイル同期 ($live_lock)"
      else
        echo "差分:     mise ロックファイル [$lock_status] .config/mise/global.lock -> $live_lock"
        issues=1
      fi
    elif [ ! -f "$live_lock" ]; then
      echo "差分:     mise ロックファイルが未配置です: $live_lock"
      issues=1
    elif cmp -s "$repo_lock" "$live_lock"; then
      echo "済み:     mise ロックファイル同期 ($live_lock)"
    else
      echo "差分:     mise ロックファイルに差分があります: .config/mise/global.lock -> $live_lock"
      issues=1
    fi
  elif [ -f "$live_lock" ]; then
    echo "警告:     実機に mise.lock がありますが、リポジトリの .config/mise/global.lock が未登録です ($live_lock)"
    issues=1
  else
    echo "スキップ: mise ロックファイル未作成 (.config/mise/global.lock)"
  fi

  # 2. ロックファイルの整合性検査 (オフライン実行)
  if [ -f "$live_lock" ]; then
    local lock_out lock_rc=0
    lock_out="$(MISE_OFFLINE=1 "$mise_bin" lock --global --check 2>&1)" || lock_rc=$?
    if [ "$lock_rc" -eq 0 ]; then
      echo "済み:     mise lock --global --check"
    else
      echo "差分:     mise lock --global --check で不整合が検出されました"
      [ -n "$lock_out" ] && printf '%s\n' "$lock_out" | sed 's/^/  /'
      issues=1
    fi
  fi

  # 3. 宣言済みグローバルツールの未導入検査 (オフライン実行)
  local missing_out missing_rc=0
  missing_out="$(MISE_OFFLINE=1 "$mise_bin" ls --global --missing --no-header 2>/dev/null)" || missing_rc=$?
  if [ "$missing_rc" -ne 0 ]; then
    echo "警告:     mise ls --global --missing の実行に失敗しました (exit $missing_rc)"
    issues=1
  else
    local filtered_missing
    filtered_missing="$(printf '%s\n' "$missing_out" | awk 'NF && !($1 == "Tool" && $2 == "Version")')"
    if [ -n "$filtered_missing" ]; then
      echo "警告:     mise グローバルツールに未導入項目があります (mise ls --global --missing):"
      printf '%s\n' "$filtered_missing" | sed 's/^/  /'
      issues=1
    else
      echo "済み:     mise グローバルツール (未導入なし)"
    fi
  fi

  return "$issues"
}
