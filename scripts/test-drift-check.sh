#!/usr/bin/env bash
# Phase 1 ドリフト検査・3-way ハッシュ同期・保護スキップ・健全性検査の隔離テスト
# 実環境の $HOME や実リポジトリは一切変更しない。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "$HOME/.config/mise/config.toml" ]; then
  export MISE_TRUSTED_CONFIG_PATHS="${MISE_TRUSTED_CONFIG_PATHS:+$MISE_TRUSTED_CONFIG_PATHS:}$HOME/.config/mise/config.toml"
fi
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORK_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-drift-check.XXXXXX")"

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

# テスト用の最小リポジトリを $WORK_ROOT 配下に構築する（実リポジトリは参照コピーのみ）
setup_temp_repo() {
  local repo_dir="$1"
  mkdir -p "$repo_dir/.config/demo" "$repo_dir/.config/karabiner" "$repo_dir/.config/aws/config.d" "$repo_dir/.config/orca" "$repo_dir/.config/launchd"
  cp "$ROOT/install.sh" "$repo_dir/install.sh"
  chmod +x "$repo_dir/install.sh" 2>/dev/null || true
  cp -R "$ROOT/lib" "$repo_dir/lib"
  cp -R "$ROOT/scripts" "$repo_dir/scripts"

  cat > "$repo_dir/copy.conf" <<'EOF'
# @group demo
.config/demo/app.conf : $HOME/.config/demo/app.conf
.config/demo/extra.conf : $HOME/.config/demo/extra.conf
EOF

  printf 'version=1\n' > "$repo_dir/.config/demo/app.conf"
  printf 'extra=1\n' > "$repo_dir/.config/demo/extra.conf"
  printf '{"profiles":[]}\n' > "$repo_dir/.config/karabiner/karabiner.json"
  printf '[default]\nregion = ap-northeast-1\n' > "$repo_dir/.config/aws/config.d/00-defaults.conf"
  printf '{"terminalFontFamily":"Moralerspace Neon HW","terminalFontSize":20}\n' > "$repo_dir/.config/orca/settings.json"
  cp "$ROOT/.config/launchd/com.u-kt.dotfiles-drift-check.plist" "$repo_dir/.config/launchd/com.u-kt.dotfiles-drift-check.plist"
  cp "$ROOT/.config/launchd/com.u-kt.docker-disk-maintenance.plist" "$repo_dir/.config/launchd/com.u-kt.docker-disk-maintenance.plist"

  git -C "$repo_dir" init -q
  git -C "$repo_dir" config core.hooksPath hooks
}

# テスト 1: 3-way ハッシュ分類の全 6 状態 (missing-live / match / repo-changed / live-changed / conflict / untracked-diff)
test_three_way_classification() {
  local case_dir="$WORK_ROOT/case-classify"
  local repo="$case_dir/repo"
  local home="$case_dir/home"
  local state="$case_dir/state"
  mkdir -p "$home" "$state"
  setup_temp_repo "$repo"

  local status
  status="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      classify_copy_file "$DOTFILES_DIR/.config/demo/app.conf" "$HOME/.config/demo/app.conf"
    '
  )"
  [ "$status" = "missing-live" ] || fail "missing-live のはずが '$status'"

  # 状態記録なしで live != repo -> untracked-diff
  mkdir -p "$home/.config/demo"
  printf 'untracked-live\n' > "$home/.config/demo/app.conf"
  status="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      classify_copy_file "$DOTFILES_DIR/.config/demo/app.conf" "$HOME/.config/demo/app.conf"
    '
  )"
  [ "$status" = "untracked-diff" ] || fail "untracked-diff のはずが '$status'"

  # --force で同期して基準ハッシュを記録 -> match
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo --force >/dev/null
  status="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      classify_copy_file "$DOTFILES_DIR/.config/demo/app.conf" "$HOME/.config/demo/app.conf"
    '
  )"
  [ "$status" = "match" ] || fail "match のはずが '$status'"

  # repo 側のみ変更 -> repo-changed
  printf 'version=2\n' > "$repo/.config/demo/app.conf"
  status="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      classify_copy_file "$DOTFILES_DIR/.config/demo/app.conf" "$HOME/.config/demo/app.conf"
    '
  )"
  [ "$status" = "repo-changed" ] || fail "repo-changed のはずが '$status'"

  # repo を戻して live 側のみ変更 -> live-changed
  printf 'version=1\n' > "$repo/.config/demo/app.conf"
  printf 'live-edit\n' > "$home/.config/demo/app.conf"
  status="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      classify_copy_file "$DOTFILES_DIR/.config/demo/app.conf" "$HOME/.config/demo/app.conf"
    '
  )"
  [ "$status" = "live-changed" ] || fail "live-changed のはずが '$status'"

  # 双方を変更 -> conflict
  printf 'version=3\n' > "$repo/.config/demo/app.conf"
  status="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      classify_copy_file "$DOTFILES_DIR/.config/demo/app.conf" "$HOME/.config/demo/app.conf"
    '
  )"
  [ "$status" = "conflict" ] || fail "conflict のはずが '$status'"

  # check_copy_files が読み取り専用で conflict を検出して exit 1 を返す
  local check_out="" check_rc=0
  check_out="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      check_copy_files
    ' 2>&1
  )" || check_rc=$?
  [ "$check_rc" -eq 1 ] || fail "conflict があるのに check_copy_files が exit $check_rc を返しました"
  assert_contains "$check_out" "[conflict]"

  pass "3-way ハッシュ分類 6 状態 (missing-live/untracked-diff/match/repo-changed/live-changed/conflict)"
}

# テスト 2: 保護スキップと --force の位置非依存パース
test_conflict_protection_and_force() {
  local case_dir="$WORK_ROOT/case-conflict"
  local repo="$case_dir/repo"
  local home="$case_dir/home"
  local state="$case_dir/state"
  mkdir -p "$home" "$state"
  setup_temp_repo "$repo"

  # 初回適用 (missing-live は --force なしで適用可能)
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo >/dev/null
  [ "$(cat "$home/.config/demo/app.conf")" = "version=1" ] || fail "初回適用が反映されていません"

  # repo 側だけ変更 (repo-changed) は --force なしで自動更新される
  printf 'version=2\n' > "$repo/.config/demo/app.conf"
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo >/dev/null
  [ "$(cat "$home/.config/demo/app.conf")" = "version=2" ] || fail "repo-changed が更新されていません"

  # live 側だけ変更 (live-changed) は --force なしで拒否され、live が保護される
  printf 'live-only-edit\n' > "$home/.config/demo/app.conf"
  local out="" rc=0
  out="$(HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo 2>&1)" || rc=$?
  [ "$rc" -ne 0 ] || fail "live-changed に対して --force なしで成功してしまいました"
  assert_contains "$out" "保護スキップ (live-changed)"
  [ "$(cat "$home/.config/demo/app.conf")" = "live-only-edit" ] || fail "live-changed のファイルが上書きされました"

  # 双方変更 (conflict) も --force なしで拒否され、live が保護される
  printf 'version=3\n' > "$repo/.config/demo/app.conf"
  rc=0
  out="$(HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo 2>&1)" || rc=$?
  [ "$rc" -ne 0 ] || fail "conflict に対して --force なしで成功してしまいました"
  assert_contains "$out" "保護スキップ (conflict)"
  [ "$(cat "$home/.config/demo/app.conf")" = "live-only-edit" ] || fail "conflict のファイルが上書きされました"

  # --force が MODE より後ろでも適用できる
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo --force >/dev/null
  [ "$(cat "$home/.config/demo/app.conf")" = "version=3" ] || fail "末尾 --force で上書きされませんでした"

  # --force が MODE より前でも適用できる
  printf 'live-again\n' > "$home/.config/demo/app.conf"
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" --force config demo >/dev/null
  [ "$(cat "$home/.config/demo/app.conf")" = "version=3" ] || fail "先頭 --force で上書きされませんでした"

  pass "保護スキップ (live-changed/conflict) と --force の前後両位置適用"
}

# テスト 3: diff (読み取り専用) と pull 逆同期（一時リポジトリ上でのみ実行）
test_diff_and_pull_reverse_sync() {
  local case_dir="$WORK_ROOT/case-pull"
  local repo="$case_dir/repo"
  local home="$case_dir/home"
  local state="$case_dir/state"
  mkdir -p "$home" "$state"
  setup_temp_repo "$repo"

  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo >/dev/null
  printf 'pulled-from-live\n' > "$home/.config/demo/app.conf"

  local diff_out
  diff_out="$(HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" diff demo 2>&1)"
  assert_contains "$diff_out" "[live-changed]"
  assert_contains "$diff_out" "+pulled-from-live"
  [ "$(cat "$repo/.config/demo/app.conf")" = "version=1" ] || fail "diff がリポジトリファイルを変更しました"

  local pull_out
  pull_out="$(HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" pull .config/demo/app.conf 2>&1)"
  assert_contains "$pull_out" "逆同期:"
  [ "$(cat "$repo/.config/demo/app.conf")" = "pulled-from-live" ] || fail "pull が一時リポジトリへ反映されませんでした"

  # pull 後は applied-hashes.json も更新され match になる
  local status
  status="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      classify_copy_file "$DOTFILES_DIR/.config/demo/app.conf" "$HOME/.config/demo/app.conf"
    '
  )"
  [ "$status" = "match" ] || fail "pull 後の状態が match ではありません: $status"

  pass "install.sh diff (読み取り専用) と pull 逆同期 + 状態ハッシュ更新"
}

# テスト 4: バックアップ退避先 ($DOTFILES_STATE_DIR/backups/) と最新 3 件保持
test_backup_relocation_and_retention() {
  local case_dir="$WORK_ROOT/case-backup"
  local repo="$case_dir/repo"
  local home="$case_dir/home"
  local state="$case_dir/state"
  mkdir -p "$home" "$state"
  setup_temp_repo "$repo"

  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo >/dev/null

  # 5 回連続で --force 上書きし、バックアップを 5 回発生させる
  local i
  for i in 1 2 3 4 5; do
    printf 'live-before-%s\n' "$i" > "$home/.config/demo/app.conf"
    printf 'repo-v-%s\n' "$i" > "$repo/.config/demo/app.conf"
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo --force >/dev/null
  done

  # コピー先の隣に .backup.* が 1 件も残っていないこと
  local sibling_backups
  sibling_backups="$(find "$home/.config/demo" -maxdepth 1 -name '*.backup.*' | wc -l | tr -d ' ')"
  [ "$sibling_backups" -eq 0 ] || fail "コピー先の隣に .backup.* が作成されました ($sibling_backups 件)"

  # 状態ディレクトリ配下に正確に 3 件だけ残り、最新 3 件 (live-before-3/4/5) であること
  local stored_backups
  stored_backups="$(find "$state/backups" -type f -name '*app.conf' | wc -l | tr -d ' ')"
  [ "$stored_backups" -eq 3 ] || fail "バックアップ保持件数が 3 件ではありません: $stored_backups"

  local kept_contents
  kept_contents="$(find "$state/backups" -type f -name '*app.conf' -exec cat {} + | sort | tr '\n' ',')"
  [ "$kept_contents" = "live-before-3,live-before-4,live-before-5," ] \
    || fail "保持されたバックアップが最新 3 件ではありません: $kept_contents"

  pass "バックアップ退避先 (\$DOTFILES_STATE_DIR/backups/) と最新 3 件保持"
}

# テスト 5: LaunchAgent plist スキャナ
test_launchagents_hygiene() {
  local case_dir="$WORK_ROOT/case-launchagents"
  local agents_dir="$case_dir/LaunchAgents"
  local existing_script="$case_dir/ok.sh"
  local existing_wd="$case_dir/workdir"
  mkdir -p "$agents_dir" "$existing_wd"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$existing_script"

  # 正常な plist（直接実行 + セミコロン区切りの -c コマンド）のみ -> exit 0
  python3 - "$agents_dir" "$existing_script" "$existing_wd" <<'PY'
import os
import plistlib
import sys

agents_dir, script_path, wd = sys.argv[1:4]
valid_cases = {
    "com.test.valid.plist": {
        "Label": "com.test.valid",
        "ProgramArguments": ["/bin/bash", script_path],
        "WorkingDirectory": wd,
    },
    "com.test.valid-semicolon.plist": {
        "Label": "com.test.valid-semicolon",
        "ProgramArguments": ["/bin/bash", "-c", f"cd {wd}; {script_path}"],
    },
}
for fname, data in valid_cases.items():
    with open(os.path.join(agents_dir, fname), "wb") as fh:
        plistlib.dump(data, fh)
PY

  local out="" rc=0
  out="$(
    HOME="$case_dir" DOTFILES_LAUNCHAGENTS_DIR="$agents_dir" bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/doctor.sh"
      check_launchagents_hygiene
    ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 0 ] || fail "正常 plist のみで check_launchagents_hygiene が失敗しました (rc=$rc): $out"

  # 4 種類の破損 plist を配置 -> すべて検出すること
  python3 - "$agents_dir" "$existing_wd" <<'PY'
import os
import plistlib
import sys

agents_dir, wd = sys.argv[1:3]

cases = {
    "com.test.missing-arg0.plist": {
        "Label": "com.test.missing-arg0",
        "ProgramArguments": ["/nonexistent/bin/missing-tool"],
    },
    "com.test.missing-arg1.plist": {
        "Label": "com.test.missing-arg1",
        "ProgramArguments": ["/bin/bash", "/nonexistent/scripts/missing-script.sh"],
    },
    "com.test.missing-bash-c.plist": {
        "Label": "com.test.missing-bash-c",
        "ProgramArguments": ["/bin/bash", "-c", 'exec node "/nonexistent/hub/server.js"'],
    },
    "com.test.missing-wd.plist": {
        "Label": "com.test.missing-wd",
        "ProgramArguments": ["/bin/bash", "-c", "true"],
        "WorkingDirectory": "/nonexistent/workdir/missing",
    },
}

for fname, payload in cases.items():
    with open(os.path.join(agents_dir, fname), "wb") as fh:
        plistlib.dump(payload, fh)
PY

  rc=0
  out="$(
    HOME="$case_dir" DOTFILES_LAUNCHAGENTS_DIR="$agents_dir" bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/doctor.sh"
      check_launchagents_hygiene
    ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "破損 plist があるのに check_launchagents_hygiene が exit $rc を返しました"
  assert_contains "$out" "com.test.missing-arg0.plist"
  assert_contains "$out" "com.test.missing-arg1.plist"
  assert_contains "$out" "com.test.missing-bash-c.plist"
  assert_contains "$out" "/nonexistent/hub/server.js"
  assert_contains "$out" "com.test.missing-wd.plist"

  pass "LaunchAgent plist スキャナ (正常通過 + ProgramArguments[0]/[1]/-c/WorkingDirectory 検出)"
}

# テスト 6: ~/.local/bin 健全性検査
test_local_bin_hygiene() {
  local case_dir="$WORK_ROOT/case-local-bin"
  local bin_dir="$case_dir/bin"
  local real_target="$case_dir/real-tool"
  mkdir -p "$bin_dir"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$real_target"
  chmod +x "$real_target"
  ln -s "$real_target" "$bin_dir/good-link"
  cat > "$bin_dir/good-wrapper" <<EOF
#!/usr/bin/env bash
exec "$real_target" "\$@"
EOF

  local out="" rc=0
  out="$(
    HOME="$case_dir" DOTFILES_LOCAL_BIN_DIR="$bin_dir" bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/doctor.sh"
      check_local_bin_hygiene
    ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 0 ] || fail "健全な local/bin で check_local_bin_hygiene が失敗しました (rc=$rc): $out"

  # 4 種類の問題ファイルを配置
  ln -s "/nonexistent/target/binary" "$bin_dir/broken-link"
  cat > "$bin_dir/dead-wrapper" <<'EOF'
#!/usr/bin/env bash
exec /nonexistent/wrapped/tool "$@"
EOF
  printf 'tmp\n' > "$bin_dir/tool.tmp.1234"
  printf 'bak\n' > "$bin_dir/tool.backup.20260101"

  rc=0
  out="$(
    HOME="$case_dir" DOTFILES_LOCAL_BIN_DIR="$bin_dir" bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/doctor.sh"
      check_local_bin_hygiene
    ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "異常ファイルがあるのに check_local_bin_hygiene が exit $rc を返しました"
  assert_contains "$out" "broken-link"
  assert_contains "$out" "dead-wrapper"
  assert_contains "$out" "tool.tmp.1234"
  assert_contains "$out" "tool.backup.20260101"

  pass "local/bin 健全性検査 (壊れたリンク / 無効な exec ラッパー / .tmp.* / .backup.*)"
}

# テスト 7: 部分同期エンジンの --check (Orca / AWS config、読み取り専用保証)
test_partial_sync_checks() {
  local case_dir="$WORK_ROOT/case-partial"
  local orca_dir="$case_dir/orca"
  local profile_dir="$orca_dir/profiles/local-default"
  mkdir -p "$profile_dir"

  printf '{"activeProfileId":"local-default","profiles":[{"id":"local-default"}]}\n' > "$orca_dir/orca-profile-index.json"
  printf '{"settings":{"terminalFontFamily":"Moralerspace Neon HW","terminalFontSize":20,"theme":"light"}}\n' > "$profile_dir/orca-data.json"
  printf '{"terminalFontFamily":"Moralerspace Neon HW","terminalFontSize":20}\n' > "$case_dir/orca-desired.json"
  # Orca 起動中を模擬 (orca-runtime.json に自プロセス PID)
  printf '{"pid":%s}\n' "$$" > "$orca_dir/orca-runtime.json"

  local out="" rc=0
  out="$(ORCA_USER_DATA_PATH="$orca_dir" python3 "$ROOT/scripts/apply-orca-settings.py" "$case_dir/orca-desired.json" --check 2>&1)" || rc=$?
  [ "$rc" -eq 0 ] || fail "一致時の apply-orca-settings.py --check が exit $rc: $out"

  # 差分あり + Orca 起動中でも読み取り専用で exit 1 を返し、orca-data.json を書き換えない
  local before_orca
  before_orca="$(cat "$profile_dir/orca-data.json")"
  printf '{"terminalFontFamily":"Other Font","terminalFontSize":22}\n' > "$case_dir/orca-desired.json"
  rc=0
  out="$(ORCA_USER_DATA_PATH="$orca_dir" python3 "$ROOT/scripts/apply-orca-settings.py" "$case_dir/orca-desired.json" --check 2>&1)" || rc=$?
  [ "$rc" -eq 1 ] || fail "差分時の apply-orca-settings.py --check が exit $rc: $out"
  [ "$(cat "$profile_dir/orca-data.json")" = "$before_orca" ] || fail "apply-orca-settings.py --check が orca-data.json を書き換えました"

  # AWS config の check_aws_config: 一致=0 / live 余剰セクション検出=1 かつ 90-imported.conf 非作成
  local aws_repo="$case_dir/aws-repo"
  local aws_home="$case_dir/aws-home"
  mkdir -p "$aws_repo/.config/aws/config.d" "$aws_home/.aws"
  printf '[default]\nregion = ap-northeast-1\n' > "$aws_repo/.config/aws/config.d/00-defaults.conf"

  HOME="$aws_home" DOTFILES_DIR="$aws_repo" bash -c '
    set -euo pipefail
    source "'"$ROOT"'/lib/aws.sh"
    assemble_aws_config >/dev/null
    check_aws_config >/dev/null
  '

  printf '\n[profile live-only-extra]\nregion = us-east-1\n' >> "$aws_home/.aws/config"
  rc=0
  out="$(
    HOME="$aws_home" DOTFILES_DIR="$aws_repo" bash -c '
      set -euo pipefail
      source "'"$ROOT"'/lib/aws.sh"
      check_aws_config
    ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "AWS 余剰セクション時に check_aws_config が exit $rc: $out"
  assert_contains "$out" "[profile live-only-extra]"
  [ ! -e "$aws_repo/.config/aws/config.d/90-imported.conf" ] || fail "check_aws_config が 90-imported.conf を作成しました（読み取り専用違反）"

  pass "部分同期 --check (apply-orca-settings.py --check 起動中読み取り専用 + check_aws_config 余剰セクション検出)"
}

# テスト 8: scripts/cleanup-local-disk.sh が WORKSPACE_ROOT=/ を拒否する
test_cleanup_refuses_root_workspace() {
  local case_dir="$WORK_ROOT/case-cleanup"
  local fake_home="$case_dir/home"
  mkdir -p "$fake_home"

  local rc=0
  DOTFILES_CLEANUP_HOME="$fake_home" "$ROOT/scripts/cleanup-local-disk.sh" --workspace-root / >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || fail "cleanup-local-disk.sh が --workspace-root / を拒否しませんでした"

  rc=0
  DOTFILES_CLEANUP_HOME="$fake_home" DOTFILES_CLEANUP_WORKSPACE_ROOT=/ "$ROOT/scripts/cleanup-local-disk.sh" >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || fail "cleanup-local-disk.sh が DOTFILES_CLEANUP_WORKSPACE_ROOT=/ を拒否しませんでした"

  rc=0
  DOTFILES_CLEANUP_HOME="$fake_home" DOTFILES_WORKSPACE_ROOT=/ "$ROOT/scripts/cleanup-local-disk.sh" >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || fail "cleanup-local-disk.sh が DOTFILES_WORKSPACE_ROOT=/ を拒否しませんでした"

  rc=0
  DOTFILES_CLEANUP_HOME="$fake_home" DOTFILES_WORKSPACE_ROOT="" "$ROOT/scripts/cleanup-local-disk.sh" >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || fail "cleanup-local-disk.sh が空の DOTFILES_WORKSPACE_ROOT を拒否しませんでした"

  # git 管理外へコピーした配置先 (~/.local/bin 相当) でも --help と dry-run が成功すること
  local standalone_dir="$case_dir/standalone"
  mkdir -p "$standalone_dir"
  cp "$ROOT/scripts/cleanup-local-disk.sh" "$standalone_dir/dotfiles-cleanup-local-disk"
  bash "$standalone_dir/dotfiles-cleanup-local-disk" --help >/dev/null \
    || fail "git 管理外コピーの cleanup-local-disk が --help で失敗しました"
  DOTFILES_CLEANUP_HOME="$fake_home" DOTFILES_CLEANUP_WORKSPACE_ROOT="$fake_home/agent" \
    bash "$standalone_dir/dotfiles-cleanup-local-disk" --no-homebrew >/dev/null \
    || fail "git 管理外コピーの cleanup-local-disk が dry-run で失敗しました"

  pass "cleanup-local-disk.sh の WORKSPACE_ROOT='/' / 空文字ガードと git 管理外実行"
}

# テスト 9: install.sh check/doctor/--help と scripts/drift-check-alert.sh の結合動作
test_install_check_and_drift_alert() {
  local case_dir="$WORK_ROOT/case-e2e"
  local repo="$case_dir/repo"
  local home="$case_dir/home"
  local state="$case_dir/state"
  local agents_dir="$home/Library/LaunchAgents"
  local bin_dir="$home/.local/bin"
  local orca_dir="$case_dir/orca"
  local fake_bin="$case_dir/fake-bin"
  local env_file="$case_dir/alert.env"
  local curl_log="$case_dir/curl.log"
  mkdir -p "$home/.gemini/antigravity-cli" "$state" "$agents_dir" "$bin_dir" "$orca_dir/profiles/local-default" "$fake_bin"
  setup_temp_repo "$repo"

  # Antigravity 設定検査はこのケースではスキップし、外部ファイルへ書き込まないことを確認する
  printf '{"externalManaged":true}\n' > "$home/.gemini/antigravity-cli/settings.json"

  # クリーン状態を準備
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config demo >/dev/null
  mkdir -p "$home/.config/karabiner"
  cp "$repo/.config/karabiner/karabiner.json" "$home/.config/karabiner/karabiner.json"
  HOME="$home" DOTFILES_DIR="$repo" bash -c 'source "$DOTFILES_DIR/lib/aws.sh"; assemble_aws_config >/dev/null'
  printf '{"activeProfileId":"local-default","profiles":[{"id":"local-default"}]}\n' > "$orca_dir/orca-profile-index.json"
  printf '{"settings":{"terminalFontFamily":"Moralerspace Neon HW","terminalFontSize":20}}\n' > "$orca_dir/profiles/local-default/orca-data.json"
  # Docker / Spotlight スクリプトと LaunchAgent を一致させる
  cp "$repo/scripts/docker-disk-maintenance.sh" "$bin_dir/docker-disk-maintenance"
  chmod +x "$bin_dir/docker-disk-maintenance" 2>/dev/null || true
  sed "s|@@HOME@@|$home|g" "$repo/.config/launchd/com.u-kt.docker-disk-maintenance.plist" > "$agents_dir/com.u-kt.docker-disk-maintenance.plist"
  cp "$repo/scripts/disable-spotlight-indexing.sh" "$bin_dir/disable-spotlight-indexing"
  chmod +x "$bin_dir/disable-spotlight-indexing" 2>/dev/null || true

  # --help が MODE 一覧を返す
  local help_out
  help_out="$(bash "$repo/install.sh" --help)"
  assert_contains "$help_out" "check"
  assert_contains "$help_out" "doctor"
  assert_contains "$help_out" "diff"
  assert_contains "$help_out" "pull"
  assert_contains "$help_out" "config"
  assert_contains "$help_out" "drift-check"

  # クリーン状態: install.sh check --summary は無音・exit 0
  local clean_out="" clean_rc=0
  clean_out="$(
    HOME="$home" \
      DOTFILES_DIR="$repo" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_LAUNCHAGENTS_DIR="$agents_dir" \
      DOTFILES_LOCAL_BIN_DIR="$bin_dir" \
      ORCA_USER_DATA_PATH="$orca_dir" \
      DOTFILES_CODEX_BREW_LINK="$case_dir/no-codex" \
      DOTFILES_CHECK_SKIP_BREW=1 \
      DOTFILES_CHECK_SKIP_MISE=1 \
      DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 \
      DOTFILES_CHECK_SKIP_DEFAULTS=1 \
      DOTFILES_CHECK_SKIP_PNPM=1 \
      DOTFILES_CHECK_SKIP_SHADOW=1 \
      bash "$repo/install.sh" check --summary 2>&1
  )" || clean_rc=$?
  [ "$clean_rc" -eq 0 ] || fail "クリーン状態で install.sh check --summary が exit $clean_rc: $clean_out"
  [ -z "$clean_out" ] || fail "クリーン状態の --summary 出力が空ではありません: $clean_out"

  # Antigravity 設定が未変更のまま保持されていること
  [ "$(cat "$home/.gemini/antigravity-cli/settings.json")" = '{"externalManaged":true}' ] || fail "Antigravity 設定が変更されました"

  # fake curl を用意し、drift-check-alert.sh をテスト
  cat > "$fake_bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$DOTFILES_TEST_CURL_LOG"
EOF
  chmod +x "$fake_bin/curl"
  printf 'SLACK_WEBHOOK_URL=https://hooks.slack.invalid/services/TEST\n' > "$env_file"

  # クリーン時は無音・exit 0・curl 未呼出
  local alert_out="" alert_rc=0
  alert_out="$(
    HOME="$home" \
      DOTFILES_DIR="$repo" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_LAUNCHAGENTS_DIR="$agents_dir" \
      DOTFILES_LOCAL_BIN_DIR="$bin_dir" \
      ORCA_USER_DATA_PATH="$orca_dir" \
      DOTFILES_CODEX_BREW_LINK="$case_dir/no-codex" \
      DOTFILES_CHECK_SKIP_BREW=1 \
      DOTFILES_CHECK_SKIP_MISE=1 \
      DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 \
      DOTFILES_CHECK_SKIP_DEFAULTS=1 \
      DOTFILES_CHECK_SKIP_PNPM=1 \
      DOTFILES_CHECK_SKIP_SHADOW=1 \
      DOTFILES_DRIFT_CURL_BIN="$fake_bin/curl" \
      DOTFILES_TEST_CURL_LOG="$curl_log" \
      bash "$repo/scripts/drift-check-alert.sh" --repo-root "$repo" --env-file "$env_file" 2>&1
  )" || alert_rc=$?
  [ "$alert_rc" -eq 0 ] || fail "クリーン時の drift-check-alert.sh が exit $alert_rc: $alert_out"
  [ ! -e "$curl_log" ] || fail "クリーン時に Slack webhook が呼ばれました"

  # ドリフトを発生させる -> install.sh doctor は exit 1、drift-check-alert.sh は Slack 投稿して exit 1
  printf 'drifted-in-live\n' > "$home/.config/demo/app.conf"
  local doc_out="" doc_rc=0
  doc_out="$(
    HOME="$home" \
      DOTFILES_DIR="$repo" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_LAUNCHAGENTS_DIR="$agents_dir" \
      DOTFILES_LOCAL_BIN_DIR="$bin_dir" \
      ORCA_USER_DATA_PATH="$orca_dir" \
      DOTFILES_CODEX_BREW_LINK="$case_dir/no-codex" \
      DOTFILES_CHECK_SKIP_BREW=1 \
      DOTFILES_CHECK_SKIP_MISE=1 \
      DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 \
      DOTFILES_CHECK_SKIP_DEFAULTS=1 \
      DOTFILES_CHECK_SKIP_PNPM=1 \
      DOTFILES_CHECK_SKIP_SHADOW=1 \
      bash "$repo/install.sh" doctor 2>&1
  )" || doc_rc=$?
  [ "$doc_rc" -eq 1 ] || fail "ドリフト発生時の install.sh doctor が exit $doc_rc: $doc_out"
  assert_contains "$doc_out" "[live-changed]"

  alert_rc=0
  alert_out="$(
    HOME="$home" \
      DOTFILES_DIR="$repo" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_LAUNCHAGENTS_DIR="$agents_dir" \
      DOTFILES_LOCAL_BIN_DIR="$bin_dir" \
      ORCA_USER_DATA_PATH="$orca_dir" \
      DOTFILES_CODEX_BREW_LINK="$case_dir/no-codex" \
      DOTFILES_CHECK_SKIP_BREW=1 \
      DOTFILES_CHECK_SKIP_MISE=1 \
      DOTFILES_CHECK_SKIP_ANTIGRAVITY=1 \
      DOTFILES_CHECK_SKIP_DEFAULTS=1 \
      DOTFILES_CHECK_SKIP_PNPM=1 \
      DOTFILES_CHECK_SKIP_SHADOW=1 \
      DOTFILES_DRIFT_CURL_BIN="$fake_bin/curl" \
      DOTFILES_TEST_CURL_LOG="$curl_log" \
      bash "$repo/scripts/drift-check-alert.sh" --repo-root "$repo" --env-file "$env_file" 2>&1
  )" || alert_rc=$?
  [ "$alert_rc" -eq 1 ] || fail "ドリフト時の drift-check-alert.sh が exit $alert_rc: $alert_out"
  [ -f "$curl_log" ] || fail "ドリフト時に Slack webhook が呼ばれませんでした"
  assert_contains "$(cat "$curl_log")" "https://hooks.slack.invalid/services/TEST"

  pass "install.sh check/doctor/--help と scripts/drift-check-alert.sh の結合検証"
}

# サブシェルの関数ごとに HOME などを切り替えるため、変更が外に残らない警告を止める。
# shellcheck disable=SC2030,SC2031
test_host_additions() (
  export HOME="$WORK_ROOT/additions/home"
  export DOTFILES_DIR="$WORK_ROOT/additions/repo"
  export DOTFILES_STATE_DIR="$WORK_ROOT/additions/state"
  local repo="$DOTFILES_DIR"
  setup_temp_repo "$repo"
  mkdir -p "$HOME"
  cat > "$repo/copy.conf" <<'EOF'
# @group shell
zshenv : $HOME/.zshenv
zprofile : $HOME/.zprofile
gitconfig : $HOME/.gitconfig
EOF
  printf 'export NODE_PATH=before\n' > "$repo/zshenv"
  cp "$repo/zshenv" "$HOME/.zshenv"
  cat > "$repo/agent-blocks" <<'EOF'
# >>> agent-host: T3 Code telemetry >>>
export T3CODE_TELEMETRY_ENABLED=false
# <<< agent-host: T3 Code telemetry <<<
# >>> agent-host: local-bin PATH >>>
export PATH="$HOME/.local/bin:$PATH"
# <<< agent-host: local-bin PATH <<<
EOF
  cat "$repo/agent-blocks" >> "$HOME/.zshenv"
  chmod 640 "$HOME/.zshenv"
  cat > "$repo/docker" <<'EOF'
# The following lines were added by Docker Desktop to add commands to your PATH.
export PATH="$PATH:/Users/demo/.docker/bin"
# End of Docker Desktop section.

EOF
  printf 'export PATH=/bin\n' > "$repo/zprofile"
  cat >> "$repo/docker" <<'EOF'
eval "$(/opt/homebrew/bin/brew shellenv)"

EOF
  cat > "$repo/codex" <<'EOF'
# >>> Codex installer >>>
export PATH="$HOME/.local/bin:$PATH"
# <<< Codex installer <<<
EOF
  cat "$repo/docker" "$repo/zprofile" "$repo/codex" > "$HOME/.zprofile"
  printf '[init]\n\tdefaultBranch = main\n' > "$repo/gitconfig"
  printf '[credential "https://github.com"]\n\thelper = demo\n[author]\n\tname = Local\n' > "$repo/local"
  cat "$repo/gitconfig" "$repo/local" > "$HOME/.gitconfig"
  bash "$repo/install.sh" config shell >/dev/null
  echo 'export NODE_PATH=after' > "$repo/zshenv"
  echo 'export PATH=/usr/bin' > "$repo/zprofile"
  echo '# updated' >> "$repo/gitconfig"
  bash "$repo/install.sh" config shell >/dev/null
  bash "$repo/install.sh" config shell >/dev/null
  python3 -c 'import os, stat; assert stat.S_IMODE(os.stat(os.path.expanduser("~/.zshenv")).st_mode) == 0o640'
  cmp "$HOME/.zshenv" <(cat "$repo/zshenv" "$repo/agent-blocks")
  cmp "$HOME/.zprofile" <(cat "$repo/docker" "$repo/zprofile" "$repo/codex")
  cmp "$HOME/.gitconfig" <(cat "$repo/gitconfig" "$repo/local")
  bash -c 'source "$DOTFILES_DIR/lib/copy.sh"; check_copy_files' >/dev/null
  echo 'export LOCAL=1' >> "$HOME/.zshenv"
  if bash "$repo/install.sh" config shell >/dev/null 2>&1; then
    fail "利用者の変更を保護できませんでした"
  fi
  sed 's/defaultBranch = main/defaultBranch = demo/' "$HOME/.gitconfig" > "$HOME/edited"
  mv "$HOME/edited" "$HOME/.gitconfig"
  bash "$repo/install.sh" pull "$HOME/.gitconfig" >/dev/null
  grep -q 'defaultBranch = demo' "$repo/gitconfig" || fail "管理部分が逆同期されませんでした"
  ! grep -q 'helper = demo' "$repo/gitconfig" || fail "Git の追記が逆同期されました"
  echo '[local]' >> "$HOME/.gitconfig"
  local file
  for file in .gitconfig .zshenv; do
    cp "$HOME/$file" "$repo/$file.before"
    if bash "$repo/install.sh" pull "$HOME/$file" >/dev/null 2>&1; then
      fail "追記の後に編集がある $file を逆同期しました"
    fi
  done
  if bash "$repo/install.sh" config shell --force >/dev/null 2>&1; then
    fail "追記を分離できない設定を強制上書きしました"
  fi
  for file in .gitconfig .zshenv; do
    cmp "$HOME/$file" "$repo/$file.before"
  done
)

# サブシェルの関数ごとに HOME などを切り替えるため、変更が外に残らない警告を止める。
# shellcheck disable=SC2030,SC2031
test_docker_disk_maintenance() (
  export HOME="$WORK_ROOT/docker"
  export DOTFILES_DIR="$ROOT"
  export DOTFILES_STATE_DIR="$HOME/state"
  unset DOTFILES_LOCAL_BIN_DIR DOTFILES_LAUNCHAGENTS_DIR
  local hosts="$HOME/agent/projects/agent-host/references/hosts.tsv"
  local settings="$HOME/Library/Group Containers/group.com.docker/settings-store.json"
  local script="$HOME/.local/bin/docker-disk-maintenance"
  local plist="$HOME/Library/LaunchAgents/com.u-kt.docker-disk-maintenance.plist"
  local host=worker out rc=0
  mkdir -p "$(dirname "$settings")" "$(dirname "$hosts")"
  printf '{"AutoStart":true}\n' > "$settings"

  hostname() { [ "$1" = -s ] && echo "$host"; }
  launchctl() { echo "$*" >> "$HOME/launchctl.log"; }
  source "$ROOT/lib/copy.sh"
  source "$ROOT/lib/docker.sh"

  install_docker_disk_maintenance >/dev/null
  grep -Fxq "bootstrap gui/$(id -u) $plist" "$HOME/launchctl.log" || fail "hosts.tsv がない Mac で LaunchAgent を登録しませんでした"
  check_docker_settings >/dev/null

  printf 'host\tagents\troles\nworker\tyes\t-\nclient\tno\t-\n' > "$hosts"
  : > "$HOME/launchctl.log"
  out="$(check_docker_settings)" || rc=$?
  [ "$rc" -eq 1 ] && [ -f "$plist" ] || fail "実行ホストに残った plist を読み取り専用で検出できませんでした"
  assert_contains "$out" "$plist"
  rm "$script"
  out="$(install_docker_disk_maintenance)"
  assert_contains "$out" "削除:     $plist"
  [ "$(<"$HOME/launchctl.log")" = "bootout gui/$(id -u) $plist" ] || fail "実行ホストでは LaunchAgent の解除だけを行います"
  cmp "$ROOT/scripts/docker-disk-maintenance.sh" "$script"
  [ ! -e "$plist" ] || fail "実行ホストに plist が残っています"
  check_docker_settings >/dev/null

  : > "$HOME/launchctl.log"
  install_docker_disk_maintenance >/dev/null
  [ ! -s "$HOME/launchctl.log" ] && [ ! -e "$plist" ] || fail "実行ホストで LaunchAgent を再登録しました"

  host=client
  install_docker_disk_maintenance >/dev/null
  grep -Fxq "bootstrap gui/$(id -u) $plist" "$HOME/launchctl.log" || fail "agents=no で LaunchAgent を登録しませんでした"
  check_docker_settings >/dev/null
)

# サブシェルの関数ごとに HOME などを切り替えるため、変更が外に残らない警告を止める。
# shellcheck disable=SC2030,SC2031
test_docker_without_cli() (
  export HOME="$WORK_ROOT/no-docker"
  export DOTFILES_DOCKER_LOG_DIR="$HOME/logs"
  mkdir -p "$HOME"
  local out
  # Docker.app 内の CLI が見つかる Mac でも未導入の状態を再現する。
  out="$(bash -c '
    command() { [ "$*" != "-v docker" ] && builtin command "$@"; }
    source "$1" --force
  ' _ "$ROOT/scripts/docker-disk-maintenance.sh")" || fail "docker がないときに --force が失敗しました"
  assert_contains "$out" "docker コマンドが見つからないため prune をスキップ"
)

test_docker_disk_maintenance
pass "Docker の LaunchAgent を実行ホストでは解除し、ほかの Mac では登録する"
test_docker_without_cli
pass "docker がないときは prune をスキップして正常終了する"
test_host_additions
pass "agent-host と Docker Desktop、Git の追記を残し管理部分だけ同期する"
test_three_way_classification
test_conflict_protection_and_force
test_diff_and_pull_reverse_sync
test_backup_relocation_and_retention
test_launchagents_hygiene
test_local_bin_hygiene
test_partial_sync_checks
test_cleanup_refuses_root_workspace
test_install_check_and_drift_alert

printf 'All drift-check tests passed (%s cases).\n' "$PASS_COUNT"
