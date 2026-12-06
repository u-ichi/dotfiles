#!/usr/bin/env bash
# dotfiles 日次メンテナンス LaunchAgent の同期関数

install_dotfiles_daily_maintenance() {
  local daily_dest="$HOME/.local/bin/dotfiles-daily-maintenance"
  local cleanup_dest="$HOME/.local/bin/dotfiles-cleanup-local-disk"
  local env_file="$HOME/.config/dotfiles-maintenance/env"
  local plist_src="$DOTFILES_DIR/.config/launchd/com.u-kt.dotfiles-daily-maintenance.plist"
  local plist_dest="$HOME/Library/LaunchAgents/com.u-kt.dotfiles-daily-maintenance.plist"
  local service
  service="gui/$(id -u)/com.u-kt.dotfiles-daily-maintenance"
  local launchctl_bin="${DOTFILES_MAINTENANCE_LAUNCHCTL_BIN:-launchctl}"

  copy_item "scripts/daily-maintenance.sh" "$daily_dest"
  copy_item "scripts/cleanup-local-disk.sh" "$cleanup_dest"
  chmod 755 "$daily_dest" "$cleanup_dest"

  mkdir -p "$HOME/.config/dotfiles-maintenance" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/dotfiles"
  if [ ! -f "$env_file" ]; then
    cat > "$env_file" <<'EOF'
SLACK_BOT_TOKEN=
SLACK_CHANNEL_ID=
DOTFILES_MAINTENANCE_CODEX_PROFILE=routine
DOTFILES_MAINTENANCE_SKIP_SLACK=0
EOF
    chmod 600 "$env_file"
    echo "作成:     $env_file"
  else
    chmod 600 "$env_file" 2>/dev/null || true
    echo "済み:     $env_file"
  fi

  local rendered
  rendered="$(mktemp)"
  sed -e "s|@@HOME@@|$HOME|g" -e "s|@@DOTFILES_DIR@@|$DOTFILES_DIR|g" "$plist_src" > "$rendered"
  plutil -lint "$rendered" >/dev/null

  if [ -f "$plist_dest" ] && cmp -s "$rendered" "$plist_dest"; then
    echo "済み:     $plist_dest"
  else
    cp "$rendered" "$plist_dest"
    echo "コピー:   $plist_dest ← $plist_src"
  fi
  rm -f "$rendered"

  if command -v "$launchctl_bin" &>/dev/null; then
    "$launchctl_bin" bootout "gui/$(id -u)" "$plist_dest" 2>/dev/null || true
    if "$launchctl_bin" bootstrap "gui/$(id -u)" "$plist_dest" 2>/dev/null; then
      "$launchctl_bin" enable "$service" 2>/dev/null || true
      echo "読込:     $service"
    else
      echo "警告:     dotfiles daily maintenance LaunchAgent の読込に失敗"
      echo "          手動確認: $launchctl_bin bootstrap gui/$(id -u) $plist_dest"
    fi
  fi
}

# 読み取り専用の定期差分通知 LaunchAgent (com.u-kt.dotfiles-drift-check) を導入する
install_dotfiles_drift_check() {
  local bin_dir="${DOTFILES_LOCAL_BIN_DIR:-$HOME/.local/bin}"
  local agents_dir="${DOTFILES_LAUNCHAGENTS_DIR:-$HOME/Library/LaunchAgents}"
  local alert_dest="$bin_dir/dotfiles-drift-check-alert"
  local env_file="$HOME/.config/dotfiles-maintenance/env"
  local plist_src="$DOTFILES_DIR/.config/launchd/com.u-kt.dotfiles-drift-check.plist"
  local plist_dest="$agents_dir/com.u-kt.dotfiles-drift-check.plist"
  local service
  service="gui/$(id -u)/com.u-kt.dotfiles-drift-check"
  local launchctl_bin="${DOTFILES_MAINTENANCE_LAUNCHCTL_BIN:-launchctl}"

  mkdir -p "$bin_dir" "$HOME/.config/dotfiles-maintenance" "$agents_dir" "$HOME/Library/Logs/dotfiles"
  copy_item "scripts/drift-check-alert.sh" "$alert_dest"
  chmod 755 "$alert_dest"

  if [ ! -f "$env_file" ]; then
    cat > "$env_file" <<'EOF'
SLACK_WEBHOOK_URL=
SLACK_BOT_TOKEN=
SLACK_CHANNEL_ID=
DOTFILES_MAINTENANCE_CODEX_PROFILE=routine
DOTFILES_MAINTENANCE_SKIP_SLACK=0
EOF
    chmod 600 "$env_file"
    echo "作成:     $env_file"
  else
    chmod 600 "$env_file" 2>/dev/null || true
    echo "済み:     $env_file"
  fi

  local rendered
  rendered="$(mktemp)"
  sed -e "s|@@HOME@@|$HOME|g" -e "s|@@DOTFILES_DIR@@|$DOTFILES_DIR|g" "$plist_src" > "$rendered"
  plutil -lint "$rendered" >/dev/null

  if [ -f "$plist_dest" ] && cmp -s "$rendered" "$plist_dest"; then
    echo "済み:     $plist_dest"
  else
    cp "$rendered" "$plist_dest"
    echo "コピー:   $plist_dest ← $plist_src"
  fi
  rm -f "$rendered"

  if command -v "$launchctl_bin" &>/dev/null; then
    "$launchctl_bin" bootout "gui/$(id -u)" "$plist_dest" 2>/dev/null || true
    if "$launchctl_bin" bootstrap "gui/$(id -u)" "$plist_dest" 2>/dev/null; then
      "$launchctl_bin" enable "$service" 2>/dev/null || true
      echo "読込:     $service"
    else
      echo "警告:     dotfiles drift-check LaunchAgent の読込に失敗"
      echo "          手動確認: $launchctl_bin bootstrap gui/$(id -u) $plist_dest"
    fi
  fi
}

# 読み取り専用で定期差分通知スクリプト・plist の整合を検査する（一致=0, 差分/片欠落=1, 未導入=2）
check_dotfiles_drift_alert() {
  local root_dir="${DOTFILES_DIR:-${SCRIPT_DIR:-}}"
  local bin_dir="${DOTFILES_LOCAL_BIN_DIR:-$HOME/.local/bin}"
  local agents_dir="${DOTFILES_LAUNCHAGENTS_DIR:-$HOME/Library/LaunchAgents}"
  local alert_src="$root_dir/scripts/drift-check-alert.sh"
  local alert_dest="$bin_dir/dotfiles-drift-check-alert"
  local plist_src="$root_dir/.config/launchd/com.u-kt.dotfiles-drift-check.plist"
  local plist_dest="$agents_dir/com.u-kt.dotfiles-drift-check.plist"

  if [ ! -e "$alert_dest" ] && [ ! -e "$plist_dest" ]; then
    echo "スキップ: dotfiles drift-check LaunchAgent は未導入 (導入: ./install.sh drift-check)"
    return 2
  fi

  local drifted=0
  if [ ! -f "$alert_dest" ]; then
    echo "欠落:     $alert_dest"
    drifted=1
  elif ! cmp -s "$alert_src" "$alert_dest"; then
    echo "差分:     $alert_dest (管理ファイルと不一致)"
    drifted=1
  elif [ ! -x "$alert_dest" ]; then
    echo "差分:     $alert_dest (実行権限なし)"
    drifted=1
  else
    echo "済み:     $alert_dest"
  fi

  if [ ! -f "$plist_dest" ]; then
    echo "欠落:     $plist_dest"
    drifted=1
  elif ! sed -e "s|@@HOME@@|$HOME|g" -e "s|@@DOTFILES_DIR@@|$root_dir|g" "$plist_src" | cmp -s - "$plist_dest"; then
    echo "差分:     $plist_dest (テンプレート展開結果と不一致)"
    drifted=1
  else
    echo "済み:     $plist_dest"
  fi

  return "$drifted"
}
