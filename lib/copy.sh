#!/usr/bin/env bash
# 設定ファイル定義と 3-way ハッシュによるコピー同期関数（install.sh から読み込み）

# macOS APFS は NFD、readlink は NFC を返す場合があるため統一する
_normalize() { iconv -f utf-8-mac -t utf-8 2>/dev/null <<< "$1" || echo "$1"; }

if [ -z "${DOTFILES_DIR:-}" ]; then
  DOTFILES_DIR="$(_normalize "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)")"
else
  DOTFILES_DIR="$(_normalize "$DOTFILES_DIR")"
fi

COPY_ENTRIES=()
COPY_GROUPS=()
COPY_CONFLICT_COUNT=0
_COPY_CONF_LOADED_KEY=""

# 前後の空白を除去する
_trim_ws() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

# 状態保存ディレクトリ（テスト時は DOTFILES_STATE_DIR で上書き可能）
_dotfiles_state_dir() {
  printf '%s' "${DOTFILES_STATE_DIR:-$HOME/.local/state/dotfiles}"
}

# 適用済みハッシュ記録ファイルのパス
_applied_hashes_path() {
  printf '%s/applied-hashes.json' "$(_dotfiles_state_dir)"
}

# copy.conf からコピー定義と @group タグを読み込む
_load_copy_entries() {
  local conf="$DOTFILES_DIR/copy.conf"
  COPY_ENTRIES=()
  COPY_GROUPS=()
  _COPY_CONF_LOADED_KEY="$DOTFILES_DIR|$HOME"

  [ -f "$conf" ] || return 0

  local current_group=""
  local line src dest
  while IFS= read -r line || [ -n "$line" ]; do
    # @group タグで以降の行のグループ名を切り替える
    if [[ "$line" =~ ^[[:space:]]*#[[:space:]]*@group[[:space:]]+([A-Za-z0-9._-]+)[[:space:]]*$ ]]; then
      current_group="${BASH_REMATCH[1]}"
      continue
    fi
    # 空行・通常コメント行をスキップ
    [[ -z "${line// /}" || "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" == *:* ]] || continue

    src="$(_trim_ws "${line%%:*}")"
    dest="$(_trim_ws "${line#*:}")"
    [ -z "$src" ] && continue

    # シェル変数を展開
    dest="${dest//\$HOME/$HOME}"
    dest="${dest//\$DOTFILES_DIR/$DOTFILES_DIR}"
    COPY_ENTRIES+=("$src:$dest")
    COPY_GROUPS+=("$current_group")
  done < "$conf"
}

# DOTFILES_DIR や HOME が変わった場合だけ copy.conf を再読込する
_ensure_copy_entries_loaded() {
  if [ "$_COPY_CONF_LOADED_KEY" != "$DOTFILES_DIR|$HOME" ] || [ "${#COPY_ENTRIES[@]}" -eq 0 ]; then
    _load_copy_entries
  fi
}

_load_copy_entries

# 定義されている @group 一覧を出現順・重複なしで出力する
list_copy_groups() {
  _ensure_copy_entries_loaded
  local seen=""
  local group
  for group in ${COPY_GROUPS[@]+"${COPY_GROUPS[@]}"}; do
    [ -z "$group" ] && continue
    case "$seen" in
      *"|$group|"*) continue ;;
    esac
    seen="${seen}|$group|"
    printf '%s\n' "$group"
  done
}

# コピー先の親ディレクトリが DOTFILES_DIR へのシンボリックリンクの場合、
# 実ディレクトリに変換する（ディレクトリリンク → 実ファイルコピー移行用）
ensure_real_parent() {
  local dest="$1"
  local dir
  dir="$(dirname "$dest")"

  while [ "$dir" != "/" ] && [ "$dir" != "$HOME" ]; do
    if [ -L "$dir" ]; then
      local target
      target="$(readlink "$dir")"
      # 物理パスに解決して DOTFILES_DIR と比較可能にする
      if [[ "$target" == /* ]]; then
        if [ -d "$target" ]; then
          target="$(_normalize "$(cd "$target" && pwd -P)")"
        elif [ -d "$(dirname "$target")" ]; then
          target="$(_normalize "$(cd "$(dirname "$target")" && pwd -P)/$(basename "$target")")"
        fi
      else
        target="$(_normalize "$(cd "$(dirname "$dir")" && cd "$(dirname "$target")" && pwd -P)/$(basename "$target")")"
      fi

      if [[ "$target" == "$DOTFILES_DIR" || "$target" == "$DOTFILES_DIR/"* ]]; then
        echo "移行:     $dir (ディレクトリリンク → 実ディレクトリ)"
        rm "$dir"
        mkdir -p "$dir"
        # 非管理ファイル（fish_variables, テーマ等）をリポジトリからコピー
        if [ -d "$target" ]; then
          cp -a "$target"/. "$dir/" 2>/dev/null || true
        fi
        return
      fi
    fi
    dir="$(dirname "$dir")"
  done
}

_resolve_link_target() {
  local link_path="$1"
  local target
  target="$(readlink "$link_path")"

  if [[ "$target" == /* ]]; then
    _normalize "$target"
  else
    _normalize "$(cd "$(dirname "$link_path")" && pwd -P)/$target"
  fi
}

# バックアップ保存用に dest パスを安全な相対名へ変換する
_sanitize_backup_relpath() {
  local dest="$1"
  local rel="$dest"
  if [[ "$rel" == "$HOME/"* ]]; then
    rel="${rel#"$HOME"/}"
  else
    rel="${rel#/}"
  fi
  rel="${rel//\//__}"
  rel="${rel// /_}"
  rel="${rel//../_}"
  [ -n "$rel" ] || rel="root"
  printf '%s' "$rel"
}

# 既存ファイルを状態ディレクトリ配下へ退避し、対象ごとに最新 3 件だけ残す
backup_path() {
  local dest="$1"
  local backups_root ts sanitized backup_dir backup
  backups_root="$(_dotfiles_state_dir)/backups"
  ts="$(date +%Y%m%d%H%M%S)"
  sanitized="$(_sanitize_backup_relpath "$dest")"

  mkdir -p "$backups_root"
  # 同一秒内の既存ディレクトリより常に大きい連番を割り当て、整理時に新しい退避が消えないようにする
  backup_dir="$(python3 - "$backups_root" "$ts" <<'PY'
import os
import re
import sys

backups_root, ts = sys.argv[1], sys.argv[2]
pat = re.compile(r"^" + re.escape(ts) + r"(?:-(\d+))?$")
max_seq = -1
for name in os.listdir(backups_root):
    m = pat.match(name)
    if not m:
        continue
    seq = int(m.group(1)) if m.group(1) is not None else 0
    if seq > max_seq:
        max_seq = seq

if max_seq < 0:
    chosen = ts
else:
    chosen = f"{ts}-{max_seq + 1:02d}"
print(os.path.join(backups_root, chosen))
PY
)"
  backup="$backup_dir/$sanitized"

  mkdir -p "$backup_dir"
  echo "バックアップ: $dest → $backup"
  mv "$dest" "$backup"

  # 同一 dest の古いバックアップを削除し、数値順で最新 3 件だけ残す
  python3 - "$backups_root" "$sanitized" <<'PY'
import os
import re
import shutil
import sys

backups_root, sanitized = sys.argv[1], sys.argv[2]
if not os.path.isdir(backups_root):
    sys.exit(0)

def sort_key(name: str):
    m = re.match(r"^(\d+)(?:-(\d+))?$", name)
    if m:
        return (1, m.group(1), int(m.group(2)) if m.group(2) is not None else 0, name)
    return (0, "", 0, name)

matches = []
for ts_name in sorted(os.listdir(backups_root), key=sort_key, reverse=True):
    ts_dir = os.path.join(backups_root, ts_name)
    if not os.path.isdir(ts_dir):
        continue
    candidate = os.path.join(ts_dir, sanitized)
    if os.path.lexists(candidate):
        matches.append((ts_dir, candidate))

for ts_dir, candidate in matches[3:]:
    if os.path.isdir(candidate) and not os.path.islink(candidate):
        shutil.rmtree(candidate)
    else:
        os.unlink(candidate)
    try:
        if not os.listdir(ts_dir):
            os.rmdir(ts_dir)
    except OSError:
        pass
PY
}

# 3-way ハッシュ比較で単一ファイルの状態を判定する（読み取り専用）
# 戻り出力: match / repo-changed / live-changed / conflict / missing-live / untracked-diff
classify_copy_file() {
  local src_abs="$1"
  local dest_abs="$2"
  local state_file
  state_file="$(_applied_hashes_path)"

  python3 -B - "$src_abs" "$dest_abs" "$state_file" "$DOTFILES_DIR" <<'PY'
import hashlib
import json
import os
import sys
import unicodedata


def norm(path: str) -> str:
    return unicodedata.normalize("NFC", os.path.normpath(path))


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


src_abs, dest_abs, state_file, dotfiles_dir = sys.argv[1:5]
sys.path.insert(0, os.path.join(dotfiles_dir, "lib"))
from host_additions import managed_hash

dotfiles_norm = norm(dotfiles_dir)
dest_norm = norm(dest_abs)

state = {}
if os.path.isfile(state_file):
    try:
        with open(state_file, "r", encoding="utf-8") as fh:
            loaded = json.load(fh)
        if isinstance(loaded, dict):
            state = loaded
    except (OSError, ValueError):
        state = {}

base_entry = state.get(dest_norm)
base_hash = base_entry.get("sha256") if isinstance(base_entry, dict) else None
repo_hash = sha256_file(src_abs)

if not os.path.lexists(dest_abs):
    print("missing-live")
    sys.exit(0)

# 旧シンボリックリンク（リポジトリ内を指すもの）は自動移行対象として扱う
if os.path.islink(dest_abs):
    raw_target = os.readlink(dest_abs)
    if os.path.isabs(raw_target):
        resolved = norm(raw_target)
    else:
        resolved = norm(os.path.join(os.path.dirname(dest_abs), raw_target))
    if resolved == dotfiles_norm or resolved.startswith(dotfiles_norm + os.sep):
        print("repo-changed")
        sys.exit(0)
    if not os.path.isfile(dest_abs):
        if base_hash is None:
            print("untracked-diff")
        elif repo_hash == base_hash:
            print("live-changed")
        else:
            print("conflict")
        sys.exit(0)

if os.path.isdir(dest_abs):
    if base_hash is None:
        print("untracked-diff")
    elif repo_hash == base_hash:
        print("live-changed")
    else:
        print("conflict")
    sys.exit(0)

live_hash = managed_hash(dest_abs, sha256_file)
if repo_hash == live_hash:
    print("match")
elif base_hash is None:
    print("untracked-diff")
elif live_hash == base_hash:
    print("repo-changed")
elif repo_hash == base_hash:
    print("live-changed")
else:
    print("conflict")
PY
}

# 適用済みハッシュを applied-hashes.json へ原子的に記録する
_record_applied_hash() {
  local src_abs="$1"
  local dest_abs="$2"
  local rel_src="$3"
  local state_file
  state_file="$(_applied_hashes_path)"

  mkdir -p "$(dirname "$state_file")"
  python3 - "$src_abs" "$dest_abs" "$rel_src" "$state_file" <<'PY'
import datetime
import hashlib
import json
import os
import sys
import tempfile
import unicodedata


def norm(path: str) -> str:
    return unicodedata.normalize("NFC", os.path.normpath(path))


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


src_abs, dest_abs, rel_src, state_file = sys.argv[1:5]
dest_norm = norm(dest_abs)
digest = sha256_file(src_abs)

state = {}
if os.path.isfile(state_file):
    try:
        with open(state_file, "r", encoding="utf-8") as fh:
            loaded = json.load(fh)
        if isinstance(loaded, dict):
            state = loaded
    except (OSError, ValueError):
        state = {}

existing = state.get(dest_norm)
if (
    isinstance(existing, dict)
    and existing.get("sha256") == digest
    and existing.get("src") == rel_src
):
    sys.exit(0)

state[dest_norm] = {
    "sha256": digest,
    "src": rel_src,
    "updated_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
}

parent = os.path.dirname(state_file)
fd, tmp_name = tempfile.mkstemp(dir=parent, prefix=".applied-hashes.", suffix=".tmp")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(state, fh, indent=2, ensure_ascii=False, sort_keys=True)
        fh.write("\n")
    os.replace(tmp_name, state_file)
except Exception:
    if os.path.exists(tmp_name):
        os.unlink(tmp_name)
    raise
PY
}

# 絶対パスからリポジトリ相対パスを推定する
_to_rel_src() {
  local src_abs="$1"
  if [[ "$src_abs" == "$DOTFILES_DIR/"* ]]; then
    printf '%s' "${src_abs#"$DOTFILES_DIR"/}"
  else
    printf '%s' "$src_abs"
  fi
}

prepare_copy_dest() {
  local src="$1"
  local dest="$2"

  # 旧 symlink 管理から実ファイルコピーへ移行する
  if [ -L "$dest" ]; then
    local target
    target="$(_resolve_link_target "$dest")"
    if [[ "$target" == "$DOTFILES_DIR" || "$target" == "$DOTFILES_DIR/"* ]]; then
      echo "移行:     $dest (リンク → コピー)"
      rm "$dest"
    else
      backup_path "$dest"
    fi
  fi

  if [ -d "$src" ]; then
    if [ -e "$dest" ] && [ ! -d "$dest" ]; then
      backup_path "$dest"
    fi
    mkdir -p "$dest"
  else
    mkdir -p "$(dirname "$dest")"
    if [ -d "$dest" ]; then
      backup_path "$dest"
    fi
  fi
}

_has_host_additions() {
  case "$1" in
    "$HOME"/.zshenv|"$HOME"/.zprofile|"$HOME"/.bash_profile|"$HOME"/.config/fish/config.fish|"$HOME"/.gitconfig) return 0 ;;
    *) return 1 ;;
  esac
}

# コピー前に追記を合成する。退避後に読み出すと元のファイルはもう無い。
_install_copy_file() {
  local src="$1" dest="$2" staged
  prepare_copy_dest "$src" "$dest" || return 1
  if [ ! -f "$dest" ]; then
    cp -p "$src" "$dest"
    return
  fi
  if ! _has_host_additions "$dest"; then
    backup_path "$dest" || return 1
    cp -p "$src" "$dest"
    return
  fi
  staged="$(mktemp "$dest.dotfiles.XXXXXX")" || return 1
  if ! python3 "$DOTFILES_DIR/lib/host_additions.py" render "$src" "$dest" > "$staged" ||
    ! backup_path "$dest" || ! mv "$staged" "$dest"; then
    rm -f "$staged"
    return 1
  fi
}

copy_file() {
  local src="$1"
  local dest="$2"
  local rel_src="${3:-$(_to_rel_src "$src")}"
  local status

  status="$(classify_copy_file "$src" "$dest")"

  case "$status" in
    match)
      # 一致している場合も未記録なら状態ファイルを補完し、次回以降の 3-way 比較を有効にする
      _record_applied_hash "$src" "$dest" "$rel_src"
      echo "済み:     $dest"
      return 0
      ;;
    missing-live|repo-changed)
      _install_copy_file "$src" "$dest" || return 1
      _record_applied_hash "$src" "$dest" "$rel_src"
      echo "コピー:   $dest ← $src"
      return 0
      ;;
    live-changed|conflict|untracked-diff)
      if [ "${DOTFILES_FORCE:-0}" = "1" ]; then
        _install_copy_file "$src" "$dest" || return 1
        _record_applied_hash "$src" "$dest" "$rel_src"
        echo "上書き:   $dest ← $src (--force, 状態: $status)"
        return 0
      fi
      COPY_CONFLICT_COUNT=$((COPY_CONFLICT_COUNT + 1))
      echo "保護スキップ ($status): $dest" >&2
      echo "  差分確認: ./install.sh diff $rel_src" >&2
      echo "  逆同期:   ./install.sh pull $rel_src" >&2
      echo "  強制適用: ./install.sh --force" >&2
      return 1
      ;;
    *)
      echo "エラー: 不明な分類結果です ($status): $dest" >&2
      return 1
      ;;
  esac
}

copy_directory() {
  local src="$1"
  local dest="$2"
  local rc=0

  # dest が既存ファイルや外部リンクの場合は --force 時のみ退避してディレクトリ化する
  if [ -L "$dest" ]; then
    local target
    target="$(_resolve_link_target "$dest")"
    if [[ "$target" == "$DOTFILES_DIR" || "$target" == "$DOTFILES_DIR/"* ]]; then
      echo "移行:     $dest (リンク → コピー)"
      rm "$dest"
    elif [ "${DOTFILES_FORCE:-0}" = "1" ]; then
      backup_path "$dest"
    else
      COPY_CONFLICT_COUNT=$((COPY_CONFLICT_COUNT + 1))
      echo "保護スキップ (untracked-diff): $dest (ディレクトリ先に既存リンクがあります)" >&2
      echo "  強制適用: ./install.sh --force" >&2
      return 1
    fi
  elif [ -e "$dest" ] && [ ! -d "$dest" ]; then
    if [ "${DOTFILES_FORCE:-0}" = "1" ]; then
      backup_path "$dest"
    else
      COPY_CONFLICT_COUNT=$((COPY_CONFLICT_COUNT + 1))
      echo "保護スキップ (untracked-diff): $dest (ディレクトリ先に既存ファイルがあります)" >&2
      echo "  強制適用: ./install.sh --force" >&2
      return 1
    fi
  fi
  mkdir -p "$dest"

  local dir file rel dest_file rel_src
  while IFS= read -r -d '' dir; do
    rel="${dir#"$src"/}"
    [ "$rel" = "$dir" ] && continue
    mkdir -p "$dest/$rel"
  done < <(find "$src" -type d -print0 | LC_ALL=C sort -z)

  while IFS= read -r -d '' file; do
    rel="${file#"$src"/}"
    dest_file="$dest/$rel"
    rel_src="$(_to_rel_src "$file")"
    if ! copy_file "$file" "$dest_file" "$rel_src"; then
      rc=1
    fi
  done < <(find "$src" -type f -print0 | LC_ALL=C sort -z)

  return "$rc"
}

copy_item() {
  local src_rel="$1"
  local src="$DOTFILES_DIR/$src_rel"
  local dest="$2"

  if [ ! -e "$src" ]; then
    echo "スキップ: $src が存在しません"
    return 0
  fi

  # 親ディレクトリが DOTFILES_DIR へのリンクなら実ディレクトリに変換
  ensure_real_parent "$dest"

  if [ -d "$src" ]; then
    copy_directory "$src" "$dest"
  else
    copy_file "$src" "$dest" "$src_rel"
  fi
}

sync_files() {
  _ensure_copy_entries_loaded
  COPY_CONFLICT_COUNT=0
  local rc=0
  local entry src dest
  for entry in ${COPY_ENTRIES[@]+"${COPY_ENTRIES[@]}"}; do
    src="${entry%%:*}"
    dest="${entry#*:}"
    if ! copy_item "$src" "$dest"; then
      rc=1
    fi
  done
  if [ "$COPY_CONFLICT_COUNT" -gt 0 ]; then
    echo "警告:     ローカル変更の保護により ${COPY_CONFLICT_COUNT} 件をスキップしました" >&2
  fi
  return "$rc"
}

# 指定した @group の設定ファイルだけを同期する
sync_copy_group() {
  local target_group="${1:-}"
  _ensure_copy_entries_loaded

  if [ -z "$target_group" ]; then
    echo "エラー: グループ名を指定してください" >&2
    echo "利用可能: $(list_copy_groups | tr '\n' ' ')" >&2
    return 1
  fi

  COPY_CONFLICT_COUNT=0
  local matched=0
  local rc=0
  local i entry src dest group
  for ((i = 0; i < ${#COPY_ENTRIES[@]}; i++)); do
    group="${COPY_GROUPS[$i]}"
    [ "$group" = "$target_group" ] || continue
    matched=1
    entry="${COPY_ENTRIES[$i]}"
    src="${entry%%:*}"
    dest="${entry#*:}"
    if ! copy_item "$src" "$dest"; then
      rc=1
    fi
  done

  if [ "$matched" -eq 0 ]; then
    echo "エラー: 未知の設定グループです: $target_group" >&2
    echo "利用可能: $(list_copy_groups | tr '\n' ' ')" >&2
    return 1
  fi

  if [ "$COPY_CONFLICT_COUNT" -gt 0 ]; then
    echo "警告:     グループ $target_group で ${COPY_CONFLICT_COUNT} 件を保護スキップしました" >&2
  fi
  return "$rc"
}

# 展開済みファイル一覧 (group<TAB>rel_src<TAB>dest) を読み取り専用で検査する内部ヘルパー
_check_expanded_pairs() {
  local summary_mode="$1"
  local label="$2"
  shift 2
  local state_file
  state_file="$(_applied_hashes_path)"

  python3 -B - "$summary_mode" "$label" "$DOTFILES_DIR" "$state_file" "$@" <<'PY'
import hashlib
import json
import os
import sys
import unicodedata


def norm(path: str) -> str:
    return unicodedata.normalize("NFC", os.path.normpath(path))


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


summary_mode = sys.argv[1] == "1"
label = sys.argv[2]
dotfiles_dir = sys.argv[3]
state_file = sys.argv[4]
raw_entries = sys.argv[5:]
sys.path.insert(0, os.path.join(dotfiles_dir, "lib"))
from host_additions import managed_hash

dotfiles_norm = norm(dotfiles_dir)

state = {}
if os.path.isfile(state_file):
    try:
        with open(state_file, "r", encoding="utf-8") as fh:
            loaded = json.load(fh)
        if isinstance(loaded, dict):
            state = loaded
    except (OSError, ValueError):
        state = {}

expanded = []
for raw in raw_entries:
    if "\t" not in raw:
        continue
    group, rel_src, dest_root = raw.split("\t", 2)
    src_root = os.path.join(dotfiles_dir, rel_src)
    if not os.path.exists(src_root):
        expanded.append((group, rel_src, src_root, dest_root, "missing-repo"))
        continue
    if os.path.isdir(src_root):
        for walk_root, dirnames, filenames in os.walk(src_root):
            dirnames.sort()
            filenames.sort()
            for fname in filenames:
                fpath = os.path.join(walk_root, fname)
                rel_sub = os.path.relpath(fpath, src_root)
                rel_full = os.path.join(rel_src, rel_sub)
                dest_file = os.path.join(dest_root, rel_sub)
                expanded.append((group, rel_full, fpath, dest_file, None))
    else:
        expanded.append((group, rel_src, src_root, dest_root, None))

counts = {}
drifts = []
for group, rel_src, src_abs, dest_abs, preset in expanded:
    if preset is not None:
        status = preset
    else:
        dest_norm = norm(dest_abs)
        base_entry = state.get(dest_norm)
        base_hash = base_entry.get("sha256") if isinstance(base_entry, dict) else None
        repo_hash = sha256_file(src_abs)
        if not os.path.lexists(dest_abs):
            status = "missing-live"
        elif os.path.islink(dest_abs):
            raw_target = os.readlink(dest_abs)
            resolved = norm(raw_target if os.path.isabs(raw_target) else os.path.join(os.path.dirname(dest_abs), raw_target))
            if resolved == dotfiles_norm or resolved.startswith(dotfiles_norm + os.sep):
                status = "repo-changed"
            elif not os.path.isfile(dest_abs):
                status = "untracked-diff" if base_hash is None else ("live-changed" if repo_hash == base_hash else "conflict")
            else:
                live_hash = managed_hash(dest_abs, sha256_file)
                if repo_hash == live_hash:
                    status = "match"
                elif base_hash is None:
                    status = "untracked-diff"
                elif live_hash == base_hash:
                    status = "repo-changed"
                elif repo_hash == base_hash:
                    status = "live-changed"
                else:
                    status = "conflict"
        elif os.path.isdir(dest_abs):
            status = "untracked-diff" if base_hash is None else ("live-changed" if repo_hash == base_hash else "conflict")
        else:
            live_hash = managed_hash(dest_abs, sha256_file)
            if repo_hash == live_hash:
                status = "match"
            elif base_hash is None:
                status = "untracked-diff"
            elif live_hash == base_hash:
                status = "repo-changed"
            elif repo_hash == base_hash:
                status = "live-changed"
            else:
                status = "conflict"
    counts[status] = counts.get(status, 0) + 1
    if status != "match":
        drifts.append((status, rel_src, dest_abs))

total = len(expanded)
matched = counts.get("match", 0)
if drifts:
    for status, rel_src, dest_abs in drifts:
        print(f"  [{status}] {rel_src} -> {dest_abs}")
    detail = ", ".join(f"{k}={v}" for k, v in sorted(counts.items()) if k != "match")
    print(f"差分:     {label} {len(drifts)}/{total} 件 ({detail})")
    sys.exit(1)

if not summary_mode:
    print(f"済み:     {label} {matched}/{total} 件一致")
sys.exit(0)
PY
}

# copy.conf 登録ファイルを読み取り専用で全件検査する（一致=0, 差分/欠落あり=1）
check_copy_files() {
  local summary_mode=0
  if [ "${1:-}" = "--summary" ]; then
    summary_mode=1
  fi
  _ensure_copy_entries_loaded

  local pairs=()
  local i entry src dest group
  for ((i = 0; i < ${#COPY_ENTRIES[@]}; i++)); do
    entry="${COPY_ENTRIES[$i]}"
    group="${COPY_GROUPS[$i]}"
    src="${entry%%:*}"
    dest="${entry#*:}"
    pairs+=("${group}"$'\t'"${src}"$'\t'"${dest}")
  done

  _check_expanded_pairs "$summary_mode" "設定ファイル" ${pairs[@]+"${pairs[@]}"}
}

# Karabiner 設定ファイルを読み取り専用で検査する（一致=0, 差分/欠落あり=1）
check_karabiner_files() {
  local summary_mode=0
  if [ "${1:-}" = "--summary" ]; then
    summary_mode=1
  fi
  if [ ! -d "$DOTFILES_DIR/.config/karabiner" ]; then
    return 0
  fi
  _check_expanded_pairs "$summary_mode" "Karabiner 設定" $'karabiner\t.config/karabiner\t'"$HOME/.config/karabiner"
}

# copy.conf と Karabiner の対象ファイルを展開し、フィルタに合う行を出力する
# mode: exact (pull 用: グループ・src・dest の完全一致) / fuzzy (diff 用: 部分一致も許可)
# 出力形式: group<TAB>rel_src<TAB>dest_abs
_resolve_copy_targets() {
  local mode="$1"
  local filter="${2:-}"
  _ensure_copy_entries_loaded

  local pairs=()
  local i entry src dest group
  for ((i = 0; i < ${#COPY_ENTRIES[@]}; i++)); do
    entry="${COPY_ENTRIES[$i]}"
    group="${COPY_GROUPS[$i]}"
    src="${entry%%:*}"
    dest="${entry#*:}"
    pairs+=("${group}"$'\t'"${src}"$'\t'"${dest}")
  done
  if [ -d "$DOTFILES_DIR/.config/karabiner" ]; then
    pairs+=($'karabiner\t.config/karabiner\t'"$HOME/.config/karabiner")
  fi

  python3 - "$DOTFILES_DIR" "$HOME" "$mode" "$filter" ${pairs[@]+"${pairs[@]}"} <<'PY'
import os
import sys

dotfiles_dir = sys.argv[1]
home_dir = sys.argv[2]
match_mode = sys.argv[3]
raw_filter = sys.argv[4]
raw_entries = sys.argv[5:]

norm_filter = raw_filter
if norm_filter.startswith("~/"):
    norm_filter = os.path.join(home_dir, norm_filter[2:])
elif norm_filter == "~":
    norm_filter = home_dir
norm_filter_clean = os.path.normpath(norm_filter) if norm_filter else ""

results = []
for raw in raw_entries:
    group, rel_src, dest_root = raw.split("\t", 2)
    src_root = os.path.join(dotfiles_dir, rel_src)
    if not os.path.exists(src_root):
        continue
    if os.path.isdir(src_root):
        for walk_root, dirnames, filenames in os.walk(src_root):
            dirnames.sort()
            filenames.sort()
            for fname in filenames:
                fpath = os.path.join(walk_root, fname)
                rel_sub = os.path.relpath(fpath, src_root)
                rel_full = os.path.join(rel_src, rel_sub)
                dest_file = os.path.join(dest_root, rel_sub)
                results.append((group, rel_src, rel_full, dest_root, dest_file))
    else:
        results.append((group, rel_src, rel_src, dest_root, dest_root))

for group, entry_src, rel_full, entry_dest, dest_file in results:
    if not raw_filter:
        print(f"{group}\t{rel_full}\t{dest_file}")
        continue
    exact_match = (
        raw_filter == group
        or raw_filter == entry_src
        or raw_filter == rel_full
        or norm_filter_clean == os.path.normpath(entry_src)
        or norm_filter_clean == os.path.normpath(rel_full)
        or norm_filter == entry_dest
        or norm_filter == dest_file
        or norm_filter_clean == os.path.normpath(entry_dest)
        or norm_filter_clean == os.path.normpath(dest_file)
    )
    if match_mode == "exact":
        matched = exact_match
    else:
        matched = exact_match or (raw_filter in rel_full) or (norm_filter in dest_file)
    if matched:
        print(f"{group}\t{rel_full}\t{dest_file}")
PY
}

# 差分があるファイルについて unified diff を読み取り専用で表示する
diff_copy_files() {
  local filter="${1:-}"
  local targets=()
  local line
  while IFS= read -r line; do
    [ -n "$line" ] && targets+=("$line")
  done < <(_resolve_copy_targets "fuzzy" "$filter")

  if [ "${#targets[@]}" -eq 0 ]; then
    if [ -n "$filter" ]; then
      echo "エラー: 対象が見つかりません: $filter" >&2
      return 1
    fi
    echo "差分はありません"
    return 0
  fi

  local diff_count=0
  local group rel_src dest_abs src_abs status
  for line in "${targets[@]}"; do
    IFS=$'\t' read -r group rel_src dest_abs <<< "$line"
    src_abs="$DOTFILES_DIR/$rel_src"
    status="$(classify_copy_file "$src_abs" "$dest_abs")" || return 1
    [ "$status" = "match" ] && continue

    diff_count=$((diff_count + 1))
    echo "=== [$status] $rel_src → $dest_abs ==="
    if [ ! -e "$dest_abs" ] && [ ! -L "$dest_abs" ]; then
      echo "(live ファイルが存在しません: $dest_abs)"
    elif [ -d "$dest_abs" ]; then
      echo "(live 側はディレクトリです: $dest_abs)"
    elif _has_host_additions "$dest_abs"; then
      python3 "$DOTFILES_DIR/lib/host_additions.py" diff "$src_abs" "$dest_abs" || return 1
    else
      diff -u "$src_abs" "$dest_abs" || true
    fi
    echo ""
  done

  if [ "$diff_count" -eq 0 ]; then
    echo "差分はありません"
  fi
  return 0
}

# live 側の変更をリポジトリ側へ逆同期し、applied-hashes.json を更新する
pull_copy_target() {
  local target="${1:-}"
  if [ -z "$target" ]; then
    echo "エラー: 逆同期する対象（グループ名・リポジトリ相対パス・配置先パス）を指定してください" >&2
    return 1
  fi

  local targets=()
  local line
  while IFS= read -r line; do
    [ -n "$line" ] && targets+=("$line")
  done < <(_resolve_copy_targets "exact" "$target")

  if [ "${#targets[@]}" -eq 0 ]; then
    echo "エラー: 対象が見つかりません: $target" >&2
    return 1
  fi

  local rc=0
  local group rel_src dest_abs src_abs
  for line in "${targets[@]}"; do
    IFS=$'\t' read -r group rel_src dest_abs <<< "$line"
    src_abs="$DOTFILES_DIR/$rel_src"
    if [ ! -f "$dest_abs" ]; then
      echo "警告:     live ファイルが存在しないためスキップ: $dest_abs" >&2
      rc=1
      continue
    fi
    if cmp -s "$src_abs" "$dest_abs"; then
      _record_applied_hash "$src_abs" "$dest_abs" "$rel_src"
      echo "済み:     $rel_src (差分なし)"
      continue
    fi
    echo "=== pull: $dest_abs → $rel_src ==="
    if _has_host_additions "$dest_abs"; then
      python3 "$DOTFILES_DIR/lib/host_additions.py" pull "$src_abs" "$dest_abs" || return 1
    else
      diff -u "$src_abs" "$dest_abs" || true
      cp -p "$dest_abs" "$src_abs"
    fi
    _record_applied_hash "$src_abs" "$dest_abs" "$rel_src"
    echo "逆同期:   $rel_src ← $dest_abs"
  done

  return "$rc"
}

cleanup_legacy_git_config_symlink() {
  local legacy="$HOME/.config/git/config"
  local managed="$DOTFILES_DIR/.config/git/config"

  [ -L "$legacy" ] || return 0

  local target
  target="$(_resolve_link_target "$legacy")"

  if [[ "$target" == "$DOTFILES_DIR" || "$target" == "$DOTFILES_DIR/"* ]] || { [ -e "$target" ] && cmp -s "$managed" "$target"; }; then
    echo "移行:     $legacy (旧 Git config リンクを削除)"
    rm "$legacy"
  else
    echo "移行:     $legacy (管理外リンクをバックアップ)"
    backup_path "$legacy"
  fi
}
