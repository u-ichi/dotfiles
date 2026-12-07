#!/usr/bin/env bash
# Antigravity CLI 設定同期 (u-ichi/gemini-config 取得・3-way permissions マージ・読み取り検査) の隔離テスト
# ネットワーク通信および実環境の $HOME・実リポジトリへの書き込みは一切行わない。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORK_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-antigravity-test.XXXXXX")"

cleanup() {
  rm -rf "$WORK_ROOT"
}
trap cleanup EXIT

PASS_COUNT=0

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$*"
}

assert_contains() {
  local text="$1"
  local expected="$2"
  grep -Fq -- "$expected" <<< "$text" || fail "出力に '$expected' がありません:\n$text"
}

# ローカルのモック bare リポジトリと作業用 seed リポジトリを初期化する
init_mock_gemini_repo() {
  local bare_dir="$1"
  local seed_dir="$2"
  local settings_json="$3"

  mkdir -p "$bare_dir" "$seed_dir/antigravity"
  git -C "$bare_dir" init --bare -q
  git -C "$bare_dir" symbolic-ref HEAD refs/heads/main

  git -C "$seed_dir" init -q
  git -C "$seed_dir" config user.name "Test User"
  git -C "$seed_dir" config user.email "test@example.com"
  git -C "$seed_dir" checkout -q -b main
  printf '%s\n' "$settings_json" > "$seed_dir/antigravity/settings.json"
  git -C "$seed_dir" add antigravity/settings.json
  git -C "$seed_dir" commit -q -m "initial antigravity settings"
  git -C "$seed_dir" remote add origin "file://$bare_dir"
  git -C "$seed_dir" push -q -u origin main
}

# テスト用の最小 dotfiles リポジトリを構築する
setup_temp_dotfiles_repo() {
  local repo_dir="$1"
  mkdir -p "$repo_dir/.config/demo" "$repo_dir/.config/karabiner" "$repo_dir/.config/aws/config.d" "$repo_dir/.config/orca" "$repo_dir/.config/launchd"
  cp "$ROOT/install.sh" "$repo_dir/install.sh"
  chmod +x "$repo_dir/install.sh" 2>/dev/null || true
  cp -R "$ROOT/lib" "$repo_dir/lib"
  cp -R "$ROOT/scripts" "$repo_dir/scripts"

  cat > "$repo_dir/copy.conf" <<'EOF'
# @group demo
.config/demo/app.conf : $HOME/.config/demo/app.conf
EOF

  printf 'version=1\n' > "$repo_dir/.config/demo/app.conf"
  printf '{"profiles":[]}\n' > "$repo_dir/.config/karabiner/karabiner.json"
  printf '[default]\nregion = ap-northeast-1\n' > "$repo_dir/.config/aws/config.d/00-defaults.conf"
  printf '{"terminalFontFamily":"Moralerspace Neon HW","terminalFontSize":20}\n' > "$repo_dir/.config/orca/settings.json"
  cp "$ROOT/.config/launchd/com.u-kt.dotfiles-drift-check.plist" "$repo_dir/.config/launchd/com.u-kt.dotfiles-drift-check.plist"
  cp "$ROOT/.config/launchd/com.u-kt.docker-disk-maintenance.plist" "$repo_dir/.config/launchd/com.u-kt.docker-disk-maintenance.plist"

  git -C "$repo_dir" init -q
  git -C "$repo_dir" config core.hooksPath hooks
}

# テスト 1: 初回 clone + 部分マージ (管理外キー・TUI ルール保持 + ~/ 展開 + 冪等性 + SOURCE_FILE 上書き)
test_fresh_clone_and_partial_merge() {
  local case_dir="$WORK_ROOT/case-fresh"
  local bare_repo="$case_dir/bare.git"
  local seed_repo="$case_dir/seed"
  local home="$case_dir/home"
  local checkout="$case_dir/checkout"
  local state="$case_dir/state"
  local dest="$home/.gemini/antigravity-cli/settings.json"
  mkdir -p "$home/.gemini/antigravity-cli" "$state"

  local initial_managed
  initial_managed="$(cat <<'JSON'
{
  "useG1Credits": false,
  "enableTelemetry": false,
  "enableTerminalSandbox": true,
  "toolPermission": "proceed-in-sandbox",
  "agentMode": "accept-edits",
  "permissions": {
    "allow": [
      "read_file(~/.config/git/config.local)",
      "write_file(~/notes/out.txt)",
      "command(shellcheck)"
    ],
    "ask": [
      "command(git push)",
      "command(regex:rm .*-[a-zA-Z]*r.*)"
    ],
    "deny": [
      "command(sudo)",
      "command(rm -rf)"
    ]
  }
}
JSON
)"
  init_mock_gemini_repo "$bare_repo" "$seed_repo" "$initial_managed"

  cat > "$dest" <<'JSON'
{
  "selectedAuthType": "oauth-personal",
  "theme": "dark",
  "customNested": {
    "keep": true
  },
  "useG1Credits": true,
  "permissions": {
    "allow": [
      "command(tui-custom-allow)"
    ],
    "ask": [
      "command(tui-custom-ask)"
    ],
    "deny": [
      "command(tui-custom-deny)"
    ]
  }
}
JSON

  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_REPO="file://$bare_repo" \
    DOTFILES_GEMINI_CONFIG_DIR="$checkout" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null

  [ -d "$checkout/.git" ] || fail "gemini-config がローカルへ clone されていません"
  [ -f "$state/antigravity-managed.json" ] || fail "antigravity-managed.json が作成されていません"

  python3 - "$dest" "$home" "$state/antigravity-managed.json" <<'PY'
import json
import sys

dest_path, home_dir, state_path = sys.argv[1:4]
with open(dest_path, "r", encoding="utf-8") as fh:
    data = json.load(fh)

assert data["selectedAuthType"] == "oauth-personal", "管理外キー selectedAuthType が失われました"
assert data["theme"] == "dark", "管理外キー theme が失われました"
assert data["customNested"] == {"keep": True}, "管理外ネストキーが失われました"
assert data["useG1Credits"] is False, "useG1Credits が反映されていません"
assert data["enableTelemetry"] is False, "enableTelemetry が反映されていません"
assert data["enableTerminalSandbox"] is True, "enableTerminalSandbox が反映されていません"
assert data["toolPermission"] == "proceed-in-sandbox", "toolPermission が反映されていません"
assert data["agentMode"] == "accept-edits", "agentMode が反映されていません"

perms = data["permissions"]
expected_read = f"read_file({home_dir}/.config/git/config.local)"
expected_write = f"write_file({home_dir}/notes/out.txt)"
assert perms["allow"] == [
    "command(tui-custom-allow)",
    expected_read,
    expected_write,
    "command(shellcheck)",
], f"allow が期待と異なります: {perms['allow']!r}"
assert perms["ask"] == [
    "command(tui-custom-ask)",
    "command(git push)",
    "command(regex:rm .*-[a-zA-Z]*r.*)",
], f"ask が期待と異なります: {perms['ask']!r}"
assert perms["deny"] == [
    "command(tui-custom-deny)",
    "command(sudo)",
    "command(rm -rf)",
], f"deny が期待と異なります: {perms['deny']!r}"

with open(state_path, "r", encoding="utf-8") as fh:
    st = json.load(fh)
assert expected_read in st["permissions"]["allow"], "state に展開済みルールが記録されていません"
PY

  # 冪等再実行で重複や内容変化が起きないこと
  local before_rerun
  before_rerun="$(cat "$dest")"
  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_REPO="file://$bare_repo" \
    DOTFILES_GEMINI_CONFIG_DIR="$checkout" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null
  [ "$(cat "$dest")" = "$before_rerun" ] || fail "再実行で settings.json の内容が変化しました"

  # DOTFILES_GEMINI_CONFIG_SOURCE_FILE 直接指定時は git 同期をスキップする
  local direct_src="$case_dir/direct.json"
  local direct_dest="$case_dir/direct-dest.json"
  local direct_state="$case_dir/direct-state"
  mkdir -p "$direct_state"
  printf '{"useG1Credits":false,"permissions":{"allow":["read_file(~/a.txt)"]}}\n' > "$direct_src"
  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_REPO="file://$case_dir/never-cloned.git" \
    DOTFILES_GEMINI_CONFIG_DIR="$case_dir/never-dir" \
    DOTFILES_GEMINI_CONFIG_SOURCE_FILE="$direct_src" \
    DOTFILES_STATE_DIR="$direct_state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$direct_dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null
  [ ! -e "$case_dir/never-dir" ] || fail "DOTFILES_GEMINI_CONFIG_SOURCE_FILE 指定時に git clone が走りました"
  [ -f "$direct_dest" ] || fail "DOTFILES_GEMINI_CONFIG_SOURCE_FILE からの設定適用が失敗しました"

  pass "初回 clone + 部分マージ (管理外キー・TUI ルール保持 + ~/ 展開 + 冪等性 + SOURCE_FILE 指定)"
}

# テスト 2: 旧 command(rm) の ask からの 1 回限り自動移行 (TUI 追加ルール保持)
test_legacy_rm_ask_migration() {
  local case_dir="$WORK_ROOT/case-legacy-rm"
  local home="$case_dir/home"
  local state="$case_dir/state"
  local src="$case_dir/source.json"
  local dest="$home/.gemini/antigravity-cli/settings.json"
  mkdir -p "$home/.gemini/antigravity-cli" "$state"

  cat > "$src" <<'JSON'
{
  "useG1Credits": false,
  "permissions": {
    "ask": [
      "command(git push)",
      "command(regex:rm .*-[a-zA-Z]*r.*)"
    ]
  }
}
JSON

  cat > "$dest" <<'JSON'
{
  "selectedAuthType": "oauth-personal",
  "permissions": {
    "ask": [
      "command(rm)",
      "command(tui-keep-ask)",
      "command(git push)"
    ]
  }
}
JSON

  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_SOURCE_FILE="$src" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null

  python3 - "$dest" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    data = json.load(fh)
ask = data["permissions"]["ask"]
assert "command(rm)" not in ask, f"旧 command(rm) が残っています: {ask!r}"
assert "command(tui-keep-ask)" in ask, f"TUI 追加ルールが失われました: {ask!r}"
assert "command(regex:rm .*-[a-zA-Z]*r.*)" in ask, f"新しい regex ルールがありません: {ask!r}"
assert "command(git push)" in ask, f"command(git push) がありません: {ask!r}"
PY

  # 移行記録作成後にユーザーが意図的に TUI から command(rm) を再追加した場合は保持されること
  python3 - "$dest" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as fh:
    data = json.load(fh)
data["permissions"]["ask"].append("command(rm)")
with open(path, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
PY

  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_SOURCE_FILE="$src" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null

  python3 - "$dest" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    data = json.load(fh)
assert "command(rm)" in data["permissions"]["ask"], "移行完了後に TUI で再追加した command(rm) が消されました"
PY

  pass "旧 command(rm) の 1 回限り自動削除と TUI 追加ルールの保持"
}

# テスト 3: リモート更新による 3-way 集合差分削除と dirty checkout 保護
test_three_way_retirement_and_dirty_checkout() {
  local case_dir="$WORK_ROOT/case-3way"
  local bare_repo="$case_dir/bare.git"
  local seed_repo="$case_dir/seed"
  local home="$case_dir/home"
  local checkout="$case_dir/checkout"
  local state="$case_dir/state"
  local dest="$home/.gemini/antigravity-cli/settings.json"
  mkdir -p "$home/.gemini/antigravity-cli" "$state"

  local v1_json
  v1_json="$(cat <<'JSON'
{
  "useG1Credits": false,
  "toolPermission": "proceed-in-sandbox",
  "agentMode": "accept-edits",
  "permissions": {
    "allow": [
      "command(shellcheck)",
      "command(plutil -lint)"
    ],
    "ask": [
      "command(git push)",
      "command(regex:rm .*-[a-zA-Z]*r.*)"
    ],
    "deny": [
      "command(sudo)"
    ]
  }
}
JSON
)"
  init_mock_gemini_repo "$bare_repo" "$seed_repo" "$v1_json"

  cat > "$dest" <<'JSON'
{
  "selectedAuthType": "oauth-personal",
  "permissions": {
    "allow": [
      "command(tui-only-allow)"
    ],
    "ask": [
      "command(tui-only-ask)"
    ]
  }
}
JSON

  # v1 同期
  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_REPO="file://$bare_repo" \
    DOTFILES_GEMINI_CONFIG_DIR="$checkout" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null

  # v2 を bare repo へ push: allow から command(shellcheck) を廃止し command(taplo) を追加、ask から command(git push) を廃止
  cat > "$seed_repo/antigravity/settings.json" <<'JSON'
{
  "useG1Credits": false,
  "toolPermission": "request-review",
  "agentMode": "accept-edits",
  "permissions": {
    "allow": [
      "command(plutil -lint)",
      "command(taplo)"
    ],
    "ask": [
      "command(regex:rm .*-[a-zA-Z]*r.*)"
    ],
    "deny": [
      "command(sudo)"
    ]
  }
}
JSON
  git -C "$seed_repo" add antigravity/settings.json
  git -C "$seed_repo" commit -q -m "retire shellcheck and git push"
  git -C "$seed_repo" push -q origin main

  # v2 同期: fast-forward pull + 廃止ルールのみ除去 + TUI ルール保持
  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_REPO="file://$bare_repo" \
    DOTFILES_GEMINI_CONFIG_DIR="$checkout" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null

  python3 - "$dest" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    data = json.load(fh)

assert data["toolPermission"] == "request-review", f"toolPermission が更新されていません: {data['toolPermission']!r}"
allow = data["permissions"]["allow"]
ask = data["permissions"]["ask"]
assert "command(shellcheck)" not in allow, f"廃止ルール command(shellcheck) が残っています: {allow!r}"
assert "command(taplo)" in allow, f"追加ルール command(taplo) がありません: {allow!r}"
assert "command(plutil -lint)" in allow, f"継続ルール command(plutil -lint) がありません: {allow!r}"
assert "command(tui-only-allow)" in allow, f"TUI ルール command(tui-only-allow) が失われました: {allow!r}"
assert "command(git push)" not in ask, f"廃止ルール command(git push) が残っています: {ask!r}"
assert "command(tui-only-ask)" in ask, f"TUI ルール command(tui-only-ask) が失われました: {ask!r}"
PY

  # dirty なローカルチェックアウトは上書きせず警告して既存チェックアウトを使う
  python3 - "$checkout/antigravity/settings.json" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as fh:
    data = json.load(fh)
data["agentMode"] = "dirty-local-edit"
with open(path, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
PY

  python3 - "$seed_repo/antigravity/settings.json" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as fh:
    data = json.load(fh)
data["agentMode"] = "remote-v3"
with open(path, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
PY
  git -C "$seed_repo" add antigravity/settings.json
  git -C "$seed_repo" commit -q -m "remote v3"
  git -C "$seed_repo" push -q origin main

  local dirty_out=""
  dirty_out="$(
    HOME="$home" \
      DOTFILES_GEMINI_CONFIG_REPO="file://$bare_repo" \
      DOTFILES_GEMINI_CONFIG_DIR="$checkout" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        sync_antigravity_settings
      ' 2>&1
  )"
  assert_contains "$dirty_out" "警告:"
  python3 - "$dest" "$checkout/antigravity/settings.json" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    dest = json.load(fh)
with open(sys.argv[2], "r", encoding="utf-8") as fh:
    local_src = json.load(fh)
assert dest["agentMode"] == "dirty-local-edit", f"dirty checkout の値が使われていません: {dest['agentMode']!r}"
assert local_src["agentMode"] == "dirty-local-edit", "dirty checkout が上書きされました"
PY

  pass "3-way 集合差分による廃止ルール除去と dirty checkout の保護"
}

# テスト 4: check_antigravity_settings の読み取り専用検査 (0 / 1 / 2)
test_check_antigravity_settings_readonly() {
  local case_dir="$WORK_ROOT/case-check"
  local bare_repo="$case_dir/bare.git"
  local seed_repo="$case_dir/seed"
  local home="$case_dir/home"
  local checkout="$case_dir/checkout"
  local state="$case_dir/state"
  local dest="$home/.gemini/antigravity-cli/settings.json"
  mkdir -p "$home/.gemini/antigravity-cli" "$state"

  local v1_json
  v1_json="$(cat <<'JSON'
{
  "useG1Credits": false,
  "toolPermission": "proceed-in-sandbox",
  "permissions": {
    "allow": [
      "read_file(~/.config/git/config.local)",
      "command(shellcheck)"
    ],
    "ask": [
      "command(regex:rm .*-[a-zA-Z]*r.*)"
    ],
    "deny": [
      "command(sudo)"
    ]
  }
}
JSON
)"
  init_mock_gemini_repo "$bare_repo" "$seed_repo" "$v1_json"

  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_REPO="file://$bare_repo" \
    DOTFILES_GEMINI_CONFIG_DIR="$checkout" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null

  local rc=0 out=""

  # 4-1. 同期済み -> exit 0
  out="$(
    HOME="$home" DOTFILES_GEMINI_CONFIG_DIR="$checkout" DOTFILES_STATE_DIR="$state" DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        check_antigravity_settings
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 0 ] || fail "同期済みなのに check_antigravity_settings が exit $rc: $out"

  # 4-2. リモートに新規コミットがあっても check は git pull を行わない（読み取り専用保証）
  local head_before
  head_before="$(git -C "$checkout" rev-parse HEAD)"
  python3 - "$seed_repo/antigravity/settings.json" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as fh:
    data = json.load(fh)
data["useG1Credits"] = True
with open(path, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
PY
  git -C "$seed_repo" add antigravity/settings.json
  git -C "$seed_repo" commit -q -m "remote ahead"
  git -C "$seed_repo" push -q origin main

  rc=0
  HOME="$home" DOTFILES_GEMINI_CONFIG_DIR="$checkout" DOTFILES_STATE_DIR="$state" DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      check_antigravity_settings
    ' >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 0 ] || fail "リモート先行時に check がローカル基準で exit 0 を返しませんでした (rc=$rc)"
  [ "$(git -C "$checkout" rev-parse HEAD)" = "$head_before" ] || fail "check_antigravity_settings が git pull を実行してしまいました"

  # 4-3. スカラ値ドリフト -> exit 1
  python3 - "$dest" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as fh:
    data = json.load(fh)
data["useG1Credits"] = True
with open(path, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
PY
  rc=0
  out="$(
    HOME="$home" DOTFILES_GEMINI_CONFIG_DIR="$checkout" DOTFILES_STATE_DIR="$state" DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        check_antigravity_settings
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "スカラ値ドリフト時に check が exit $rc: $out"
  assert_contains "$out" "useG1Credits"

  # 4-4. 管理対象 permission ルール欠落 -> exit 1
  python3 - "$dest" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as fh:
    data = json.load(fh)
data["useG1Credits"] = False
data["permissions"]["allow"] = [r for r in data["permissions"]["allow"] if r != "command(shellcheck)"]
with open(path, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
PY
  rc=0
  out="$(
    HOME="$home" DOTFILES_GEMINI_CONFIG_DIR="$checkout" DOTFILES_STATE_DIR="$state" DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        check_antigravity_settings
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "permission 欠落時に check が exit $rc: $out"
  assert_contains "$out" "command(shellcheck)"

  # 4-5. 廃止済みルール残留の検出 -> exit 1
  python3 - "$dest" "$checkout/antigravity/settings.json" <<'PY'
import json
import sys

dest_path, src_path = sys.argv[1:3]
with open(dest_path, "r", encoding="utf-8") as fh:
    dest_data = json.load(fh)
dest_data["permissions"]["allow"].append("command(shellcheck)")
with open(dest_path, "w", encoding="utf-8") as fh:
    json.dump(dest_data, fh, indent=2)

with open(src_path, "r", encoding="utf-8") as fh:
    src_data = json.load(fh)
src_data["permissions"]["allow"] = [r for r in src_data["permissions"]["allow"] if r != "command(shellcheck)"]
with open(src_path, "w", encoding="utf-8") as fh:
    json.dump(src_data, fh, indent=2)
PY
  rc=0
  out="$(
    HOME="$home" DOTFILES_GEMINI_CONFIG_DIR="$checkout" DOTFILES_STATE_DIR="$state" DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        check_antigravity_settings
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "廃止ルール残留時に check が exit $rc: $out"
  assert_contains "$out" "command(shellcheck)"

  # 4-6. DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 -> exit 2
  rc=0
  out="$(
    HOME="$home" DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 DOTFILES_GEMINI_CONFIG_DIR="$checkout" DOTFILES_STATE_DIR="$state" DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        check_antigravity_settings
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 2 ] || fail "DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 なのに exit $rc: $out"

  # 4-7. ソース未存在 -> exit 2
  rc=0
  out="$(
    HOME="$home" DOTFILES_GEMINI_CONFIG_DIR="$case_dir/no-checkout" DOTFILES_STATE_DIR="$state" DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        check_antigravity_settings
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 2 ] || fail "ソース未存在なのに exit $rc: $out"

  # 4-8. 配置先未存在 -> exit 2
  rc=0
  out="$(
    HOME="$home" DOTFILES_GEMINI_CONFIG_DIR="$checkout" DOTFILES_STATE_DIR="$state" DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$case_dir/no-dest.json" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        check_antigravity_settings
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 2 ] || fail "配置先未存在なのに exit $rc: $out"

  # 4-9. antigravity-managed.json 未存在時に旧 command(rm) が ask に残っていれば差分検出 -> exit 1
  local legacy_src="$case_dir/legacy-src.json"
  local legacy_dest="$case_dir/legacy-dest.json"
  local legacy_state="$case_dir/legacy-state"
  mkdir -p "$legacy_state"
  printf '{"useG1Credits":false,"permissions":{"ask":["command(regex:rm .*-[a-zA-Z]*r.*)"]}}\n' > "$legacy_src"
  printf '{"useG1Credits":false,"permissions":{"ask":["command(rm)","command(regex:rm .*-[a-zA-Z]*r.*)"]}}\n' > "$legacy_dest"
  rc=0
  out="$(
    HOME="$home" DOTFILES_GEMINI_CONFIG_SOURCE_FILE="$legacy_src" DOTFILES_STATE_DIR="$legacy_state" DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$legacy_dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        check_antigravity_settings
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "初回移行前の旧 command(rm) 残留を check が検出できませんでした (rc=$rc): $out"
  assert_contains "$out" "command(rm)"

  pass "check_antigravity_settings 読み取り専用検査 (一致=0 / 差分=1 / スキップ=2 / 非変更保証)"
}

# テスト 5: オフライン・欠落リポジトリでの --allow-skip とキャッシュフォールバック
test_offline_and_allow_skip_fallback() {
  local case_dir="$WORK_ROOT/case-offline"
  local bare_repo="$case_dir/bare.git"
  local seed_repo="$case_dir/seed"
  local home="$case_dir/home"
  local checkout="$case_dir/checkout"
  local state="$case_dir/state"
  local dest="$home/.gemini/antigravity-cli/settings.json"
  mkdir -p "$home/.gemini/antigravity-cli" "$state"

  local rc=0 out=""

  # 5-1. リモート不在かつキャッシュなし: --allow-skip なし -> exit 1
  out="$(
    HOME="$home" \
      DOTFILES_GEMINI_CONFIG_REPO="file://$case_dir/missing.git" \
      DOTFILES_GEMINI_CONFIG_DIR="$case_dir/no-cache" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        sync_antigravity_settings
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "リモート不在 (--allow-skip なし) が exit 1 ではなく $rc: $out"

  # 5-2. リモート不在かつキャッシュなし: --allow-skip あり -> 警告して exit 2
  rc=0
  out="$(
    HOME="$home" \
      DOTFILES_GEMINI_CONFIG_REPO="file://$case_dir/missing.git" \
      DOTFILES_GEMINI_CONFIG_DIR="$case_dir/no-cache" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        sync_antigravity_settings --allow-skip
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 2 ] || fail "リモート不在 (--allow-skip あり・キャッシュなし) が exit 2 ではなく $rc: $out"
  assert_contains "$out" "警告:"

  # 5-3. 一度 clone してキャッシュを作った後でリモートを消失させる
  local cached_json='{"useG1Credits":false,"toolPermission":"proceed-in-sandbox","permissions":{"allow":["command(shellcheck)"]}}'
  init_mock_gemini_repo "$bare_repo" "$seed_repo" "$cached_json"
  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_REPO="file://$bare_repo" \
    DOTFILES_GEMINI_CONFIG_DIR="$checkout" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null

  rm -rf "$bare_repo"
  printf '{"useG1Credits":true,"selectedAuthType":"oauth-personal"}\n' > "$dest"

  # --allow-skip なしでは pull 失敗で exit 1
  rc=0
  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_REPO="file://$bare_repo" \
    DOTFILES_GEMINI_CONFIG_DIR="$checkout" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 1 ] || fail "pull 失敗 (--allow-skip なし) が exit 1 ではなく $rc"

  # --allow-skip ありでは警告しつつキャッシュ済みチェックアウトから適用して exit 0
  rc=0
  out="$(
    HOME="$home" \
      DOTFILES_GEMINI_CONFIG_REPO="file://$bare_repo" \
      DOTFILES_GEMINI_CONFIG_DIR="$checkout" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/antigravity.sh"
        sync_antigravity_settings --allow-skip
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 0 ] || fail "キャッシュありの --allow-skip フォールバックが exit $rc: $out"
  assert_contains "$out" "警告:"
  python3 - "$dest" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    data = json.load(fh)
assert data["useG1Credits"] is False, "キャッシュ済み設定が適用されていません"
assert data["selectedAuthType"] == "oauth-personal", "管理外キーが失われました"
assert "command(shellcheck)" in data["permissions"]["allow"], "キャッシュ済み権限ルールが適用されていません"
PY

  pass "オフライン・欠落リポジトリの --allow-skip 警告とキャッシュフォールバック"
}

# テスト 6: install.sh check --summary への Antigravity 検査統合
test_install_sh_check_integration() {
  local case_dir="$WORK_ROOT/case-install-check"
  local repo="$case_dir/repo"
  local bare_repo="$case_dir/bare.git"
  local seed_repo="$case_dir/seed"
  local home="$case_dir/home"
  local state="$case_dir/state"
  local checkout="$home/.local/share/dotfiles/gemini-config"
  local dest="$home/.gemini/antigravity-cli/settings.json"
  local agents_dir="$home/Library/LaunchAgents"
  local local_bin="$home/.local/bin"
  local orca_dir="$case_dir/orca"
  mkdir -p "$home/.gemini/antigravity-cli" "$state" "$agents_dir" "$local_bin" "$orca_dir/profiles/local-default"

  setup_temp_dotfiles_repo "$repo"
  local managed_json='{"useG1Credits":false,"toolPermission":"proceed-in-sandbox","permissions":{"allow":["command(shellcheck)"]}}'
  init_mock_gemini_repo "$bare_repo" "$seed_repo" "$managed_json"

  # 他の検査対象をクリーン状態に揃える
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo >/dev/null
  mkdir -p "$home/.config/karabiner"
  cp "$repo/.config/karabiner/karabiner.json" "$home/.config/karabiner/karabiner.json"
  HOME="$home" DOTFILES_DIR="$repo" bash -c 'source "$DOTFILES_DIR/lib/aws.sh"; assemble_aws_config >/dev/null'
  printf '{"activeProfileId":"local-default","profiles":[{"id":"local-default"}]}\n' > "$orca_dir/orca-profile-index.json"
  printf '{"settings":{"terminalFontFamily":"Moralerspace Neon HW","terminalFontSize":20}}\n' > "$orca_dir/profiles/local-default/orca-data.json"
  cp "$repo/scripts/docker-disk-maintenance.sh" "$local_bin/docker-disk-maintenance"
  chmod +x "$local_bin/docker-disk-maintenance" 2>/dev/null || true
  sed "s|@@HOME@@|$home|g" "$repo/.config/launchd/com.u-kt.docker-disk-maintenance.plist" > "$agents_dir/com.u-kt.docker-disk-maintenance.plist"
  cp "$repo/scripts/disable-spotlight-indexing.sh" "$local_bin/disable-spotlight-indexing"
  chmod +x "$local_bin/disable-spotlight-indexing" 2>/dev/null || true

  # Antigravity 設定を同期
  HOME="$home" \
    DOTFILES_GEMINI_CONFIG_REPO="file://$bare_repo" \
    DOTFILES_GEMINI_CONFIG_DIR="$checkout" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_ANTIGRAVITY_SETTINGS_PATH="$dest" \
    bash -c '
      set -euo pipefail
      source "'"$repo"'/lib/antigravity.sh"
      sync_antigravity_settings
    ' >/dev/null

  # クリーン状態: install.sh check --summary -> exit 0・無出力
  local rc=0 out=""
  out="$(
    HOME="$home" \
      DOTFILES_DIR="$repo" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_LAUNCHAGENTS_DIR="$agents_dir" \
      DOTFILES_LOCAL_BIN_DIR="$local_bin" \
      ORCA_USER_DATA_PATH="$orca_dir" \
      DOTFILES_CODEX_BREW_LINK="$case_dir/no-codex" \
      DOTFILES_CHECK_SKIP_BREW=1 \
      DOTFILES_CHECK_SKIP_MISE=1 \
      DOTFILES_CHECK_SKIP_DEFAULTS=1 \
      DOTFILES_CHECK_SKIP_PNPM=1 \
      DOTFILES_CHECK_SKIP_SHADOW=1 \
      bash "$repo/install.sh" check --summary 2>&1
  )" || rc=$?
  [ "$rc" -eq 0 ] || fail "クリーン時の install.sh check --summary が exit $rc: $out"
  [ -z "$out" ] || fail "クリーン時の install.sh check --summary 出力が空ではありません: $out"

  # ドリフト発生 -> [Antigravity] セクション付きで exit 1
  python3 - "$dest" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as fh:
    data = json.load(fh)
data["useG1Credits"] = True
with open(path, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
PY

  rc=0
  out="$(
    HOME="$home" \
      DOTFILES_DIR="$repo" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_LAUNCHAGENTS_DIR="$agents_dir" \
      DOTFILES_LOCAL_BIN_DIR="$local_bin" \
      ORCA_USER_DATA_PATH="$orca_dir" \
      DOTFILES_CODEX_BREW_LINK="$case_dir/no-codex" \
      DOTFILES_CHECK_SKIP_BREW=1 \
      DOTFILES_CHECK_SKIP_MISE=1 \
      DOTFILES_CHECK_SKIP_DEFAULTS=1 \
      DOTFILES_CHECK_SKIP_PNPM=1 \
      DOTFILES_CHECK_SKIP_SHADOW=1 \
      bash "$repo/install.sh" check --summary 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "Antigravity ドリフト時に install.sh check --summary が exit $rc: $out"
  assert_contains "$out" "[Antigravity]"
  assert_contains "$out" "useG1Credits"

  # DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 でスキップ可能
  rc=0
  out="$(
    HOME="$home" \
      DOTFILES_DIR="$repo" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_LAUNCHAGENTS_DIR="$agents_dir" \
      DOTFILES_LOCAL_BIN_DIR="$local_bin" \
      ORCA_USER_DATA_PATH="$orca_dir" \
      DOTFILES_CODEX_BREW_LINK="$case_dir/no-codex" \
      DOTFILES_CHECK_SKIP_BREW=1 \
      DOTFILES_CHECK_SKIP_MISE=1 \
      DOTFILES_CHECK_SKIP_DEFAULTS=1 \
      DOTFILES_CHECK_SKIP_PNPM=1 \
      DOTFILES_CHECK_SKIP_SHADOW=1 \
      DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 \
      bash "$repo/install.sh" check --summary 2>&1
  )" || rc=$?
  [ "$rc" -eq 0 ] || fail "DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 で exit $rc: $out"
  [ -z "$out" ] || fail "DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 時の出力が空ではありません: $out"

  pass "install.sh check --summary への Antigravity 検査統合とスキップ制御"
}

test_fresh_clone_and_partial_merge
test_legacy_rm_ask_migration
test_three_way_retirement_and_dirty_checkout
test_check_antigravity_settings_readonly
test_offline_and_allow_skip_fallback
test_install_sh_check_integration

printf 'All Antigravity settings tests passed (%s cases).\n' "$PASS_COUNT"
