#!/usr/bin/env bash
# dotfiles 同期スクリプト（初回セットアップ + 日常更新）

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/lib/permissions.sh"
source "$SCRIPT_DIR/lib/copy.sh"
source "$SCRIPT_DIR/lib/defaults.sh"
source "$SCRIPT_DIR/lib/docker.sh"
source "$SCRIPT_DIR/lib/aws.sh"
source "$SCRIPT_DIR/lib/mise.sh"
source "$SCRIPT_DIR/lib/herdr.sh"
source "$SCRIPT_DIR/lib/edgewise.sh"
source "$SCRIPT_DIR/lib/python.sh"
source "$SCRIPT_DIR/lib/playwright.sh"
source "$SCRIPT_DIR/lib/maintenance.sh"
source "$SCRIPT_DIR/lib/backlog.sh"
source "$SCRIPT_DIR/lib/orca.sh"
source "$SCRIPT_DIR/lib/antigravity.sh"
source "$SCRIPT_DIR/lib/admin.sh"
source "$SCRIPT_DIR/lib/doctor.sh"

# 利用可能な MODE と説明の一覧（usage・バリデーション・lint の基準）
INSTALL_MODES=(
  "all:全設定の同期とパッケージ更新（sudo・maintenance・drift-check を除く）"
  "check:設定・ツール・LaunchAgent の差分と健全性を読み取り専用で検査 [--summary]"
  "doctor:check の別名 [--summary]"
  "diff:管理対象ファイルの差分 (diff -u) を表示 [filter]"
  "pull:実機の設定ファイルをリポジトリへ逆同期 <target>..."
  "config:指定グループの設定ファイルのみコピー（引数なしで一覧表示）[group...]"
  "drift-check:読み取り専用の日次ドリフト通知 LaunchAgent を登録"
  "sudo:管理者権限が要る cask と mkcert ローカル CA を導入"
  "brew:Brewfile 登録済みの formula・cask・mas を個別導入 <pkg>..."
  "antigravity:Antigravity CLI の導入と u-ichi/gemini-config からの設定同期"
  "orca:Orca フォント・設定を同期"
  "edgewise:Edgewise を固定した commit からビルドして署名・導入 (明示導入のみ)"
  "herdr:Herdr 本体・設定・plugin を同期"
  "mise:mise グローバルツール・言語ランタイムを同期 [--upgrade [--write-lock]]"
  "python:Python 自動化パッケージを同期"
  "npm:npm グローバルパッケージを更新"
  "backlog:Backlog.md を同期"
  "playwright:Playwright Chromium を同期"
  "vscode:VS Code 設定・拡張を同期"
  "fish:Fish 設定・Fisher plugin を同期"
  "karabiner:Karabiner 設定を同期して再読込"
  "defaults:macOS defaults 設定を適用"
  "docker:Docker 自動起動・ディスク保守を設定"
  "maintenance:日次メンテナンス LaunchAgent を登録"
  "spotlight:Spotlight 除外スクリプトを配布しマーカーを適用"
)

is_known_mode() {
  local target="$1"
  local entry name
  for entry in "${INSTALL_MODES[@]}"; do
    name="${entry%%:*}"
    if [ "$name" = "$target" ]; then
      return 0
    fi
  done
  return 1
}

print_usage() {
  local entry name desc
  echo "使い方: $0 [MODE] [ARGS...] [--force]"
  echo ""
  echo "オプション:"
  echo "  --force      ローカル変更がある設定ファイルも確認なしで上書きする (DOTFILES_FORCE=1)"
  echo "  -h, --help   このヘルプを表示する"
  echo ""
  echo "利用可能な MODE:"
  for entry in "${INSTALL_MODES[@]}"; do
    name="${entry%%:*}"
    desc="${entry#*:}"
    printf '  %-14s %s\n' "$name" "$desc"
  done
}

# --force は位置を問わず受け付け、残りを MODE と MODE_ARGS に分解する
DOTFILES_FORCE="${DOTFILES_FORCE:-0}"
POSITIONAL_ARGS=()
for arg in "$@"; do
  case "$arg" in
    --force)
      DOTFILES_FORCE=1
      ;;
    *)
      POSITIONAL_ARGS+=("$arg")
      ;;
  esac
done
export DOTFILES_FORCE

if [ "${#POSITIONAL_ARGS[@]}" -eq 0 ]; then
  MODE="all"
  MODE_ARGS=()
else
  MODE="${POSITIONAL_ARGS[0]}"
  if [ "${#POSITIONAL_ARGS[@]}" -gt 1 ]; then
    MODE_ARGS=("${POSITIONAL_ARGS[@]:1}")
  else
    MODE_ARGS=()
  fi
fi

if [ "$MODE" = "--help" ] || [ "$MODE" = "-h" ]; then
  print_usage
  exit 0
fi

if ! is_known_mode "$MODE"; then
  echo "エラー: 未知の MODE です: $MODE" >&2
  print_usage >&2
  exit 1
fi

configure_git_hooks() {
  if [ -d "$SCRIPT_DIR/.git" ] || [ -f "$SCRIPT_DIR/.git" ]; then
    local current_hooks_path
    current_hooks_path="$(git -C "$SCRIPT_DIR" config --local --get core.hooksPath 2>/dev/null || true)"
    if [ "$current_hooks_path" = "hooks" ]; then
      echo "済み:     git core.hooksPath = hooks"
    else
      git -C "$SCRIPT_DIR" config --local core.hooksPath hooks
      echo "設定:     git core.hooksPath = hooks"
    fi
  fi
}

# 指定ディレクトリを重複なく PATH の先頭へ配置する (Bash 3.2 互換・空白パス安全)
_prepend_path_dir() {
  local dir="$1"
  local rest="${PATH:-}"
  local cleaned="" entry
  while [ -n "$rest" ]; do
    case "$rest" in
      *:*)
        entry="${rest%%:*}"
        rest="${rest#*:}"
        ;;
      *)
        entry="$rest"
        rest=""
        ;;
    esac
    [ -z "$entry" ] && continue
    [ "$entry" = "$dir" ] && continue
    if [ -n "$cleaned" ]; then
      cleaned="$cleaned:$entry"
    else
      cleaned="$entry"
    fi
  done
  if [ -n "$cleaned" ]; then
    PATH="$dir:$cleaned"
  else
    PATH="$dir"
  fi
  export PATH
}

# mise shims と npm グローバル配置先を現在のプロセス PATH / NODE_PATH へ反映する。
# 同一プロセス内の後続処理や launchd 経由の実行でも、シェル再起動なしで
# mise 管理バイナリ・npm グローバル CLI を参照できるようにする。
# オプション: --existing-only (読み取り専用検査向けに既存ディレクトリのみ追加)
ensure_mise_runtime_path() {
  local existing_only=0
  if [ "${1:-}" = "--existing-only" ]; then
    existing_only=1
  fi

  local mise_shims="${MISE_DATA_DIR:-$HOME/.local/share/mise}/shims"
  local npm_global_bin="$HOME/.local/share/npm-global/bin"
  local npm_global_lib="$HOME/.local/share/npm-global/lib/node_modules"

  # npm-global/bin → mise/shims の順に先頭へ積むことで
  # mise/shims -> npm-global/bin -> 既存 PATH の優先順を維持する
  if [ "$existing_only" -eq 0 ] || [ -d "$npm_global_bin" ]; then
    _prepend_path_dir "$npm_global_bin"
  fi
  if [ "$existing_only" -eq 0 ] || [ -d "$mise_shims" ]; then
    _prepend_path_dir "$mise_shims"
  fi

  if [ "$existing_only" -eq 0 ] || [ -d "$npm_global_lib" ]; then
    case ":${NODE_PATH:-}:" in
      *":$npm_global_lib:"*) ;;
      *)
        if [ -n "${NODE_PATH:-}" ]; then
          export NODE_PATH="$npm_global_lib:$NODE_PATH"
        else
          export NODE_PATH="$npm_global_lib"
        fi
        ;;
    esac
  fi
}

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

# Brewfile に登録した非公式 formula だけを信頼対象にする。
trust_brewfile_formulas() {
  local formula
  while IFS= read -r formula; do
    [ -z "$formula" ] && continue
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
  trust_brewfile_casks "$SCRIPT_DIR/Brewfile"

  # インストーラ形式の cask は導入・更新で sudo を求めるため外し、./install.sh sudo に任せる
  tap_brewfile_taps "$SCRIPT_DIR/Brewfile"
  local admin_casks=()
  local cask
  local admin_output
  if ! admin_output="$(list_admin_casks "$SCRIPT_DIR/Brewfile")"; then
    echo "エラー: 管理者権限が要る cask の判定に失敗しました" >&2
    return 1
  fi
  while IFS= read -r cask; do
    [ -n "$cask" ] && admin_casks+=("$cask")
  done <<< "$admin_output"
  mkdir -p "$SCRIPT_DIR/tmp"
  local brewfile
  brewfile="$(mktemp "$SCRIPT_DIR/tmp/brew-all.XXXXXX")"
  # 初回は macOS 標準の Bash 3.2 で動くため、空配列でも unbound にならない形で展開する
  write_brewfile_without_casks "$SCRIPT_DIR/Brewfile" "$brewfile" ${admin_casks[@]+"${admin_casks[@]}"}
  local bundle_rc=0
  if ! brew bundle --file="$brewfile"; then
    bundle_rc=1
    echo "警告:     brew bundle の一部が失敗しました（後続の同期は継続します）" >&2
  fi
  rm -f "$brewfile"
  report_admin_cask_status ${admin_casks[@]+"${admin_casks[@]}"}
  brew cleanup
  echo ""
  return "$bundle_rc"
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
  if ! grep -q 'com.apple.quarantine' < <(xattr -l "$cask_dir" 2>/dev/null); then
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
  sync_copy_group fish
}

sync_vscode_files() {
  sync_copy_group vscode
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
  local before="" after="" copy_rc=0
  [ -f "$dest_json" ] && before="$(shasum "$dest_json" 2>/dev/null | awk '{print $1}')"

  copy_item ".config/karabiner" "$HOME/.config/karabiner" || copy_rc=$?

  [ -f "$dest_json" ] && after="$(shasum "$dest_json" 2>/dev/null | awk '{print $1}')"

  if [ "$before" != "$after" ]; then
    reload_karabiner
  elif [ "$copy_rc" -eq 0 ]; then
    echo "済み:     Karabiner 設定変更なし (reload 不要)"
  fi
  return "$copy_rc"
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

# === 個別 MODE ディスパッチ ===

if [ "$MODE" = "check" ]; then
  ensure_mise_runtime_path --existing-only
  check_rc=0
  run_dotfiles_check ${MODE_ARGS[@]+"${MODE_ARGS[@]}"} || check_rc=$?
  exit "$check_rc"
fi

if [ "$MODE" = "doctor" ]; then
  ensure_mise_runtime_path --existing-only
  doctor_rc=0
  run_dotfiles_check ${MODE_ARGS[@]+"${MODE_ARGS[@]}"} || doctor_rc=$?
  exit "$doctor_rc"
fi

if [ "$MODE" = "diff" ]; then
  diff_rc=0
  diff_copy_files ${MODE_ARGS[@]+"${MODE_ARGS[@]}"} || diff_rc=$?
  exit "$diff_rc"
fi

if [ "$MODE" = "pull" ]; then
  if [ "${#MODE_ARGS[@]}" -eq 0 ]; then
    echo "使い方: $0 pull <グループ名 | リポジトリ相対パス | 配置先パス>..." >&2
    exit 1
  fi
  pull_rc=0
  for target in "${MODE_ARGS[@]}"; do
    pull_copy_target "$target" || pull_rc=1
  done
  exit "$pull_rc"
fi

if [ "$MODE" = "config" ]; then
  if [ "${#MODE_ARGS[@]}" -eq 0 ]; then
    echo "利用可能な設定グループ:"
    list_copy_groups | sed 's/^/  /'
    exit 0
  fi
  config_rc=0
  for group in "${MODE_ARGS[@]}"; do
    sync_copy_group "$group" || config_rc=1
  done
  exit "$config_rc"
fi

if [ "$MODE" = "drift-check" ]; then
  echo "=== 日次ドリフト通知 LaunchAgent 設定同期 ==="
  install_dotfiles_drift_check
  echo "完了しました"
  exit 0
fi

# 指定した formula・cask だけを Brewfile から適用する。
if [ "$MODE" = "brew" ]; then
  if [ "${#MODE_ARGS[@]}" -eq 0 ]; then
    echo "使い方: $0 brew <Brewfileに登録したformula・cask・masのアプリ名>..." >&2
    exit 1
  fi
  mkdir -p "$SCRIPT_DIR/tmp"
  selected_brewfile="$(mktemp "$SCRIPT_DIR/tmp/brew-selected.XXXXXX")"
  trap 'rm -f "$selected_brewfile"' EXIT
  grep -E '^(cask_args|tap) ' "$SCRIPT_DIR/Brewfile" > "$selected_brewfile" || true
  for package in "${MODE_ARGS[@]}"; do
    # App Store のアプリは mas 行のアプリ名で指定する（例: ./install.sh brew 'Mouse Hider'）
    if ! grep -Fx -e "brew '$package'" -e "cask '$package'" "$SCRIPT_DIR/Brewfile" >> "$selected_brewfile" &&
      ! grep -E "^mas '[^']+', id: [0-9]+$" "$SCRIPT_DIR/Brewfile" | grep -F "mas '$package', id: " >> "$selected_brewfile"; then
      echo "エラー: Brewfile に $package が登録されていません" >&2
      exit 1
    fi
  done
  if command -v brew &>/dev/null && command -v jq &>/dev/null; then
    brew_admin_casks=()
    if ! brew_admin_output="$(list_admin_casks "$selected_brewfile")"; then
      echo "エラー: 管理者権限が要る cask の判定に失敗しました" >&2
      exit 1
    fi
    while IFS= read -r cask; do
      [ -n "$cask" ] && brew_admin_casks+=("$cask")
    done <<< "$brew_admin_output"
    if [ "${#brew_admin_casks[@]}" -gt 0 ]; then
      if [ "$DOTFILES_FORCE" != "1" ]; then
        echo "エラー: 管理者権限が要る cask が含まれています: ${brew_admin_casks[*]}" >&2
        echo "        ./install.sh sudo で導入するか、個別実行する場合は --force を付けてください" >&2
        exit 1
      fi
      echo "警告:   管理者権限が要る cask を --force で続行します: ${brew_admin_casks[*]}" >&2
      ensure_sudo_askpass
    fi
  fi
  trust_brewfile_formulas "$selected_brewfile"
  trust_brewfile_casks "$selected_brewfile"
  brew bundle --file="$selected_brewfile" --no-upgrade </dev/null
  exit 0
fi

# 管理者権限が要る導入だけを実行する
if [ "$MODE" = "sudo" ]; then
  ensure_mise_runtime_path
  run_admin_tasks "$SCRIPT_DIR/Brewfile"
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "antigravity" ]; then
  echo "=== Antigravity CLI 導入・設定同期 ==="
  ensure_mise_runtime_path --existing-only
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

if [ "$MODE" = "edgewise" ]; then
  install_edgewise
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

if [ "$MODE" = "mise" ]; then
  if [ "${#MODE_ARGS[@]}" -eq 0 ]; then
    ensure_mise_tools
  elif [ "${MODE_ARGS[0]}" = "--upgrade" ]; then
    if [ "${#MODE_ARGS[@]}" -gt 1 ]; then
      upgrade_mise_tools "${MODE_ARGS[@]:1}"
    else
      upgrade_mise_tools
    fi
  else
    echo "エラー: mise MODE の未知の引数です: ${MODE_ARGS[*]}" >&2
    echo "使い方: $0 mise [--upgrade [--write-lock]]" >&2
    exit 1
  fi
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "python" ]; then
  ensure_mise_runtime_path
  ensure_python_tools
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "npm" ]; then
  ensure_mise_runtime_path
  update_npm_globals
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "backlog" ]; then
  ensure_mise_runtime_path
  ensure_backlog_head
  echo "完了しました"
  exit 0
fi

if [ "$MODE" = "playwright" ]; then
  ensure_mise_runtime_path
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

# === all モード ===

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

# === Git hooks ===
echo "--- Git hooks ---"
configure_git_hooks
echo ""

# === Homebrew ===
ALL_BREW_FAILED=0
sync_homebrew || ALL_BREW_FAILED=1

# === Orca (起動中なら終了後の適用方法を表示) ===
sync_orca_settings --allow-skip

# === Codex quarantine 対策 ===
echo "--- Codex CLI ---"
fix_codex_quarantine
echo ""

# === 設定ファイルコピー ===
echo "--- 設定ファイルコピー ---"
ALL_COPY_CONFLICTS=0
sync_files || ALL_COPY_CONFLICTS=1
echo ""

# === mise グローバルツール・言語ランタイム ===
ensure_mise_tools
ensure_mise_runtime_path

# === Antigravity CLI 設定同期 (u-ichi/gemini-config) ===
echo "--- Antigravity CLI ---"
sync_antigravity_settings --allow-skip || true
echo ""

# === Visual Studio Code extensions ===
echo "--- Visual Studio Code 拡張 ---"
sync_vscode_extensions
echo ""

# === Karabiner (コピー + 変更時のみ明示 reload) ===
echo "--- Karabiner ---"
sync_karabiner || ALL_COPY_CONFLICTS=1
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

# === mkcert (ローカル TLS 証明書 CA 登録確認) ===
echo "--- mkcert ---"
# mkcert 本体バイナリは mise で導入済み。ローカル CA のシステム登録は sudo が要るため ./install.sh sudo で行う
if mkcert_ca_installed; then
  echo "済み:     mkcert ローカル CA"
else
  echo "スキップ: mkcert ローカル CA は未登録。./install.sh sudo で登録する"
fi
echo ""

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

# 日次メンテナンス / ドリフト通知 LaunchAgent は自動登録しない
# (登録は ./install.sh maintenance または ./install.sh drift-check で明示的に行う)

if [ "$ALL_BREW_FAILED" -ne 0 ] || [ "$ALL_COPY_CONFLICTS" -ne 0 ]; then
  if [ "$ALL_BREW_FAILED" -ne 0 ]; then
    echo "注意:     brew bundle の一部が失敗しました。上のログを確認して個別に対処してください" >&2
  fi
  if [ "$ALL_COPY_CONFLICTS" -ne 0 ]; then
    echo "注意:     保護スキップされた設定ファイルがあります。./install.sh diff で差分を確認してください" >&2
  fi
  exit 1
fi

echo "完了しました"
echo "以降も ./install.sh で設定ファイルコピーとパッケージを同期してください"
