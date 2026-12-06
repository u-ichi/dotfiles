#!/usr/bin/env bash
# dotfiles 同期スクリプト（初回セットアップ + 日常更新）

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/lib/permissions.sh"
source "$SCRIPT_DIR/lib/copy.sh"
source "$SCRIPT_DIR/lib/defaults.sh"
source "$SCRIPT_DIR/lib/docker.sh"
source "$SCRIPT_DIR/lib/aws.sh"
source "$SCRIPT_DIR/lib/terraform.sh"
source "$SCRIPT_DIR/lib/node.sh"
source "$SCRIPT_DIR/lib/herdr.sh"
source "$SCRIPT_DIR/lib/gws.sh"
source "$SCRIPT_DIR/lib/python.sh"
source "$SCRIPT_DIR/lib/playwright.sh"
source "$SCRIPT_DIR/lib/maintenance.sh"
source "$SCRIPT_DIR/lib/backlog.sh"
source "$SCRIPT_DIR/lib/orca.sh"
source "$SCRIPT_DIR/lib/antigravity.sh"
source "$SCRIPT_DIR/lib/admin.sh"

MODE="${1:-all}"

update_npm_globals() {
  local npmfile="$SCRIPT_DIR/Npmfile"
  local npm_cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/npm"

  if [ -f "$npmfile" ] && command -v npm &>/dev/null; then
    echo "--- npm グローバルパッケージ ---"
    mkdir -p "$npm_cache_dir"
    while IFS= read -r pkg || [ -n "$pkg" ]; do
      [[ -z "$pkg" || "$pkg" =~ ^# ]] && continue
      echo "更新: $pkg"
      npm --cache "$npm_cache_dir" install -g "$pkg@latest"
    done < "$npmfile"
    echo ""
  fi
}

# Brewfileに登録した非公式formulaだけを信頼対象にする。
trust_brewfile_formulas() {
  local formula
  while IFS= read -r formula; do
    brew trust --formula "$formula"
  done < <(sed -n "s/^brew '\([^']*\/[^']*\/[^']*\)'$/\1/p" "$1")
}

sync_homebrew() {
  if ! command -v brew &>/dev/null; then
    echo "エラー: Homebrew がインストールされていません"
    echo "https://brew.sh/ からインストールしてください"
    exit 1
  fi

  echo "--- Homebrew ---"
  brew update
  # 個人 tap (u-ichi/tap) を trust リストに登録する。
  # `HOMEBREW_REQUIRE_TAP_TRUST` が有効な環境では未 trust の cask が
  # `brew bundle` 実行時に Error を吐いて処理全体を中断するため。
  # `brew trust` は idempotent (既に trusted なら何もしない)。
  brew trust --tap u-ichi/tap 2>/dev/null || true

  trust_brewfile_formulas "$SCRIPT_DIR/Brewfile"

  # インストーラ形式の cask は導入・更新で sudo を求めるため外し、./install.sh sudo に任せる
  tap_brewfile_taps "$SCRIPT_DIR/Brewfile"
  local admin_casks=()
  local cask
  while IFS= read -r cask; do
    admin_casks+=("$cask")
  done < <(list_admin_casks "$SCRIPT_DIR/Brewfile")
  mkdir -p "$SCRIPT_DIR/tmp"
  local brewfile
  brewfile="$(mktemp "$SCRIPT_DIR/tmp/brew-all.XXXXXX")"
  # 初回は macOS 標準の Bash 3.2 で動くため、空配列でも unbound にならない形で展開する
  write_brewfile_without_casks "$SCRIPT_DIR/Brewfile" "$brewfile" ${admin_casks[@]+"${admin_casks[@]}"}
  brew bundle --file="$brewfile"
  rm -f "$brewfile"
  report_missing_admin_casks ${admin_casks[@]+"${admin_casks[@]}"}
  brew cleanup
  echo ""
}

# Homebrew Cask の codex バイナリは quarantine + notarization 未対応で
# macOS 26 Tahoe の Gatekeeper が _dyld_start でハングする (openai/codex#17447)。
# in-place の xattr -cr / codesign では解消しない (quarantine DB が path を記憶)。
# コピー + xattr クリア + ad-hoc 再署名で回避する。
fix_codex_quarantine() {
  local brew_link="/opt/homebrew/bin/codex"
  [[ -e "$brew_link" ]] || return 0

  local real_bin
  real_bin="$(readlink "$brew_link" 2>/dev/null || true)"
  [[ "$real_bin" == "$HOME/.local/bin/codex" ]] && {
    echo "済み:     codex quarantine 対策"
    return 0
  }

  local cask_bin
  cask_bin="$(realpath "$brew_link" 2>/dev/null || true)"
  [[ -x "$cask_bin" ]] || return 0

  local cask_dir
  cask_dir="$(dirname "$cask_bin")"
  if ! xattr -l "$cask_dir" 2>/dev/null | grep -q 'com.apple.quarantine'; then
    echo "済み:     codex quarantine なし"
    return 0
  fi

  echo "修正:     codex quarantine 対策 (Caskroom → ~/.local/bin)"
  mkdir -p "$HOME/.local/bin"
  cp "$cask_bin" "$HOME/.local/bin/codex"
  xattr -c "$HOME/.local/bin/codex" 2>/dev/null || true
  codesign --force --sign - "$HOME/.local/bin/codex" 2>/dev/null || true
  chmod +x "$HOME/.local/bin/codex"
  ln -sf "$HOME/.local/bin/codex" "$brew_link"
  echo "          $brew_link → $HOME/.local/bin/codex"
}

sync_fish_files() {
  for entry in "${COPY_ENTRIES[@]}"; do
    local src="${entry%%:*}"
    local dest="${entry#*:}"
    if [[ "$src" == .config/fish/* ]]; then
      copy_item "$src" "$dest"
    fi
  done
}

sync_vscode_files() {
  copy_item \
    ".config/vscode/settings.json" \
    "$HOME/Library/Application Support/Code/User/settings.json"
}

sync_vscode_extensions() {
  local vscodefile="$SCRIPT_DIR/Vscodefile"

  if ! command -v code &>/dev/null; then
    echo "スキップ: Visual Studio Code がインストールされていません"
    return
  fi

  while IFS= read -r extension || [ -n "$extension" ]; do
    [[ -z "$extension" || "$extension" =~ ^# ]] && continue
    echo "導入:     $extension"
    code --install-extension "$extension"
  done < "$vscodefile"
}

# Karabiner-Elements は ~/.config/karabiner を FSEvents で監視し karabiner.json の変更を
# 自動 reload するが、公式 docs によれば (1) 親ディレクトリを作り直すと監視が外れる、
# (2) karabiner.json を symlink にすると検知しない、という制約がある。install.sh のコピーは
# 親 dir 再作成やバックアップ mv を挟むことがあり監視が外れ得るため、コピー後に
# console_user_server を明示再起動して確実に再読み込みさせる。
# 参考: https://karabiner-elements.pqrs.org/docs/manual/misc/configuration-file-path/
reload_karabiner() {
  local label=""
  # Karabiner-Elements v17 以降はプロセス名・LaunchAgent 名が変わっているため新旧両対応にする
  if pgrep -qf 'Karabiner-Console-User-Server'; then
    label="org.pqrs.service.agent.Karabiner-Console-User-Server-v3"
  elif pgrep -qf 'karabiner_console_user_server'; then
    label="org.pqrs.service.agent.karabiner_console_user_server"
  else
    echo "スキップ: Karabiner 未起動 (次回 Karabiner 起動時に反映)"
    return 0
  fi
  echo "再読込:   Karabiner ($label) を再起動"
  launchctl kickstart -k "gui/$(id -u)/$label" 2>/dev/null \
    || echo "  警告: 再起動に失敗。Karabiner-Elements を手動で再起動してください"
}

# karabiner.json をコピーし、内容が変わったときだけ Karabiner を reload する。
sync_karabiner() {
  local dest_json="$HOME/.config/karabiner/karabiner.json"
  local before="" after=""
  [ -f "$dest_json" ] && before="$(shasum "$dest_json" 2>/dev/null | awk '{print $1}')"

  copy_item ".config/karabiner" "$HOME/.config/karabiner"

  [ -f "$dest_json" ] && after="$(shasum "$dest_json" 2>/dev/null | awk '{print $1}')"

  if [ "$before" != "$after" ]; then
    reload_karabiner
  else
    echo "済み:     Karabiner 設定変更なし (reload 不要)"
  fi
}

restore_fisher_plugins() {
  echo "--- Fisher ---"
  if command -v fish &>/dev/null; then
    if fish -c "type -q fisher" 2>/dev/null; then
      echo "更新:     Fisher プラグイン"
      fish -c "fisher update"
    else
      echo "インストール: Fisher + プラグイン"
      fish -c "curl -sL https://raw.githubusercontent.com/jorgebucaran/fisher/main/functions/fisher.fish | source && fisher update"
    fi
  else
    echo "スキップ: fish がインストールされていません"
  fi
  echo ""
}

# 指定したformula・caskだけをBrewfileから適用する。
if [ "$MODE" = "brew" ]; then
  shift
  if [ "$#" -eq 0 ]; then
    echo "使い方: $0 brew <Brewfileに登録したformula・cask>..." >&2
    exit 1
  fi
  mkdir -p "$SCRIPT_DIR/tmp"
  selected_brewfile="$(mktemp "$SCRIPT_DIR/tmp/brew-selected.XXXXXX")"
  trap 'rm -f "$selected_brewfile"' EXIT
  grep '^cask_args ' "$SCRIPT_DIR/Brewfile" > "$selected_brewfile" || true
  for package in "$@"; do
    if ! grep -Fx -e "brew '$package'" -e "cask '$package'" "$SCRIPT_DIR/Brewfile" >> "$selected_brewfile"; then
      echo "エラー: Brewfile に $package が登録されていません" >&2
      exit 1
    fi
  done
  trust_brewfile_formulas "$selected_brewfile"
  brew bundle --file="$selected_brewfile" --no-upgrade
  exit 0
fi

# 管理者権限が要る導入だけを実行する（パスワードは最初の 1 回だけ求める）
if [ "$MODE" = "sudo" ]; then
  run_admin_tasks "$SCRIPT_DIR/Brewfile"
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "antigravity" ]; then
  ensure_antigravity
  sync_antigravity_settings
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "orca" ]; then
  echo "=== Orca フォント・設定同期 ==="
  ensure_orca_font
  sync_orca_settings
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "herdr" ]; then
  echo "=== Herdr plugin 同期 ==="
  ensure_herdr
  sync_herdr_files
  sync_herdr_plugins
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "gws" ]; then
  echo "=== Google Workspace CLI 同期 ==="
  update_gws
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "python" ]; then
  ensure_python_tools
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "node" ]; then
  ensure_node_versions
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "npm" ]; then
  update_npm_globals
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "backlog" ]; then
  ensure_backlog_head
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "playwright" ]; then
  update_npm_globals
  ensure_playwright_chromium
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "vscode" ]; then
  echo "=== Visual Studio Code 設定同期 ==="
  sync_vscode_files
  sync_vscode_extensions
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "fish" ]; then
  echo "=== Fish 設定同期 ==="
  echo "--- Fish 設定ファイルコピー ---"
  sync_fish_files
  echo ""
  restore_fisher_plugins
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "karabiner" ]; then
  echo "=== Karabiner 設定同期 ==="
  sync_karabiner
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "defaults" ]; then
  echo "=== macOS defaults 設定同期 ==="
  apply_defaults
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "docker" ]; then
  echo "=== Docker 設定同期 ==="
  ensure_docker_autostart
  install_docker_disk_maintenance
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "maintenance" ]; then
  echo "=== 日次メンテナンス設定同期 ==="
  install_dotfiles_daily_maintenance
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "spotlight" ]; then
  echo "=== Spotlight 除外設定 ==="
  install_disable_spotlight_indexing
  apply_spotlight_never_index
  echo "完了しました"
  exit 0
fi

if [ "$MODE" != "all" ]; then
  echo "エラー: 未知の MODE です: $MODE"
  echo "利用可能: all, sudo, brew, antigravity, orca, herdr, gws, python, node, npm, backlog, playwright, vscode, fish, karabiner, defaults, docker, maintenance, spotlight"
  exit 1
fi

echo "=== dotfiles 同期 ==="
echo ""

# === 旧 Git config リンク移行 ===
cleanup_legacy_git_config_symlink
echo ""

# === ファイル権限 ===
echo "--- ファイル権限の修復 ---"
fix_permissions
echo "完了"
echo ""

# === Homebrew ===
sync_homebrew
sync_antigravity_settings

# === Orca (起動中なら終了後の適用方法を表示) ===
sync_orca_settings --allow-skip

# === Codex quarantine 対策 ===
echo "--- Codex CLI ---"
fix_codex_quarantine
echo ""

# === 設定ファイルコピー ===
echo "--- 設定ファイルコピー ---"
sync_files
echo ""

# === Visual Studio Code extensions ===
echo "--- Visual Studio Code 拡張 ---"
sync_vscode_extensions
echo ""

# === Karabiner (コピー + 変更時のみ明示 reload) ===
echo "--- Karabiner ---"
sync_karabiner
echo ""

# === Git ローカル設定 ===
echo "--- Git ローカル設定 ---"
GIT_LOCAL="$HOME/.config/git/config.local"
if [ -f "$GIT_LOCAL" ]; then
  echo "済み:     $GIT_LOCAL"
else
  echo "Git のユーザー情報を設定します"
  read -rp "  名前: " git_name
  read -rp "  メール: " git_email
  mkdir -p "$(dirname "$GIT_LOCAL")"
  cat > "$GIT_LOCAL" <<EOF
[user]
	name = $git_name
	email = $git_email
EOF
  echo "作成:     $GIT_LOCAL"
fi
echo ""

# === AWS config ===
echo "--- AWS config ---"
assemble_aws_config
echo ""

# === Google Workspace CLI ===
echo "--- Google Workspace CLI ---"
update_gws
echo ""

# === Claude Code (ネイティブインストーラー) ===
echo "--- Claude Code ---"
if command -v claude &>/dev/null; then
  echo "済み:     claude ($(claude --version 2>/dev/null || echo '不明'))"
else
  echo "インストール: Claude Code"
  tmpfile="$(mktemp)"
  curl -fsSL https://claude.ai/install.sh -o "$tmpfile"
  echo "ダウンロード完了: $tmpfile"
  bash "$tmpfile"
  rm -f "$tmpfile"
fi

# === Grok Build CLI (xAI のコーディングエージェント、ネイティブインストーラー) ===
# Homebrew formula が無いため公式 install.sh を使う。バイナリは ~/.grok/bin/ に配置され、
# ~/.local/bin/grok に symlink される (~/.local/bin は既に fish PATH に含まれる)。
# installer は zsh の PATH も自動追記する。初回 `grok` 起動時にブラウザ認証、
# 非対話環境では XAI_API_KEY 環境変数で API key を渡す。
echo "--- Grok Build ---"
if command -v grok &>/dev/null; then
  echo "済み:     grok ($(grok --version 2>/dev/null || echo '不明'))"
else
  echo "インストール: Grok Build"
  tmpfile="$(mktemp)"
  curl -fsSL https://x.ai/cli/install.sh -o "$tmpfile"
  echo "ダウンロード完了: $tmpfile"
  bash "$tmpfile"
  rm -f "$tmpfile"
fi

# === Herdr + plugin ===
echo "--- Herdr ---"
ensure_herdr
sync_herdr_plugins_for_all
echo ""

# === mkcert (ローカル TLS 証明書) ===
echo "--- mkcert ---"
if command -v mkcert &>/dev/null; then
  echo "済み:     mkcert"
else
  echo "インストール: mkcert"
  brew install mkcert
fi
# ローカル CA のシステム登録は sudo が要るため ./install.sh sudo で行う
if mkcert_ca_installed; then
  echo "済み:     mkcert ローカル CA"
else
  echo "スキップ: mkcert ローカル CA は未登録。./install.sh sudo で登録する"
fi

# === Terraform (tfenv) ===
echo "--- Terraform ---"
ensure_terraform_latest
echo ""

# === Node.js の版 (mise) ===
ensure_node_versions

# === npm グローバルパッケージ ===
update_npm_globals
ensure_playwright_chromium

# === Backlog.md ===
ensure_backlog_head

# === Python automation packages ===
ensure_python_tools

restore_fisher_plugins

# === macOS defaults ===
echo "--- macOS defaults ---"
apply_defaults
echo ""

# === Spotlight 除外 ===
echo "--- Spotlight 除外 ---"
install_disable_spotlight_indexing
apply_spotlight_never_index
echo ""

# === アプリケーション設定 ===
echo "--- アプリケーション設定 ---"
ensure_docker_autostart
install_docker_disk_maintenance
echo ""

# 日次メンテナンス LaunchAgent は停止中のため自動登録しない (登録は ./install.sh maintenance で明示的に行う)

echo "完了しました"
echo "以降も ./install.sh で設定ファイルコピーとパッケージを同期してください"
