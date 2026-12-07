#!/usr/bin/env bash
# Antigravity CLI の導入と外部リポジトリ (u-ichi/gemini-config) からの設定同期・読み取り検査。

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

# GitHub リポジトリ URL から owner/repo 形式を抽出する（非 GitHub URL は非 0 を返す）
_antigravity_extract_github_slug() {
  local url="$1"
  local slug=""
  case "$url" in
    https://github.com/*/*)
      slug="${url#https://github.com/}"
      ;;
    http://github.com/*/*)
      slug="${url#http://github.com/}"
      ;;
    git@github.com:*/*)
      slug="${url#git@github.com:}"
      ;;
    ssh://git@github.com/*/*)
      slug="${url#ssh://git@github.com/}"
      ;;
    *)
      return 1
      ;;
  esac
  slug="${slug%.git}"
  slug="${slug%/}"
  case "$slug" in
    */*/*) return 1 ;;
    */*)
      printf '%s\n' "$slug"
      return 0
      ;;
    *) return 1 ;;
  esac
}

# 外部リポジトリ (u-ichi/gemini-config) をローカルへ取得・更新する
# オプション: --allow-skip (ネットワーク・認証失敗時に警告して終了コード 2 を返す)
sync_gemini_config_repo() {
  local allow_skip=0
  if [ "${1:-}" = "--allow-skip" ]; then
    allow_skip=1
  elif [ "$#" -gt 0 ]; then
    echo "エラー: sync_gemini_config_repo の未知の引数です: $*" >&2
    return 1
  fi

  # テスト等で設定ファイルを直接指定している場合は git 同期を行わない
  if [ -n "${DOTFILES_GEMINI_CONFIG_SOURCE_FILE:-}" ]; then
    return 0
  fi

  local repo_url="${DOTFILES_GEMINI_CONFIG_REPO:-https://github.com/u-ichi/gemini-config.git}"
  local local_dir="${DOTFILES_GEMINI_CONFIG_DIR:-$HOME/.local/share/dotfiles/gemini-config}"

  if ! command -v git &>/dev/null; then
    if [ "$allow_skip" -eq 1 ]; then
      echo "警告:     git が見つからないため gemini-config を同期できません" >&2
      return 2
    fi
    echo "エラー: git がインストールされていません" >&2
    return 1
  fi

  if [ -d "$local_dir/.git" ] || [ -f "$local_dir/.git" ]; then
    local dirty_status=""
    dirty_status="$(git -C "$local_dir" status --porcelain 2>/dev/null || true)"
    if [ -n "$dirty_status" ]; then
      echo "警告:     gemini-config の作業ツリーに未コミット変更があるため更新せず既存チェックアウトを使用します ($local_dir)" >&2
      return 0
    fi
    if GIT_TERMINAL_PROMPT=0 git -C "$local_dir" pull --ff-only >/dev/null 2>&1; then
      echo "更新:     gemini-config ($local_dir)"
      return 0
    fi
    if [ "$allow_skip" -eq 1 ]; then
      echo "警告:     gemini-config の更新 (git pull --ff-only) に失敗しました ($local_dir)" >&2
      return 2
    fi
    echo "エラー: gemini-config の更新 (git pull --ff-only) に失敗しました ($local_dir)" >&2
    return 1
  fi

  mkdir -p "$(dirname "$local_dir")"
  if GIT_TERMINAL_PROMPT=0 git clone --depth 1 "$repo_url" "$local_dir" >/dev/null 2>&1; then
    echo "取得:     gemini-config ($local_dir)"
    return 0
  fi

  if command -v gh &>/dev/null; then
    local gh_slug=""
    gh_slug="$(_antigravity_extract_github_slug "$repo_url" || true)"
    if [ -n "$gh_slug" ]; then
      if GH_PROMPT_DISABLED=1 GIT_TERMINAL_PROMPT=0 gh repo clone "$gh_slug" "$local_dir" -- --depth 1 >/dev/null 2>&1; then
        echo "取得:     gemini-config (gh repo clone: $local_dir)"
        return 0
      fi
    fi
  fi

  if [ "$allow_skip" -eq 1 ]; then
    echo "警告:     gemini-config の取得に失敗しました ($repo_url)" >&2
    return 2
  fi
  echo "エラー: gemini-config の取得に失敗しました ($repo_url)" >&2
  return 1
}

# u-ichi/gemini-config の antigravity/settings.json を ~/.gemini/antigravity-cli/settings.json へ部分マージする
# オプション: --allow-skip (取得失敗時にキャッシュへフォールバック、キャッシュ不在時は警告して終了コード 2)
sync_antigravity_settings() {
  local allow_skip=0
  if [ "${1:-}" = "--allow-skip" ]; then
    allow_skip=1
  elif [ "$#" -gt 0 ]; then
    echo "エラー: sync_antigravity_settings の未知の引数です: $*" >&2
    return 1
  fi

  if ! command -v python3 &>/dev/null; then
    if [ "$allow_skip" -eq 1 ]; then
      echo "警告:     python3 が見つからないため Antigravity 設定同期をスキップします" >&2
      return 2
    fi
    echo "エラー: python3 がインストールされていません" >&2
    return 1
  fi

  local source_file=""
  if [ -n "${DOTFILES_GEMINI_CONFIG_SOURCE_FILE:-}" ]; then
    source_file="$DOTFILES_GEMINI_CONFIG_SOURCE_FILE"
  else
    local local_dir="${DOTFILES_GEMINI_CONFIG_DIR:-$HOME/.local/share/dotfiles/gemini-config}"
    source_file="$local_dir/antigravity/settings.json"
    local sync_rc=0
    if [ "$allow_skip" -eq 1 ]; then
      sync_gemini_config_repo --allow-skip || sync_rc=$?
    else
      sync_gemini_config_repo || sync_rc=$?
    fi
    if [ "$sync_rc" -eq 2 ]; then
      if [ -f "$source_file" ]; then
        echo "警告:     キャッシュ済みの gemini-config を使用して Antigravity 設定を適用します ($source_file)" >&2
      else
        echo "警告:     Antigravity 設定ソースを取得できなかったためスキップします ($source_file)" >&2
        return 2
      fi
    elif [ "$sync_rc" -ne 0 ]; then
      return "$sync_rc"
    fi
  fi

  if [ ! -f "$source_file" ]; then
    if [ "$allow_skip" -eq 1 ]; then
      echo "警告:     Antigravity 設定ソースが見つからないためスキップします ($source_file)" >&2
      return 2
    fi
    echo "エラー: Antigravity 設定ソースが見つかりません: $source_file" >&2
    return 1
  fi

  local dest_file="${DOTFILES_ANTIGRAVITY_SETTINGS_PATH:-$HOME/.gemini/antigravity-cli/settings.json}"
  local state_dir="${DOTFILES_STATE_DIR:-$HOME/.local/state/dotfiles}"
  local state_file="$state_dir/antigravity-managed.json"

  python3 - "$source_file" "$dest_file" "$state_file" "$HOME" <<'PY'
import json
import os
from pathlib import Path
import re
import sys
import tempfile

PERM_BUCKETS = ("allow", "ask", "deny")
LEGACY_RM_ASK = "command(rm)"
RECURSIVE_RM_ASK = "command(regex:rm .*-[a-zA-Z]*r.*)"


def expand_rule(rule, home_prefix):
    if not isinstance(rule, str):
        return rule
    # sandbox 内の read_file / write_file は絶対パスが必要なため先頭の ~/ を $HOME へ展開する
    return re.sub(
        r"^(read_file|write_file)\(~/",
        lambda m: f"{m.group(1)}({home_prefix}",
        rule,
    )


def dedup_list(items):
    result = []
    seen = set()
    for item in items:
        key = (type(item), item) if isinstance(item, (str, int, float, bool)) else None
        if key is not None:
            if key in seen:
                continue
            seen.add(key)
            result.append(item)
        elif item not in result:
            result.append(item)
    return result


def values_equal(left, right):
    if isinstance(left, bool) or isinstance(right, bool):
        return type(left) is type(right) and left == right
    return left == right


def atomic_write_json(target_path, payload, preserve_mode=False):
    target_path.parent.mkdir(parents=True, exist_ok=True)
    orig_mode = None
    if preserve_mode and target_path.exists():
        orig_mode = os.stat(target_path).st_mode & 0o777
    serialized = json.dumps(payload, indent=2, ensure_ascii=False) + "\n"
    fd, tmp_name = tempfile.mkstemp(
        dir=str(target_path.parent),
        prefix=f".{target_path.name}.",
        suffix=".tmp",
    )
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(serialized)
        if orig_mode is not None:
            os.chmod(tmp_name, orig_mode)
        os.replace(tmp_name, target_path)
    except Exception:
        if os.path.exists(tmp_name):
            os.unlink(tmp_name)
        raise


source_path, dest_path, state_path = map(Path, sys.argv[1:4])
home_dir = sys.argv[4]
home_prefix = home_dir.rstrip("/") + "/"

managed = json.loads(source_path.read_text(encoding="utf-8"))
if not isinstance(managed, dict):
    raise ValueError("Antigravity 設定ソースのルートが JSON オブジェクトではありません")

if dest_path.exists():
    settings = json.loads(dest_path.read_text(encoding="utf-8"))
    if not isinstance(settings, dict):
        raise ValueError("既存の Antigravity settings.json が JSON オブジェクトではありません")
else:
    settings = {}

prev_state = None
if state_path.exists():
    try:
        loaded_state = json.loads(state_path.read_text(encoding="utf-8"))
        if isinstance(loaded_state, dict):
            prev_state = loaded_state
    except ValueError:
        prev_state = None

has_prev_record = isinstance(prev_state, dict) and isinstance(prev_state.get("permissions"), dict)
prev_perms_raw = prev_state["permissions"] if has_prev_record else {}

# 管理対象スカラキーを反映し、管理外キー (認証情報・テーマ等) は保持する
for key, value in managed.items():
    if key == "permissions":
        continue
    settings[key] = value

managed_perms = managed.get("permissions")
if managed_perms is not None and not isinstance(managed_perms, dict):
    raise ValueError("Antigravity 設定ソースの permissions が JSON オブジェクトではありません")
managed_perms = managed_perms or {}

cur_perms = settings.get("permissions")
if cur_perms is not None and not isinstance(cur_perms, dict):
    raise ValueError("既存の Antigravity settings.json の permissions が JSON オブジェクトではありません")
merged_perms = dict(cur_perms) if isinstance(cur_perms, dict) else {}

new_managed_perms = {}
retired_perms = {}

for bucket in PERM_BUCKETS:
    raw_new = managed_perms.get(bucket)
    if raw_new is None:
        new_list = []
    elif isinstance(raw_new, list):
        new_list = dedup_list([expand_rule(item, home_prefix) for item in raw_new])
    else:
        raise ValueError(f"Antigravity 設定ソースの permissions.{bucket} が配列ではありません")
    new_managed_perms[bucket] = new_list

    raw_prev = prev_perms_raw.get(bucket, [])
    if isinstance(raw_prev, list):
        prev_list = [expand_rule(item, home_prefix) for item in raw_prev]
    else:
        prev_list = []

    new_set = set(new_list)
    retired = set(prev_list) - new_set

    # 初回移行時のみ、再帰限定 regex へ置き換わった旧 command(rm) を ask から除外する
    if (
        not has_prev_record
        and bucket == "ask"
        and RECURSIVE_RM_ASK in new_set
        and LEGACY_RM_ASK not in new_set
    ):
        retired.add(LEGACY_RM_ASK)
    retired_perms[bucket] = retired

    if bucket in managed_perms or bucket in merged_perms:
        existing_raw = merged_perms.get(bucket)
        if existing_raw is None:
            existing_list = []
        elif isinstance(existing_raw, list):
            existing_list = existing_raw
        else:
            raise ValueError(f"既存の Antigravity settings.json の permissions.{bucket} が配列ではありません")

        kept = [item for item in existing_list if item not in retired]
        merged_perms[bucket] = dedup_list(kept + new_list)

# allow/ask/deny 以外の管理対象キーがあればそのまま引き継ぐ
for extra_key, extra_val in managed_perms.items():
    if extra_key not in PERM_BUCKETS:
        merged_perms[extra_key] = extra_val

if "permissions" in managed or merged_perms:
    settings["permissions"] = merged_perms

# 設定ファイル本体を原子的に更新し、その後で管理状態ファイルを原子的に更新する
atomic_write_json(dest_path, settings, preserve_mode=True)
atomic_write_json(
    state_path,
    {
        "version": 1,
        "permissions": new_managed_perms,
    },
    preserve_mode=False,
)

# 書き込んだファイルを読み戻して反映と廃止ルール除去を検証する
written = json.loads(dest_path.read_text(encoding="utf-8"))
for key, value in managed.items():
    if key == "permissions":
        continue
    if not values_equal(written.get(key), value):
        raise RuntimeError(f"Antigravity 設定 {key} の読み戻し検証に失敗しました")

written_perms = written.get("permissions") or {}
for bucket in PERM_BUCKETS:
    written_list = written_perms.get(bucket, [])
    for rule in new_managed_perms[bucket]:
        if rule not in written_list:
            raise RuntimeError(f"Antigravity permissions.{bucket} に必須ルールがありません: {rule}")
    for rule in retired_perms[bucket]:
        if rule in written_list:
            raise RuntimeError(f"Antigravity permissions.{bucket} に廃止済みルールが残っています: {rule}")

print(
    "適用済み: Antigravity 設定 "
    f"(useG1Credits={managed.get('useG1Credits')}, toolPermission={managed.get('toolPermission')})"
)
PY
}

# 読み取り専用で Antigravity 設定の差分を検査する（一致=0, 差分=1, スキップ/読取不能=2）
# git pull やファイル作成・更新は一切行わない。
check_antigravity_settings() {
  if [ "${DOTFILES_CHECK_SKIP_ANTIGRAVITY:-0}" = "1" ]; then
    echo "スキップ: Antigravity 設定検査 (DOTFILES_CHECK_SKIP_ANTIGRAVITY=1)"
    return 2
  fi

  if ! command -v python3 &>/dev/null; then
    echo "スキップ: python3 が見つかりません"
    return 2
  fi

  local source_file=""
  if [ -n "${DOTFILES_GEMINI_CONFIG_SOURCE_FILE:-}" ]; then
    source_file="$DOTFILES_GEMINI_CONFIG_SOURCE_FILE"
  else
    local local_dir="${DOTFILES_GEMINI_CONFIG_DIR:-$HOME/.local/share/dotfiles/gemini-config}"
    source_file="$local_dir/antigravity/settings.json"
  fi

  local dest_file="${DOTFILES_ANTIGRAVITY_SETTINGS_PATH:-$HOME/.gemini/antigravity-cli/settings.json}"
  local state_dir="${DOTFILES_STATE_DIR:-$HOME/.local/state/dotfiles}"
  local state_file="$state_dir/antigravity-managed.json"

  if [ ! -r "$source_file" ]; then
    echo "スキップ: Antigravity 設定ソースを読み取れません ($source_file)"
    return 2
  fi

  if [ ! -r "$dest_file" ]; then
    echo "スキップ: Antigravity 設定ファイルを読み取れません ($dest_file)"
    return 2
  fi

  python3 - "$source_file" "$dest_file" "$state_file" "$HOME" <<'PY'
import json
from pathlib import Path
import re
import sys

PERM_BUCKETS = ("allow", "ask", "deny")
LEGACY_RM_ASK = "command(rm)"
RECURSIVE_RM_ASK = "command(regex:rm .*-[a-zA-Z]*r.*)"


def expand_rule(rule, home_prefix):
    if not isinstance(rule, str):
        return rule
    return re.sub(
        r"^(read_file|write_file)\(~/",
        lambda m: f"{m.group(1)}({home_prefix}",
        rule,
    )


def values_equal(left, right):
    if isinstance(left, bool) or isinstance(right, bool):
        return type(left) is type(right) and left == right
    return left == right


source_path, dest_path, state_path = map(Path, sys.argv[1:4])
home_dir = sys.argv[4]
home_prefix = home_dir.rstrip("/") + "/"

try:
    managed = json.loads(source_path.read_text(encoding="utf-8"))
except (OSError, ValueError):
    print(f"スキップ: Antigravity 設定ソースの解析に失敗しました ({source_path})")
    sys.exit(2)

try:
    settings = json.loads(dest_path.read_text(encoding="utf-8"))
except (OSError, ValueError):
    print(f"スキップ: Antigravity 設定ファイルの解析に失敗しました ({dest_path})")
    sys.exit(2)

if not isinstance(managed, dict) or not isinstance(settings, dict):
    print("スキップ: Antigravity 設定ファイルが JSON オブジェクトではありません")
    sys.exit(2)

prev_state = None
if state_path.exists():
    try:
        loaded = json.loads(state_path.read_text(encoding="utf-8"))
        if isinstance(loaded, dict):
            prev_state = loaded
    except (OSError, ValueError):
        prev_state = None

has_prev_record = isinstance(prev_state, dict) and isinstance(prev_state.get("permissions"), dict)
prev_perms_raw = prev_state["permissions"] if has_prev_record else {}

diffs = []

for key in sorted(k for k in managed if k != "permissions"):
    expected = managed[key]
    actual = settings.get(key)
    if not values_equal(actual, expected):
        diffs.append(f"差分:     Antigravity {key} (期待={expected!r}, 実際={actual!r})")

managed_perms = managed.get("permissions")
if isinstance(managed_perms, dict) or has_prev_record:
    managed_perms_dict = managed_perms if isinstance(managed_perms, dict) else {}
    live_perms = settings.get("permissions")
    if not isinstance(live_perms, dict):
        live_perms = {}

    for bucket in PERM_BUCKETS:
        raw_new = managed_perms_dict.get(bucket)
        new_list = (
            [expand_rule(item, home_prefix) for item in raw_new]
            if isinstance(raw_new, list)
            else []
        )
        raw_prev = prev_perms_raw.get(bucket, [])
        prev_list = (
            [expand_rule(item, home_prefix) for item in raw_prev]
            if isinstance(raw_prev, list)
            else []
        )

        new_set = set(new_list)
        retired = set(prev_list) - new_set
        if (
            not has_prev_record
            and bucket == "ask"
            and RECURSIVE_RM_ASK in new_set
            and LEGACY_RM_ASK not in new_set
        ):
            retired.add(LEGACY_RM_ASK)

        raw_live = live_perms.get(bucket)
        live_list = raw_live if isinstance(raw_live, list) else []
        live_set = set(live_list)

        for rule in new_list:
            if rule not in live_set:
                diffs.append(f"差分:     Antigravity permissions.{bucket} 不足: {rule}")
        for rule in sorted(retired):
            if rule in live_set:
                diffs.append(f"差分:     Antigravity permissions.{bucket} 廃止済みルール残留: {rule}")

if diffs:
    for line in diffs:
        print(line)
    sys.exit(1)

print("済み:     Antigravity 設定は管理ファイルと一致しています")
sys.exit(0)
PY
}
