#!/usr/bin/env bash
# Docker Desktop 設定の適用・読み取り検査関数

# Docker Desktop の AutoStart を有効化する
# 設定ファイル: ~/Library/Group Containers/group.com.docker/settings-store.json
ensure_docker_autostart() {
  local settings_file="$HOME/Library/Group Containers/group.com.docker/settings-store.json"

  if [ ! -f "$settings_file" ]; then
    echo "スキップ: Docker Desktop がインストールされていません"
    return 0
  fi

  local current
  current="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1], encoding="utf-8")).get("AutoStart", False))' "$settings_file")"

  if [ "$current" = "True" ]; then
    echo "済み:     Docker Desktop AutoStart"
  else
    echo "設定:     Docker Desktop AutoStart = true"
    python3 - "$settings_file" <<'PY'
import json
import pathlib
import sys

p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text(encoding="utf-8"))
d["AutoStart"] = True
p.write_text(json.dumps(d, indent=2) + "\n", encoding="utf-8")
PY
  fi
}

docker_maintenance_uses_hermes() {
  local hosts="$HOME/agent/projects/agent-host/references/hosts.tsv"
  [ -f "$hosts" ] || return 1
  awk -F '\t' -v host="$(hostname -s)" '$1 == host && $2 == "yes" { found = 1 } END { exit !found }' "$hosts"
}

install_docker_disk_maintenance() {
  local script_dest="$HOME/.local/bin/docker-disk-maintenance"
  local plist_src="$DOTFILES_DIR/.config/launchd/com.u-kt.docker-disk-maintenance.plist"
  local plist_dest="$HOME/Library/LaunchAgents/com.u-kt.docker-disk-maintenance.plist"
  local service
  service="gui/$(id -u)/com.u-kt.docker-disk-maintenance"

  copy_item "scripts/docker-disk-maintenance.sh" "$script_dest"
  chmod 755 "$script_dest"

  if docker_maintenance_uses_hermes; then
    [ -f "$plist_dest" ] || return 0
    if ! launchctl bootout "gui/$(id -u)" "$plist_dest" 2>/dev/null && launchctl print "$service" &>/dev/null; then
      echo "エラー:   $service の登録を解除できませんでした" >&2
      return 1
    fi
    rm "$plist_dest"
    echo "削除:     $plist_dest (Hermes の cron から起動)"
    return 0
  fi

  mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/dotfiles"

  local rendered
  rendered="$(mktemp)"
  sed "s|@@HOME@@|$HOME|g" "$plist_src" > "$rendered"
  plutil -lint "$rendered" >/dev/null

  if [ -f "$plist_dest" ] && cmp -s "$rendered" "$plist_dest"; then
    echo "済み:     $plist_dest"
  else
    cp "$rendered" "$plist_dest"
    echo "コピー:   $plist_dest ← $plist_src"
  fi
  rm -f "$rendered"

  if command -v launchctl &>/dev/null; then
    launchctl bootout "gui/$(id -u)" "$plist_dest" 2>/dev/null || true
    if launchctl bootstrap "gui/$(id -u)" "$plist_dest" 2>/dev/null; then
      launchctl enable "$service" 2>/dev/null || true
      echo "読込:     $service"
    else
      echo "警告:     Docker disk maintenance LaunchAgent の読込に失敗"
      echo "          手動確認: launchctl bootstrap gui/$(id -u) $plist_dest"
    fi
  fi
}

# 読み取り専用で Docker Desktop AutoStart・メンテナンススクリプト・LaunchAgent plist を検査する
# 戻り値: 一致=0, 差分/欠落=1, スキップ/読取不能=2
check_docker_settings() {
  local root_dir="${DOTFILES_DIR:-${SCRIPT_DIR:-}}"
  local settings_file="$HOME/Library/Group Containers/group.com.docker/settings-store.json"
  local bin_dir="${DOTFILES_LOCAL_BIN_DIR:-$HOME/.local/bin}"
  local agents_dir="${DOTFILES_LAUNCHAGENTS_DIR:-$HOME/Library/LaunchAgents}"
  local script_src="$root_dir/scripts/docker-disk-maintenance.sh"
  local script_dest="$bin_dir/docker-disk-maintenance"
  local plist_src="$root_dir/.config/launchd/com.u-kt.docker-disk-maintenance.plist"
  local plist_dest="$agents_dir/com.u-kt.docker-disk-maintenance.plist"

  local drifted=0
  local autostart_skipped=0

  # 1. Docker Desktop AutoStart
  if [ ! -f "$settings_file" ]; then
    autostart_skipped=1
    echo "スキップ: Docker Desktop 設定ファイルがありません ($settings_file)"
  else
    local current=""
    if ! current="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1], encoding="utf-8")).get("AutoStart", False))' "$settings_file" 2>/dev/null)"; then
      echo "警告:     Docker Desktop 設定ファイルを読み取れません: $settings_file" >&2
      return 2
    fi
    if [ "$current" = "True" ]; then
      echo "済み:     Docker Desktop AutoStart"
    else
      echo "差分:     Docker Desktop AutoStart (期待=True, 実際=$current)"
      drifted=1
    fi
  fi

  # 2. docker-disk-maintenance スクリプト
  if [ ! -f "$script_dest" ]; then
    echo "欠落:     $script_dest"
    drifted=1
  elif ! cmp -s "$script_src" "$script_dest"; then
    echo "差分:     $script_dest (管理ファイルと不一致)"
    drifted=1
  elif [ ! -x "$script_dest" ]; then
    echo "差分:     $script_dest (実行権限なし)"
    drifted=1
  else
    echo "済み:     $script_dest"
  fi

  # 3. LaunchAgent plist
  if docker_maintenance_uses_hermes; then
    if [ -f "$plist_dest" ]; then
      echo "差分:     $plist_dest (Hermes の cron から起動するため不要)"
      drifted=1
    fi
  elif [ ! -f "$plist_dest" ]; then
    echo "欠落:     $plist_dest"
    drifted=1
  else
    local rendered_match=0
    if sed "s|@@HOME@@|$HOME|g" "$plist_src" | cmp -s - "$plist_dest"; then
      rendered_match=1
    fi
    if [ "$rendered_match" -eq 1 ]; then
      echo "済み:     $plist_dest"
    else
      echo "差分:     $plist_dest (テンプレート展開結果と不一致)"
      drifted=1
    fi
  fi

  if [ "$drifted" -eq 1 ]; then
    return 1
  fi
  if [ "$autostart_skipped" -eq 1 ]; then
    return 2
  fi
  return 0
}
