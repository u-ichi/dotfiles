#!/usr/bin/env bash
# dotfiles の lint・整合性検査・隔離テストを一括実行する
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# 隔離テストが HOME を一時ディレクトリへ差し替えても、実環境の mise グローバル設定を未信頼扱いしないようにする
if [ -f "$HOME/.config/mise/config.toml" ]; then
  export MISE_TRUSTED_CONFIG_PATHS="${MISE_TRUSTED_CONFIG_PATHS:+$MISE_TRUSTED_CONFIG_PATHS:}$HOME/.config/mise/config.toml"
fi
errors=0
PARITY_ONLY=0

if [ "${1:-}" = "--parity-only" ]; then
  PARITY_ONLY=1
elif [ "$#" -gt 0 ]; then
  echo "使い方: $0 [--parity-only]" >&2
  exit 2
fi

# git 管理下のファイルを拡張子で抽出する
git_files_by_ext() {
  git -C "$SCRIPT_DIR" ls-files -z | tr '\0' '\n' | grep -E "\.$1$" | while IFS= read -r f; do
    [ -f "$SCRIPT_DIR/$f" ] && printf '%s\n' "$f"
  done || true
}

# === リポジトリ整合性チェック (copy.conf / .config / Brewfile / install.sh MODE / pnpm YAML / Git config) ===
run_parity_checks() {
  echo "=== Repo parity (copy.conf / .config / Brewfile / install.sh MODE) ==="
  python3 - "$SCRIPT_DIR" <<'PY' || errors=$((errors + 1))
import fnmatch
import os
import re
import subprocess
import sys

root = sys.argv[1]
problems = []

# 1. copy.conf の全ソース実在確認と登録一覧の構築
copy_conf_path = os.path.join(root, "copy.conf")
copy_srcs = []
if not os.path.isfile(copy_conf_path):
    problems.append("copy.conf が存在しません")
else:
    with open(copy_conf_path, "r", encoding="utf-8") as fh:
        for lineno, raw in enumerate(fh, 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            if ":" not in line:
                problems.append(f"copy.conf:{lineno}: ':' がありません: {line}")
                continue
            src = line.split(":", 1)[0].strip()
            if not src:
                problems.append(f"copy.conf:{lineno}: ソースパスが空です")
                continue
            copy_srcs.append(src)
            src_abs = os.path.join(root, src)
            if not os.path.exists(src_abs):
                problems.append(f"copy.conf:{lineno}: ソースが存在しません: {src}")

# 2. .config/ 配下の全ファイルが copy.conf または明示許可リストに含まれるか確認
#    (追跡済み + 未追跡・非無視のファイル双方を対象にし、新規ファイル追加時の漏れも検知する)
config_allowlist_globs = [
    ".config/aws/config.d/*.conf",          # lib/aws.sh による結合管理
    ".config/karabiner/karabiner.json",     # install.sh の sync_karabiner() でコピー + reload
    ".config/orca/settings.json",           # lib/orca.sh + scripts/apply-orca-settings.py で部分更新
    ".config/launchd/*.plist",              # lib/docker.sh / lib/maintenance.sh が展開するテンプレート
    ".config/mise/global.lock",             # lib/mise.sh が存在時のみ 3-way ハッシュ保護付きで同期
    ".config/herdr/test_reflow_clipboard.py",   # リポジトリ内ユニットテスト
    ".config/tmux/test-ai-sidebars-isolated.sh", # リポジトリ内隔離テスト
]

git_ls = subprocess.run(
    ["git", "-C", root, "ls-files", "-z", "--cached", "--others", "--exclude-standard", ".config"],
    capture_output=True,
    check=True,
)
config_files = sorted(
    {
        p
        for p in git_ls.stdout.decode("utf-8", errors="replace").split("\0")
        if p and os.path.isfile(os.path.join(root, p))
    }
)

copy_file_set = {s for s in copy_srcs if os.path.isfile(os.path.join(root, s))}
copy_dir_prefixes = [s.rstrip("/") + "/" for s in copy_srcs if os.path.isdir(os.path.join(root, s))]

for rel in config_files:
    if "/__pycache__/" in f"/{rel}" or rel.endswith(".pyc") or os.path.basename(rel) == ".DS_Store":
        continue
    if rel in copy_file_set:
        continue
    if any(rel.startswith(prefix) for prefix in copy_dir_prefixes):
        continue
    if any(fnmatch.fnmatch(rel, pat) for pat in config_allowlist_globs):
        continue
    problems.append(f".config 未登録ファイル (copy.conf・許可リスト外): {rel}")

# 3. Brewfile の重複エントリ検出
brewfile_path = os.path.join(root, "Brewfile")
if not os.path.isfile(brewfile_path):
    problems.append("Brewfile が存在しません")
else:
    seen_exact = {}
    seen_short = {}
    with open(brewfile_path, "r", encoding="utf-8") as fh:
        for lineno, raw in enumerate(fh, 1):
            line = raw.strip()
            m = re.match(r"^(tap|brew|cask)\s+['\"]([^'\"]+)['\"]", line)
            if not m:
                continue
            kind, name = m.group(1), m.group(2)
            exact_key = (kind, name)
            if exact_key in seen_exact:
                problems.append(
                    f"Brewfile:{lineno}: 重複エントリ {kind} '{name}' (初回: {seen_exact[exact_key]} 行目)"
                )
            else:
                seen_exact[exact_key] = lineno
            if kind in ("brew", "cask"):
                short_key = (kind, name.rsplit("/", 1)[-1])
                if short_key in seen_short and seen_short[short_key][1] != name:
                    problems.append(
                        f"Brewfile:{lineno}: 同名 {kind} の重複 '{name}' と '{seen_short[short_key][1]}' ({seen_short[short_key][0]} 行目)"
                    )
                else:
                    seen_short[short_key] = (lineno, name)

# 4. install.sh の INSTALL_MODES 一覧と個別ディスパッチの 1:1 整合確認
install_sh_path = os.path.join(root, "install.sh")
with open(install_sh_path, "r", encoding="utf-8") as fh:
    install_text = fh.read()

array_match = re.search(r"INSTALL_MODES=\((.*?)\n\)", install_text, re.DOTALL)
if not array_match:
    problems.append("install.sh に INSTALL_MODES 配列が見つかりません")
else:
    declared_modes = []
    for m in re.finditer(r'^\s*"([^":]+):', array_match.group(1), re.MULTILINE):
        declared_modes.append(m.group(1))
    if len(declared_modes) != len(set(declared_modes)):
        problems.append("install.sh の INSTALL_MODES に重複 MODE があります")
    if "all" not in declared_modes:
        problems.append("install.sh の INSTALL_MODES に 'all' が含まれていません")

    dispatched_modes = re.findall(r'^if \[ "\$MODE" = "([^"]+)" \]; then$', install_text, re.MULTILINE)
    if len(dispatched_modes) != len(set(dispatched_modes)):
        problems.append("install.sh の MODE ディスパッチに重複があります")

    declared_non_all = set(declared_modes) - {"all"}
    dispatched_set = set(dispatched_modes)
    missing_handlers = sorted(declared_non_all - dispatched_set)
    unregistered_handlers = sorted(dispatched_set - declared_non_all)
    if missing_handlers:
        problems.append(f"install.sh でディスパッチ未実装の MODE: {', '.join(missing_handlers)}")
    if unregistered_handlers:
        problems.append(f"install.sh の INSTALL_MODES 未登録 MODE: {', '.join(unregistered_handlers)}")

if problems:
    for msg in problems:
        print(f"  エラー: {msg}")
    sys.exit(1)

print(
    f"  OK: copy.conf ({len(copy_srcs)} 件), .config ({len(config_files)} 件), "
    f"Brewfile 重複なし, install.sh MODE ({len(declared_modes)} 件) 整合"
)
PY
  echo ""

  echo "=== pnpm config.yaml ==="
  local pnpm_yaml="$SCRIPT_DIR/.config/pnpm/config.yaml"
  if [ ! -f "$pnpm_yaml" ]; then
    echo "  エラー: .config/pnpm/config.yaml が存在しません"
    errors=$((errors + 1))
  else
    if command -v ruby &>/dev/null; then
      ruby -ryaml -e 'data = YAML.safe_load(File.read(ARGV[0])); raise "mapping ではありません" unless data.is_a?(Hash)' "$pnpm_yaml" \
        || errors=$((errors + 1))
    fi
    python3 - "$pnpm_yaml" <<'PY' || errors=$((errors + 1))
import re
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as fh:
    raw = fh.read()

parsed = {}
try:
    import yaml  # type: ignore
    loaded = yaml.safe_load(raw)
    if not isinstance(loaded, dict):
        print("  エラー: .config/pnpm/config.yaml が YAML マッピングではありません")
        sys.exit(1)
    parsed = loaded
except ImportError:
    for lineno, line in enumerate(raw.splitlines(), 1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        m = re.match(r"^([A-Za-z][A-Za-z0-9_-]*):\s*(.+?)\s*$", stripped)
        if not m:
            print(f"  エラー: .config/pnpm/config.yaml:{lineno}: YAML 構文が不正です: {line}")
            sys.exit(1)
        parsed[m.group(1)] = m.group(2)

required_keys = ("minimumReleaseAge", "blockExoticSubdeps", "trustPolicy")
missing = [k for k in required_keys if k not in parsed or parsed[k] in (None, "")]
if missing:
    print(f"  エラー: .config/pnpm/config.yaml に必須キーが不足しています: {', '.join(missing)}")
    sys.exit(1)

print("  OK: .config/pnpm/config.yaml")
PY
  fi
  echo ""

  echo "=== Git config ==="
  # shellcheck disable=SC2088,SC2016
  local expected_git_include_path='~/.config/git/config.local'
  # shellcheck disable=SC2016
  local expected_git_local_assignment='GIT_LOCAL="$HOME/.config/git/config.local"'
  local git_include_path
  git_include_path="$(git -C "$SCRIPT_DIR" config --file "$SCRIPT_DIR/.config/git/config" --get include.path || true)"
  if [ "$git_include_path" != "$expected_git_include_path" ]; then
    echo "  エラー: .config/git/config の include.path が ~/.config/git/config.local ではありません: $git_include_path"
    errors=$((errors + 1))
  fi
  if ! grep -Fq "$expected_git_local_assignment" "$SCRIPT_DIR/install.sh"; then
    echo "  エラー: install.sh の Git ローカル設定生成先が ~/.config/git/config.local ではありません"
    errors=$((errors + 1))
  fi
  echo ""

  echo "=== plist ==="
  local f
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    [ -f "$SCRIPT_DIR/$f" ] || continue
    echo "  $f"
    if command -v plutil &>/dev/null; then
      plutil -lint "$SCRIPT_DIR/$f" >/dev/null || errors=$((errors + 1))
    else
      python3 -c 'import plistlib, sys; plistlib.load(open(sys.argv[1], "rb"))' "$SCRIPT_DIR/$f" || errors=$((errors + 1))
    fi
  done <<< "$(git -C "$SCRIPT_DIR" ls-files -z --cached --others --exclude-standard | tr '\0' '\n' | grep -E '\.plist$' || true)"
  echo ""
}

if [ "$PARITY_ONLY" -eq 1 ]; then
  run_parity_checks
  if [ "$errors" -gt 0 ]; then
    echo "エラー: $errors 件の問題が見つかりました"
    exit 1
  fi
  echo "整合性チェックに通過しました"
  exit 0
fi

# === ShellCheck (Bash) ===
echo "=== ShellCheck ==="
if command -v shellcheck &>/dev/null; then
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    [ -f "$SCRIPT_DIR/$f" ] || continue
    echo "  $f"
    shellcheck -x "$SCRIPT_DIR/$f" || errors=$((errors + 1))
  done <<< "$(git -C "$SCRIPT_DIR" ls-files -z --cached --others --exclude-standard | tr '\0' '\n' | grep -E '\.sh$' || true)"
  if [ -f "$SCRIPT_DIR/hooks/pre-commit" ]; then
    echo "  hooks/pre-commit"
    shellcheck -x "$SCRIPT_DIR/hooks/pre-commit" || errors=$((errors + 1))
  fi
else
  echo "  スキップ: shellcheck がインストールされていません (brew install shellcheck)"
fi
echo ""

# === Orca 設定の部分更新 ===
echo "=== Orca settings ==="
python3 -B "$SCRIPT_DIR/scripts/test-orca-settings.py" || errors=$((errors + 1))
echo ""

# === Herdr clipboard reflow テスト ===
echo "=== Herdr reflow_clipboard tests ==="
python3 -B "$SCRIPT_DIR/.config/herdr/test_reflow_clipboard.py" || errors=$((errors + 1))
echo ""

# === Herdr plugin 同期テスト ===
echo "=== Herdr plugin sync tests ==="
bash "$SCRIPT_DIR/scripts/test-herdr-plugin-sync.sh" || errors=$((errors + 1))
echo ""

# === Backlog.md managed patch テスト ===
echo "=== Backlog.md tests ==="
bash "$SCRIPT_DIR/scripts/test-backlog.sh" || errors=$((errors + 1))
echo ""

# === 日次メンテナンス・クリーンアップテスト ===
echo "=== Maintenance tests ==="
bash "$SCRIPT_DIR/scripts/test-maintenance.sh" || errors=$((errors + 1))
echo ""

# === Phase 1 ドリフト検査・3-way ハッシュ同期テスト ===
echo "=== Drift-check & 3-way sync tests ==="
if [ -f "$SCRIPT_DIR/scripts/test-drift-check.sh" ]; then
  bash "$SCRIPT_DIR/scripts/test-drift-check.sh" || errors=$((errors + 1))
else
  echo "  エラー: scripts/test-drift-check.sh がありません"
  errors=$((errors + 1))
fi
echo ""

# === Phase 2 mise 移行テスト ===
echo "=== Mise Phase 2 tests ==="
if [ -f "$SCRIPT_DIR/scripts/test-mise-phase2.sh" ]; then
  bash "$SCRIPT_DIR/scripts/test-mise-phase2.sh" || errors=$((errors + 1))
else
  echo "  エラー: scripts/test-mise-phase2.sh がありません"
  errors=$((errors + 1))
fi
echo ""

# === Antigravity CLI 設定同期テスト ===
echo "=== Antigravity settings tests ==="
if [ -f "$SCRIPT_DIR/scripts/test-antigravity-settings.sh" ]; then
  bash "$SCRIPT_DIR/scripts/test-antigravity-settings.sh" || errors=$((errors + 1))
else
  echo "  エラー: scripts/test-antigravity-settings.sh がありません"
  errors=$((errors + 1))
fi
echo ""

# === Fish 構文チェック ===
echo "=== Fish ==="
if command -v fish &>/dev/null; then
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    [ -f "$SCRIPT_DIR/$f" ] || continue
    echo "  $f"
    fish --no-execute "$SCRIPT_DIR/$f" || errors=$((errors + 1))
  done <<< "$(git_files_by_ext fish)"
else
  echo "  スキップ: fish がインストールされていません"
fi
echo ""

# === Fish 関数実行チェック ===
echo "=== Fish 関数実行チェック ==="
if command -v fish &>/dev/null; then
  fish -c "source '$SCRIPT_DIR/.config/fish/functions/__ai_pane_title_sync.fish'; source '$SCRIPT_DIR/.config/fish/functions/codex.fish'; __codex_set_pane_base_title" || errors=$((errors + 1))
else
  echo "  スキップ: fish がインストールされていません"
fi
echo ""

# === tmux isolated tests ===
echo "=== tmux isolated tests ==="
if command -v tmux &>/dev/null && command -v fish &>/dev/null; then
  "$SCRIPT_DIR/.config/tmux/test-ai-sidebars-isolated.sh" || errors=$((errors + 1))
else
  echo "  スキップ: tmux または fish がインストールされていません"
fi
echo ""

# === tmux safety guard ===
echo "=== tmux safety guard ==="
"$SCRIPT_DIR/scripts/check-tmux-safety.sh" --all || errors=$((errors + 1))
echo ""

# === Spotlight (配布経路 + 停止判定) ===
echo "=== Spotlight tests ==="
if [ -x "$SCRIPT_DIR/scripts/test-spotlight.sh" ]; then
  echo "  scripts/test-spotlight.sh"
  "$SCRIPT_DIR/scripts/test-spotlight.sh" || errors=$((errors + 1))
else
  echo "  エラー: scripts/test-spotlight.sh がありません"
  errors=$((errors + 1))
fi
if [ -x "$SCRIPT_DIR/scripts/test-disable-spotlight-indexing.sh" ]; then
  echo "  scripts/test-disable-spotlight-indexing.sh"
  "$SCRIPT_DIR/scripts/test-disable-spotlight-indexing.sh" || errors=$((errors + 1))
else
  echo "  エラー: scripts/test-disable-spotlight-indexing.sh がありません"
  errors=$((errors + 1))
fi
echo ""

# === taplo (TOML) ===
echo "=== TOML ==="
if command -v taplo &>/dev/null; then
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    [ -f "$SCRIPT_DIR/$f" ] || continue
    echo "  $f"
    taplo check "$SCRIPT_DIR/$f" || errors=$((errors + 1))
  done <<< "$(git_files_by_ext toml)"
else
  echo "  スキップ: taplo がインストールされていません (brew install taplo)"
fi
echo ""

# === JSON (python3 組み込み) ===
echo "=== JSON ==="
while IFS= read -r f; do
  [ -z "$f" ] && continue
  echo "  $f"
  python3 -m json.tool "$SCRIPT_DIR/$f" > /dev/null || errors=$((errors + 1))
done <<< "$(git_files_by_ext json)"
echo ""

# === 整合性・YAML・Git config・plist ===
run_parity_checks

if [ "$errors" -gt 0 ]; then
  echo "エラー: $errors 件の問題が見つかりました"
  exit 1
fi
echo "すべてのチェックに通過しました"
