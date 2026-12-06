#!/usr/bin/env bash
# Antigravity CLI の導入。
# ~/.gemini/antigravity-cli/settings.json は外部リポジトリ (u-ichi/gemini-config) で管理するため、
# このリポジトリでは cask の導入だけを担当する。

ensure_antigravity() {
  local brewfile_dir="${SCRIPT_DIR:-${DOTFILES_DIR:-}}"
  local antigravity_brewfile
  mkdir -p "$brewfile_dir/tmp"
  antigravity_brewfile="$(mktemp "$brewfile_dir/tmp/antigravity.XXXXXX")"
  if ! grep -Fx "cask 'antigravity-cli'" "$brewfile_dir/Brewfile" > "$antigravity_brewfile"; then
    rm -f "$antigravity_brewfile"
    echo "エラー: Brewfile に antigravity-cli が登録されていません" >&2
    return 1
  fi
  if ! brew bundle --file="$antigravity_brewfile" --no-upgrade; then
    rm -f "$antigravity_brewfile"
    return 1
  fi
  rm -f "$antigravity_brewfile"
}
