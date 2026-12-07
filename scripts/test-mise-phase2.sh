#!/usr/bin/env bash
# Phase 2 mise 移行（global.toml / lib/mise.sh / install.sh / doctor 競合検査）の隔離テスト
# ネットワーク通信および実環境の $HOME・実リポジトリへの書き込みは一切行わない。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "$HOME/.config/mise/config.toml" ]; then
  export MISE_TRUSTED_CONFIG_PATHS="${MISE_TRUSTED_CONFIG_PATHS:+$MISE_TRUSTED_CONFIG_PATHS:}$HOME/.config/mise/config.toml"
fi
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORK_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-mise-phase2.XXXXXX")"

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

assert_not_contains() {
  local text="$1"
  local unexpected="$2"
  if grep -Fq -- "$unexpected" <<< "$text"; then
    fail "出力に想定外の '$unexpected' が含まれています:\n$text"
  fi
}

# テスト用の最小リポジトリを $WORK_ROOT 配下に構築する
setup_temp_repo() {
  local repo_dir="$1"
  mkdir -p "$repo_dir/.config/mise" "$repo_dir/.config/karabiner" "$repo_dir/.config/aws/config.d" "$repo_dir/.config/orca" "$repo_dir/.config/launchd"
  cp "$ROOT/install.sh" "$repo_dir/install.sh"
  chmod +x "$repo_dir/install.sh" 2>/dev/null || true
  cp -R "$ROOT/lib" "$repo_dir/lib"
  cp -R "$ROOT/scripts" "$repo_dir/scripts"
  cp "$ROOT/.config/mise/global.toml" "$repo_dir/.config/mise/global.toml"

  cat > "$repo_dir/copy.conf" <<'EOF'
# @group mise
.config/mise/global.toml : $HOME/.config/mise/config.toml
EOF

  printf '{"profiles":[]}\n' > "$repo_dir/.config/karabiner/karabiner.json"
  printf '[default]\nregion = ap-northeast-1\n' > "$repo_dir/.config/aws/config.d/00-defaults.conf"
  printf '{"terminalFontFamily":"Moralerspace Neon HW","terminalFontSize":20}\n' > "$repo_dir/.config/orca/settings.json"
  cp "$ROOT/.config/launchd/com.u-kt.dotfiles-drift-check.plist" "$repo_dir/.config/launchd/com.u-kt.dotfiles-drift-check.plist"
  cp "$ROOT/.config/launchd/com.u-kt.docker-disk-maintenance.plist" "$repo_dir/.config/launchd/com.u-kt.docker-disk-maintenance.plist"

  git -C "$repo_dir" init -q
  git -C "$repo_dir" config core.hooksPath hooks
}

# モック mise バイナリを作成する
create_fake_mise() {
  local bin_path="$1"
  cat > "$bin_path" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if [ -n "${FAKE_MISE_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$FAKE_MISE_LOG"
fi

case "${1:-}" in
  install)
    exit "${FAKE_MISE_INSTALL_RC:-0}"
    ;;
  reshim)
    exit "${FAKE_MISE_RESHIM_RC:-0}"
    ;;
  lock)
    if [ "${2:-}" = "--global" ] && [ "${3:-}" = "--bump" ]; then
      if [ "${FAKE_MISE_BUMP_RC:-0}" -ne 0 ]; then
        exit "${FAKE_MISE_BUMP_RC}"
      fi
      config_dir="${MISE_CONFIG_DIR:-$HOME/.config/mise}"
      mkdir -p "$config_dir"
      printf '%s\n' "${FAKE_MISE_BUMP_CONTENT:-# bumped lock v2}" > "$config_dir/mise.lock"
      exit 0
    fi
    if [ "${2:-}" = "--global" ] && [ "${3:-}" = "--check" ]; then
      if [ -n "${FAKE_MISE_LOCK_CHECK_MSG:-}" ]; then
        printf '%s\n' "$FAKE_MISE_LOCK_CHECK_MSG"
      fi
      exit "${FAKE_MISE_LOCK_CHECK_RC:-0}"
    fi
    ;;
  ls)
    if [ -n "${FAKE_MISE_MISSING_OUT:-}" ]; then
      printf '%s\n' "$FAKE_MISE_MISSING_OUT"
    fi
    exit "${FAKE_MISE_LS_RC:-0}"
    ;;
esac

echo "unexpected fake mise args: $*" >&2
exit 2
EOF
  chmod +x "$bin_path"
}

# テスト 1: .config/mise/global.toml・.config/npm/npmrc・Brewfile・廃止ファイルの構成検査
test_global_toml_and_repo_layout() {
  python3 - "$ROOT" <<'PY'
import os
import sys
import tomllib

root = sys.argv[1]
toml_path = os.path.join(root, ".config", "mise", "global.toml")
with open(toml_path, "rb") as fh:
    data = tomllib.load(fh)

settings = data.get("settings") or {}
idiomatic = settings.get("idiomatic_version_file_enable_tools") or []
for required_tool in ("node", "terraform"):
    assert required_tool in idiomatic, f"idiomatic_version_file_enable_tools に {required_tool} がありません"
assert settings.get("not_found_auto_install") is False, "not_found_auto_install は false である必要があります"
assert settings.get("lockfile") is True, "lockfile は true である必要があります"
assert "macos-arm64" in (settings.get("lockfile_platforms") or []), "lockfile_platforms に macos-arm64 がありません"

env = data.get("env") or {}
node_path = env.get("NODE_PATH", "")
assert ".local/share/npm-global/lib/node_modules" in node_path, f"NODE_PATH が期待と異なります: {node_path}"

tools = data.get("tools") or {}
assert tools.get("node") == ["26", "24.19.0", "22"], f"node の複数版宣言が期待と異なります: {tools.get('node')!r}"

required_tools = [
    "node",
    "python",
    "java",
    "bun",
    "rust",
    "zig",
    "gradle",
    "kotlin",
    "aqua:aws/aws-cli",
    "cloudflared",
    "gitleaks",
    "infracost",
    "terraform",
    "tflint",
    "trivy",
    "cargo-nextest",
    "github:Dicklesworthstone/coding_agent_session_search",
    "direnv",
    "docker-compose",
    "fzf",
    "gh",
    "glow",
    "github:googleworkspace/cli",
    "just",
    "mkcert",
    "aqua:neovim/neovim",
    "pnpm",
    "ripgrep",
    "shellcheck",
    "shfmt",
    "taplo",
    "uv",
    "yq",
]
missing = [k for k in required_tools if k not in tools]
assert not missing, f"global.toml [tools] に必須キーが不足しています: {missing}"

aws_cli = tools.get("aqua:aws/aws-cli")
assert isinstance(aws_cli, dict) and aws_cli.get("symlink_bins") is True, "aqua:aws/aws-cli は symlink_bins = true が必須です"

npmrc_path = os.path.join(root, ".config", "npm", "npmrc")
with open(npmrc_path, "r", encoding="utf-8") as fh:
    npmrc = fh.read()
assert "prefix=${HOME}/.local/share/npm-global" in npmrc, ".config/npm/npmrc に prefix 指定がありません"

brewfile_path = os.path.join(root, "Brewfile")
with open(brewfile_path, "r", encoding="utf-8") as fh:
    brewfile = fh.read()
assert "brew 'mise'" in brewfile, "Brewfile に brew 'mise' がありません"
for migrated in (
    "brew 'node'",
    "brew 'tfenv'",
    "brew 'googleworkspace-cli'",
    "cask 'terraform-linters/tap/tflint'",
):
    assert migrated not in brewfile, f"移行済み項目が Brewfile に残っています: {migrated}"
PY

  pass ".config/mise/global.toml 構文・必須キー・.config/npm/npmrc・Brewfile 構成確認"
}

# テスト 2: 実 mise バイナリによる隔離オフライン検査 (node 複数版・.node-version/.nvmrc・shim NODE_PATH・lock --check)
test_mise_offline_multiversion_and_shims() {
  if ! command -v mise &>/dev/null; then
    printf 'SKIP: mise 未導入環境のため実バイナリオフライン検査をスキップします\n'
    return 0
  fi

  local case_dir="$WORK_ROOT/case-real-mise"
  local home="$case_dir/home"
  local cfg="$case_dir/config"
  local data="$case_dir/data"
  local cache="$case_dir/cache"
  local state="$case_dir/state"
  local outside="$case_dir/outside"
  local proj_nv="$case_dir/proj-node-version"
  local proj_nvmrc="$case_dir/proj-nvmrc"

  mkdir -p \
    "$home" "$cfg" "$cache" "$state" "$outside" "$proj_nv" "$proj_nvmrc" \
    "$data/installs/node/26.0.0/bin" \
    "$data/installs/node/24.19.0/bin" \
    "$data/installs/node/22.14.0/bin"

  local ver
  for ver in 26.0.0 24.19.0 22.14.0; do
    cat > "$data/installs/node/$ver/bin/node" <<EOF
#!/usr/bin/env bash
printf 'v%s NODE_PATH=%s\n' '$ver' "\${NODE_PATH:-}"
EOF
    chmod +x "$data/installs/node/$ver/bin/node"
  done

  cp "$ROOT/.config/mise/global.toml" "$cfg/config.toml"
  printf '24.19.0\n' > "$proj_nv/.node-version"
  printf '22\n' > "$proj_nvmrc/.nvmrc"

  local which_outside which_nv which_nvmrc
  which_outside="$(
    cd "$outside"
    HOME="$home" MISE_CONFIG_DIR="$cfg" MISE_DATA_DIR="$data" MISE_CACHE_DIR="$cache" MISE_STATE_DIR="$state" \
      MISE_TRUSTED_CONFIG_PATHS="$case_dir" MISE_OFFLINE=1 \
      mise which node 2>/dev/null
  )"
  assert_contains "$which_outside" "/installs/node/26.0.0/bin/node"

  which_nv="$(
    cd "$proj_nv"
    HOME="$home" MISE_CONFIG_DIR="$cfg" MISE_DATA_DIR="$data" MISE_CACHE_DIR="$cache" MISE_STATE_DIR="$state" \
      MISE_TRUSTED_CONFIG_PATHS="$case_dir" MISE_OFFLINE=1 \
      mise which node 2>/dev/null
  )"
  assert_contains "$which_nv" "/installs/node/24.19.0/bin/node"

  which_nvmrc="$(
    cd "$proj_nvmrc"
    HOME="$home" MISE_CONFIG_DIR="$cfg" MISE_DATA_DIR="$data" MISE_CACHE_DIR="$cache" MISE_STATE_DIR="$state" \
      MISE_TRUSTED_CONFIG_PATHS="$case_dir" MISE_OFFLINE=1 \
      mise which node 2>/dev/null
  )"
  assert_contains "$which_nvmrc" "/installs/node/22.14.0/bin/node"

  # reshim 後の shim 実行で版切替と [env] NODE_PATH 伝播を確認する
  (
    cd "$outside"
    HOME="$home" MISE_CONFIG_DIR="$cfg" MISE_DATA_DIR="$data" MISE_CACHE_DIR="$cache" MISE_STATE_DIR="$state" \
      MISE_TRUSTED_CONFIG_PATHS="$case_dir" MISE_OFFLINE=1 \
      mise reshim 2>/dev/null
  )

  local expected_node_path="$home/.local/share/npm-global/lib/node_modules"
  local shim_outside shim_nv shim_nvmrc
  shim_outside="$(
    cd "$outside"
    HOME="$home" MISE_CONFIG_DIR="$cfg" MISE_DATA_DIR="$data" MISE_CACHE_DIR="$cache" MISE_STATE_DIR="$state" \
      MISE_TRUSTED_CONFIG_PATHS="$case_dir" MISE_OFFLINE=1 \
      "$data/shims/node" 2>/dev/null
  )"
  [ "$shim_outside" = "v26.0.0 NODE_PATH=$expected_node_path" ] || fail "既定 shim 実行結果が期待と異なります: $shim_outside"

  shim_nv="$(
    cd "$proj_nv"
    HOME="$home" MISE_CONFIG_DIR="$cfg" MISE_DATA_DIR="$data" MISE_CACHE_DIR="$cache" MISE_STATE_DIR="$state" \
      MISE_TRUSTED_CONFIG_PATHS="$case_dir" MISE_OFFLINE=1 \
      "$data/shims/node" 2>/dev/null
  )"
  [ "$shim_nv" = "v24.19.0 NODE_PATH=$expected_node_path" ] || fail ".node-version shim 実行結果が期待と異なります: $shim_nv"

  shim_nvmrc="$(
    cd "$proj_nvmrc"
    HOME="$home" MISE_CONFIG_DIR="$cfg" MISE_DATA_DIR="$data" MISE_CACHE_DIR="$cache" MISE_STATE_DIR="$state" \
      MISE_TRUSTED_CONFIG_PATHS="$case_dir" MISE_OFFLINE=1 \
      "$data/shims/node" 2>/dev/null
  )"
  [ "$shim_nvmrc" = "v22.14.0 NODE_PATH=$expected_node_path" ] || fail ".nvmrc shim 実行結果が期待と異なります: $shim_nvmrc"

  # mise.lock 未存在時の lock --global --check はオフラインで非 0 を返す
  local lock_rc=0
  (
    cd "$outside"
    HOME="$home" MISE_CONFIG_DIR="$cfg" MISE_DATA_DIR="$data" MISE_CACHE_DIR="$cache" MISE_STATE_DIR="$state" \
      MISE_TRUSTED_CONFIG_PATHS="$case_dir" MISE_OFFLINE=1 \
      mise lock --global --check >/dev/null 2>&1
  ) || lock_rc=$?
  [ "$lock_rc" -ne 0 ] || fail "mise.lock 不在時に mise lock --global --check が 0 を返しました"

  pass "実 mise オフライン隔離検査 (node 複数版・.node-version/.nvmrc・shim NODE_PATH・lock --check)"
}

# テスト 3: lib/mise.sh の sync_mise_lock / ensure_mise_tools / upgrade_mise_tools
test_lib_mise_ensure_upgrade_and_sync_lock() {
  local case_dir="$WORK_ROOT/case-lib-mise"
  local repo="$case_dir/repo"
  local home="$case_dir/home"
  local state="$case_dir/state"
  local fake_mise="$case_dir/fake-mise"
  local log_file="$case_dir/mise.log"
  mkdir -p "$home" "$state"
  setup_temp_repo "$repo"
  create_fake_mise "$fake_mise"

  # 3-1. global.lock 未存在時: sync_mise_lock は何もしない・ensure_mise_tools は --locked なしで install + reshim
  : > "$log_file"
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
    DOTFILES_MISE_BIN="$fake_mise" FAKE_MISE_LOG="$log_file" \
    bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      source "$DOTFILES_DIR/lib/mise.sh"
      ensure_mise_tools
    ' >/dev/null

  [ -f "$home/.config/mise/config.toml" ] || fail "ensure_mise_tools が config.toml を同期していません"
  [ ! -e "$home/.config/mise/mise.lock" ] || fail "global.lock 未存在なのに mise.lock が作成されました"
  local log_text
  log_text="$(cat "$log_file")"
  assert_contains "$log_text" "install"
  assert_not_contains "$log_text" "install --locked"
  assert_contains "$log_text" "reshim"

  # 3-2. global.lock 存在時: 3-way ハッシュ同期後に install --locked + reshim
  printf '# lock v1\n' > "$repo/.config/mise/global.lock"
  : > "$log_file"
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
    DOTFILES_MISE_BIN="$fake_mise" FAKE_MISE_LOG="$log_file" \
    bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      source "$DOTFILES_DIR/lib/mise.sh"
      ensure_mise_tools
    ' >/dev/null

  [ -f "$home/.config/mise/mise.lock" ] || fail "global.lock が mise.lock へ同期されていません"
  cmp -s "$repo/.config/mise/global.lock" "$home/.config/mise/mise.lock" || fail "mise.lock の内容が一致しません"
  log_text="$(cat "$log_file")"
  assert_contains "$log_text" "install --locked"
  assert_contains "$log_text" "reshim"

  # 3-3. sync_mise_lock の 3-way 保護スキップと DOTFILES_FORCE=1 上書き
  printf '# live edit\n' > "$home/.config/mise/mise.lock"
  local lock_conflict_rc=0
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
    bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      source "$DOTFILES_DIR/lib/mise.sh"
      sync_mise_lock
    ' >/dev/null 2>&1 || lock_conflict_rc=$?
  [ "$lock_conflict_rc" -ne 0 ] || fail "live 変更済みの mise.lock を --force なしで上書きしてしまいました"
  [ "$(cat "$home/.config/mise/mise.lock")" = "# live edit" ] || fail "保護スキップ時に mise.lock が書き換わりました"

  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" DOTFILES_FORCE=1 \
    bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      source "$DOTFILES_DIR/lib/mise.sh"
      sync_mise_lock
    ' >/dev/null
  cmp -s "$repo/.config/mise/global.lock" "$home/.config/mise/mise.lock" || fail "DOTFILES_FORCE=1 で mise.lock を復元できませんでした"

  # 3-4. mise 未導入時のエラー案内
  local missing_out="" missing_rc=0
  missing_out="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
      DOTFILES_MISE_BIN="$case_dir/no-such-mise" \
      bash -c '
        set -euo pipefail
        source "$DOTFILES_DIR/lib/copy.sh"
        source "$DOTFILES_DIR/lib/mise.sh"
        ensure_mise_tools
      ' 2>&1
  )" || missing_rc=$?
  [ "$missing_rc" -ne 0 ] || fail "mise 未導入時に ensure_mise_tools が成功してしまいました"
  assert_contains "$missing_out" "./install.sh brew mise"

  # 3-5. upgrade_mise_tools (オプションなし): lock --global --bump → install --locked → reshim、repo lock は未更新
  : > "$log_file"
  local up_out
  up_out="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
      DOTFILES_MISE_BIN="$fake_mise" FAKE_MISE_LOG="$log_file" FAKE_MISE_BUMP_CONTENT="# lock v2" \
      bash -c '
        set -euo pipefail
        source "$DOTFILES_DIR/lib/copy.sh"
        source "$DOTFILES_DIR/lib/mise.sh"
        upgrade_mise_tools
      ' 2>&1
  )"
  log_text="$(cat "$log_file")"
  assert_contains "$log_text" "lock --global --bump"
  assert_contains "$log_text" "install --locked"
  assert_contains "$log_text" "reshim"
  assert_contains "$up_out" "cp "
  [ "$(cat "$repo/.config/mise/global.lock")" = "# lock v1" ] || fail "--write-lock なしで repo global.lock が変更されました"
  [ "$(cat "$home/.config/mise/mise.lock")" = "# lock v2" ] || fail "live mise.lock が更新されていません"

  # 3-6. upgrade_mise_tools --write-lock: repo global.lock へ書き戻し + ハッシュ更新 (match)
  # live が既に # lock v2 で repo と異なるため、DOTFILES_FORCE=1 で同期後に bump して書き戻しを検証する
  : > "$log_file"
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" DOTFILES_FORCE=1 \
    DOTFILES_MISE_BIN="$fake_mise" FAKE_MISE_LOG="$log_file" FAKE_MISE_BUMP_CONTENT="# lock v3" \
    bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      source "$DOTFILES_DIR/lib/mise.sh"
      upgrade_mise_tools --write-lock
    ' >/dev/null
  [ "$(cat "$repo/.config/mise/global.lock")" = "# lock v3" ] || fail "--write-lock で repo global.lock へ書き戻されていません"
  local lock_status
  lock_status="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
      bash -c '
        set -euo pipefail
        source "$DOTFILES_DIR/lib/copy.sh"
        classify_copy_file "$DOTFILES_DIR/.config/mise/global.lock" "$HOME/.config/mise/mise.lock"
      '
  )"
  [ "$lock_status" = "match" ] || fail "--write-lock 後の lock 状態が match ではありません: $lock_status"

  # 3-7. upgrade_mise_tools 未知オプション -> exit 2
  local bad_rc=0
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
    DOTFILES_MISE_BIN="$fake_mise" \
    bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      source "$DOTFILES_DIR/lib/mise.sh"
      upgrade_mise_tools --unknown-flag
    ' >/dev/null 2>&1 || bad_rc=$?
  [ "$bad_rc" -eq 2 ] || fail "upgrade_mise_tools 未知オプションが exit 2 ではなく $bad_rc を返しました"

  pass "lib/mise.sh (ensure_mise_tools / sync_mise_lock / upgrade_mise_tools / --write-lock)"
}

# テスト 4: lib/mise.sh の check_mise_audit (skip / clean / missing / lock check failure / drift)
test_lib_mise_check_audit() {
  local case_dir="$WORK_ROOT/case-audit"
  local repo="$case_dir/repo"
  local home="$case_dir/home"
  local state="$case_dir/state"
  local fake_mise="$case_dir/fake-mise"
  mkdir -p "$home/.config/mise" "$state"
  setup_temp_repo "$repo"
  create_fake_mise "$fake_mise"

  # 4-1. DOTFILES_CHECK_SKIP_MISE=1 -> exit 2
  local rc=0 out=""
  out="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
      DOTFILES_CHECK_SKIP_MISE=1 DOTFILES_MISE_BIN="$fake_mise" \
      bash -c '
        set -euo pipefail
        source "$DOTFILES_DIR/lib/copy.sh"
        source "$DOTFILES_DIR/lib/mise.sh"
        check_mise_audit
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 2 ] || fail "DOTFILES_CHECK_SKIP_MISE=1 で exit 2 ではなく $rc を返しました: $out"

  # 4-2. クリーン状態 (ヘッダ行のみの ls --missing は未導入なしと判定) -> exit 0
  printf '# lock v1\n' > "$repo/.config/mise/global.lock"
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
    DOTFILES_MISE_BIN="$fake_mise" \
    bash -c '
      set -euo pipefail
      source "$DOTFILES_DIR/lib/copy.sh"
      source "$DOTFILES_DIR/lib/mise.sh"
      sync_mise_lock >/dev/null
    '
  rc=0
  out="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
      DOTFILES_MISE_BIN="$fake_mise" FAKE_MISE_MISSING_OUT="Tool  Version  Source  Requested" \
      bash -c '
        set -euo pipefail
        source "$DOTFILES_DIR/lib/copy.sh"
        source "$DOTFILES_DIR/lib/mise.sh"
        check_mise_audit
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 0 ] || fail "クリーン状態で check_mise_audit が exit $rc: $out"
  assert_contains "$out" "未導入なし"

  # 4-3. 未導入ツール検出 -> exit 1
  rc=0
  out="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
      DOTFILES_MISE_BIN="$fake_mise" FAKE_MISE_MISSING_OUT="ripgrep  14.1.1  ~/.config/mise/config.toml  latest" \
      bash -c '
        set -euo pipefail
        source "$DOTFILES_DIR/lib/copy.sh"
        source "$DOTFILES_DIR/lib/mise.sh"
        check_mise_audit
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "未導入ツールありで check_mise_audit が exit $rc: $out"
  assert_contains "$out" "ripgrep"

  # 4-4. mise lock --global --check 失敗 -> exit 1
  rc=0
  out="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
      DOTFILES_MISE_BIN="$fake_mise" FAKE_MISE_LOCK_CHECK_RC=1 FAKE_MISE_LOCK_CHECK_MSG="lockfile mismatch" \
      bash -c '
        set -euo pipefail
        source "$DOTFILES_DIR/lib/copy.sh"
        source "$DOTFILES_DIR/lib/mise.sh"
        check_mise_audit
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "lock --check 失敗時に check_mise_audit が exit $rc: $out"
  assert_contains "$out" "lockfile mismatch"

  # 4-5. live mise.lock のドリフト検出 -> exit 1
  printf '# drifted live lock\n' > "$home/.config/mise/mise.lock"
  rc=0
  out="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
      DOTFILES_MISE_BIN="$fake_mise" \
      bash -c '
        set -euo pipefail
        source "$DOTFILES_DIR/lib/copy.sh"
        source "$DOTFILES_DIR/lib/mise.sh"
        check_mise_audit
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "mise.lock ドリフト時に check_mise_audit が exit $rc: $out"
  assert_contains "$out" "live-changed"

  # 4-6. repo に global.lock がないのに live に mise.lock がある -> exit 1
  rm -f "$repo/.config/mise/global.lock"
  rc=0
  out="$(
    HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
      DOTFILES_MISE_BIN="$fake_mise" \
      bash -c '
        set -euo pipefail
        source "$DOTFILES_DIR/lib/copy.sh"
        source "$DOTFILES_DIR/lib/mise.sh"
        check_mise_audit
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "repo global.lock 未登録かつ live mise.lock 存在時に check_mise_audit が exit $rc: $out"
  assert_contains "$out" "未登録"

  pass "lib/mise.sh check_mise_audit (skip / clean / missing / lock --check 失敗 / ドリフト / 未登録)"
}

# テスト 5: install.sh mise / mise --upgrade / --help / 旧 MODE 廃止・重複 mkcert 削除確認
test_install_sh_mise_mode_and_help() {
  local case_dir="$WORK_ROOT/case-install-sh"
  local repo="$case_dir/repo"
  local home="$case_dir/home"
  local state="$case_dir/state"
  local fake_mise="$case_dir/fake-mise"
  local log_file="$case_dir/mise.log"
  mkdir -p "$home" "$state"
  setup_temp_repo "$repo"
  create_fake_mise "$fake_mise"

  local help_out
  help_out="$(bash "$repo/install.sh" --help)"
  assert_contains "$help_out" "  mise "
  if grep -Eq '^  (node|gws)[[:space:]]' <<< "$help_out"; then
    fail "install.sh --help に廃止済み MODE (node/gws) が残っています:\n$help_out"
  fi

  # 旧 MODE (node / gws) は拒否されること
  local old_mode rc
  for old_mode in node gws; do
    rc=0
    bash "$repo/install.sh" "$old_mode" >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 0 ] || fail "廃止済み MODE '$old_mode' が拒否されませんでした"
  done

  # install.sh mise (通常同期)
  : > "$log_file"
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
    DOTFILES_MISE_BIN="$fake_mise" FAKE_MISE_LOG="$log_file" \
    bash "$repo/install.sh" mise >/dev/null
  local log_text
  log_text="$(cat "$log_file")"
  assert_contains "$log_text" "install"
  assert_contains "$log_text" "reshim"

  # install.sh mise --upgrade
  : > "$log_file"
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
    DOTFILES_MISE_BIN="$fake_mise" FAKE_MISE_LOG="$log_file" FAKE_MISE_BUMP_CONTENT="# bumped via cli" \
    bash "$repo/install.sh" mise --upgrade >/dev/null
  log_text="$(cat "$log_file")"
  assert_contains "$log_text" "lock --global --bump"
  assert_contains "$log_text" "install --locked"
  assert_contains "$log_text" "reshim"
  [ ! -e "$repo/.config/mise/global.lock" ] || fail "install.sh mise --upgrade が --write-lock なしで repo へ書き込みました"

  # install.sh mise --upgrade --write-lock
  : > "$log_file"
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
    DOTFILES_MISE_BIN="$fake_mise" FAKE_MISE_LOG="$log_file" FAKE_MISE_BUMP_CONTENT="# bumped write-lock" \
    bash "$repo/install.sh" mise --upgrade --write-lock >/dev/null
  [ "$(cat "$repo/.config/mise/global.lock")" = "# bumped write-lock" ] || fail "install.sh mise --upgrade --write-lock が repo global.lock を更新しませんでした"

  # install.sh mise 未知引数 -> 失敗
  rc=0
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" \
    DOTFILES_MISE_BIN="$fake_mise" \
    bash "$repo/install.sh" mise --invalid-opt >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || fail "install.sh mise --invalid-opt が拒否されませんでした"

  # install.sh の重複 brew install mkcert 削除・mkcert_ca_installed 維持・旧 lib 削除確認
  local install_text
  install_text="$(cat "$ROOT/install.sh")"
  assert_not_contains "$install_text" "brew install mkcert"
  assert_contains "$install_text" "mkcert_ca_installed"
  assert_not_contains "$install_text" "lib/node.sh"
  assert_not_contains "$install_text" "lib/terraform.sh"
  assert_not_contains "$install_text" "lib/gws.sh"
  assert_contains "$install_text" "lib/mise.sh"

  pass "install.sh (mise / mise --upgrade / --write-lock / --help / 旧 MODE 廃止 / mkcert 整理)"
}

# テスト 6: lib/doctor.sh check_command_shadowing の mise shims 除外・実競合検出 + check 統合
test_doctor_shadowing_and_mise_integration() {
  local case_dir="$WORK_ROOT/case-shadow"
  local home="$case_dir/home"
  local shims_dir="$home/.local/share/mise/shims"
  local bin_a="$case_dir/bin-a"
  local bin_b="$case_dir/bin-b"
  mkdir -p "$shims_dir" "$bin_a" "$bin_b"

  printf '#!/usr/bin/env bash\nexit 0\n' > "$shims_dir/terraform"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$bin_a/terraform"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$bin_b/terraform"
  chmod +x "$shims_dir/terraform" "$bin_a/terraform" "$bin_b/terraform"

  # mise shims + 実バイナリ 1 本のみ -> 競合なし (exit 0)
  local rc=0 out=""
  out="$(
    HOME="$home" PATH="$shims_dir:$bin_a:/usr/bin:/bin" DOTFILES_SHADOW_COMMANDS="terraform" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/doctor.sh"
        check_command_shadowing
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 0 ] || fail "mise shims のみが重なっているケースで競合判定されました (rc=$rc): $out"

  # mise shims + 異なる実バイナリ 2 本 -> 競合検出 (exit 1)
  rc=0
  out="$(
    HOME="$home" PATH="$shims_dir:$bin_a:$bin_b:/usr/bin:/bin" DOTFILES_SHADOW_COMMANDS="terraform" \
      bash -c '
        set -euo pipefail
        source "'"$ROOT"'/lib/doctor.sh"
        check_command_shadowing
      ' 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "実バイナリ 2 本の重複を check_command_shadowing が検出できませんでした (rc=$rc): $out"
  assert_contains "$out" "コマンド競合 (terraform)"
  assert_contains "$out" "$bin_a/terraform"
  assert_contains "$out" "$bin_b/terraform"
  assert_not_contains "$out" "$shims_dir/terraform"

  # install.sh check --summary が check_mise_audit の異常を [mise] セクションとして報告すること
  local repo="$case_dir/repo"
  local state="$case_dir/state"
  local agents_dir="$home/Library/LaunchAgents"
  local local_bin="$home/.local/bin"
  local orca_dir="$case_dir/orca"
  local fake_mise="$case_dir/fake-mise"
  mkdir -p "$state" "$agents_dir" "$local_bin" "$orca_dir/profiles/local-default"
  setup_temp_repo "$repo"
  create_fake_mise "$fake_mise"

  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config mise >/dev/null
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
      DOTFILES_CHECK_SKIP_DEFAULTS=1 \
      DOTFILES_CHECK_SKIP_PNPM=1 \
      DOTFILES_CHECK_SKIP_SHADOW=1 \
      DOTFILES_MISE_BIN="$fake_mise" \
      FAKE_MISE_MISSING_OUT="terraform  1.10.0  ~/.config/mise/config.toml  latest" \
      bash "$repo/install.sh" check --summary 2>&1
  )" || rc=$?
  [ "$rc" -eq 1 ] || fail "mise 未導入ツールがあるのに install.sh check --summary が exit $rc: $out"
  assert_contains "$out" "[mise]"
  assert_contains "$out" "terraform"

  pass "lib/doctor.sh (check_command_shadowing mise shims 除外・実競合検出 + install.sh check mise 統合)"
}

# テスト 7: 最小 PATH 下での install.sh 同一プロセス PATH/NODE_PATH 反映と drift-check plist 確認
test_install_sh_runtime_path_propagation() {
  local case_dir="$WORK_ROOT/case-runtime-path"
  local repo="$case_dir/repo"
  local home="$case_dir/home"
  local state="$case_dir/state"
  local shims_dir="$home/.local/share/mise/shims"
  local npm_log="$case_dir/npm.log"
  local pw_log="$case_dir/playwright.log"
  local pnpm_log="$case_dir/pnpm.log"
  mkdir -p "$shims_dir" "$state"
  setup_temp_repo "$repo"

  printf 'playwright\n' > "$repo/Npmfile"

  # npm-global/bin 未作成の状態から、fake npm が npm-global/bin/playwright を生成し、
  # 同一 install.sh プロセス内の ensure_playwright_chromium が即座にそれを解決できることを検証する
  cat > "$shims_dir/npm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'ARGS=%s\nPATH=%s\nNODE_PATH=%s\n' "$*" "$PATH" "${NODE_PATH:-}" > "$DOTFILES_TEST_NPM_LOG"
mkdir -p "$HOME/.local/share/npm-global/bin"
cat > "$HOME/.local/share/npm-global/bin/playwright" <<'PW'
#!/usr/bin/env bash
set -euo pipefail
printf 'ARGS=%s\nPATH=%s\nNODE_PATH=%s\n' "$*" "$PATH" "${NODE_PATH:-}" > "$DOTFILES_TEST_PW_LOG"
PW
chmod +x "$HOME/.local/share/npm-global/bin/playwright"
EOF
  chmod +x "$shims_dir/npm"

  env -u NODE_PATH \
    HOME="$home" \
    PATH="/usr/bin:/bin" \
    DOTFILES_DIR="$repo" \
    DOTFILES_STATE_DIR="$state" \
    DOTFILES_TEST_NPM_LOG="$npm_log" \
    DOTFILES_TEST_PW_LOG="$pw_log" \
    /bin/bash "$repo/install.sh" playwright >/dev/null

  [ -f "$npm_log" ] || fail "最小 PATH 下で mise/shims/npm が呼び出されませんでした"
  [ -f "$pw_log" ] || fail "同一プロセスで npm-global/bin/playwright が解決されませんでした"
  assert_contains "$(cat "$npm_log")" "install -g playwright@latest"
  assert_contains "$(cat "$pw_log")" "ARGS=install chromium"
  assert_contains "$(cat "$pw_log")" "PATH=$shims_dir:$home/.local/share/npm-global/bin:/usr/bin:/bin"
  assert_contains "$(cat "$pw_log")" "NODE_PATH=$home/.local/share/npm-global/lib/node_modules"

  # check --summary (--existing-only): 最小 PATH 下でも既存 mise/shims/pnpm を解決できること
  local agents_dir="$home/Library/LaunchAgents"
  local local_bin="$home/.local/bin"
  local orca_dir="$case_dir/orca"
  mkdir -p "$agents_dir" "$local_bin" "$orca_dir/profiles/local-default"
  HOME="$home" DOTFILES_DIR="$repo" DOTFILES_STATE_DIR="$state" bash "$repo/install.sh" config mise >/dev/null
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

  cat > "$shims_dir/pnpm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" > "$DOTFILES_TEST_PNPM_LOG"
printf '{"minimumReleaseAge":10080,"blockExoticSubdeps":true,"trustPolicy":"no-downgrade"}\n'
EOF
  chmod +x "$shims_dir/pnpm"

  local check_out="" check_rc=0
  check_out="$(
    HOME="$home" \
      PATH="/usr/bin:/bin" \
      DOTFILES_DIR="$repo" \
      DOTFILES_STATE_DIR="$state" \
      DOTFILES_LAUNCHAGENTS_DIR="$agents_dir" \
      DOTFILES_LOCAL_BIN_DIR="$local_bin" \
      ORCA_USER_DATA_PATH="$orca_dir" \
      DOTFILES_CODEX_BREW_LINK="$case_dir/no-codex" \
      DOTFILES_CHECK_SKIP_BREW=1 \
      DOTFILES_CHECK_SKIP_MISE=1 \
      DOTFILES_CHECK_SKIP_DEFAULTS=1 \
      DOTFILES_CHECK_SKIP_SHADOW=1 \
      DOTFILES_TEST_PNPM_LOG="$pnpm_log" \
      /bin/bash "$repo/install.sh" check --summary 2>&1
  )" || check_rc=$?
  [ "$check_rc" -eq 0 ] || fail "最小 PATH 下の install.sh check --summary が exit $check_rc: $check_out"
  [ -f "$pnpm_log" ] || fail "最小 PATH 下の check で mise/shims/pnpm が呼び出されませんでした"
  assert_contains "$(cat "$pnpm_log")" "config list --json"

  # drift-check plist の PATH に mise/shims と npm-global/bin が先頭設定されていること
  python3 - "$ROOT/.config/launchd/com.u-kt.dotfiles-drift-check.plist" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as fh:
    data = plistlib.load(fh)
path_val = (data.get("EnvironmentVariables") or {}).get("PATH", "")
expected_prefix = "@@HOME@@/.local/share/mise/shims:@@HOME@@/.local/share/npm-global/bin:"
assert path_val.startswith(expected_prefix), f"drift-check plist PATH が期待の接頭辞で始まりません: {path_val!r}"
PY

  pass "install.sh 最小 PATH での同一プロセス PATH/NODE_PATH 反映 (playwright / check) と drift-check plist PATH"
}

test_global_toml_and_repo_layout
test_mise_offline_multiversion_and_shims
test_lib_mise_ensure_upgrade_and_sync_lock
test_lib_mise_check_audit
test_install_sh_mise_mode_and_help
test_doctor_shadowing_and_mise_integration
test_install_sh_runtime_path_propagation

printf 'All Phase 2 mise tests passed (%s cases).\n' "$PASS_COUNT"
