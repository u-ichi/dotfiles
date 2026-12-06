#!/usr/bin/env bash
# Orca のフォント導入と、管理する設定項目だけの適用・読み取り検査。

ensure_orca_font() {
  local root_dir="${SCRIPT_DIR:-${DOTFILES_DIR:-}}"
  if ! command -v brew &>/dev/null; then
    echo "エラー: Homebrew がインストールされていません" >&2
    return 1
  fi
  local font_brewfile
  mkdir -p "$root_dir/tmp"
  font_brewfile="$(mktemp "$root_dir/tmp/orca-font.XXXXXX")"
  if ! grep -Fx "cask 'font-moralerspace-hw'" "$root_dir/Brewfile" > "$font_brewfile"; then
    rm -f "$font_brewfile"
    echo "エラー: Brewfile に font-moralerspace-hw が登録されていません" >&2
    return 1
  fi
  if ! brew bundle --file="$font_brewfile" --no-upgrade; then
    rm -f "$font_brewfile"
    return 1
  fi
  rm -f "$font_brewfile"
}

sync_orca_settings() {
  local root_dir="${SCRIPT_DIR:-${DOTFILES_DIR:-}}"
  if ! command -v python3 &>/dev/null; then
    echo "エラー: python3 がインストールされていません" >&2
    return 1
  fi
  python3 "$root_dir/scripts/apply-orca-settings.py" "$root_dir/.config/orca/settings.json" "$@"
}

# 読み取り専用で Orca フォント設定の差分を検査する（一致=0, 差分=1, スキップ/読取不能=2）
check_orca_settings() {
  local root_dir="${DOTFILES_DIR:-${SCRIPT_DIR:-}}"
  if ! command -v python3 &>/dev/null; then
    echo "スキップ: python3 が見つかりません" >&2
    return 2
  fi
  python3 "$root_dir/scripts/apply-orca-settings.py" "$root_dir/.config/orca/settings.json" --check
}
