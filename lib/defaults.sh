#!/usr/bin/env bash
# macOS defaults 設定の定義と適用関数（install.sh から読み込み）

# 設定定義: "ドメイン キー 型 値 説明"
# 型: -bool, -int, -float, -string
DEFAULTS=(
  # Google Drive: フォルダ名を英語（My Drive）に固定する
  # ローカライズされた名前（マイドライブ）だと repo パスの扱いが壊れるため
  "com.google.drivefs.settings DisableLocalizedVirtualFolders -bool true"
)

# macOS システムショートカット定義: "ID enabled(true/false) ASCII キーコード 修飾キー"
# com.apple.symbolichotkeys の AppleSymbolicHotKeys へ部分適用する
SYMBOLIC_HOTKEYS=(
  # ID 30: 選択部分のピクチャをファイルとして保存（Cmd+Shift+4）を無効化
  "30 false 52 21 1179648"
  # ID 31: 選択部分のピクチャをクリップボードにコピーを Ctrl+Opt+Cmd+4（0x1c0000）へ割当
  # macOS 画面共有の RFBEventHelperd は Cmd+Shift+4 を横取りするが Ctrl+Opt+Cmd+4 は横取りしないため、
  # Karabiner の Cmd+Shift+4 -> Ctrl+Opt+Cmd+4 と組み合わせて画面共有中でもローカル取得を維持する
  "31 true 52 21 1835008"
  # ID 64: Spotlight 検索を表示を Ctrl+Shift+Space（0x60000）へ割当
  # システム設定は Shift+Space を登録できないため、Karabiner の Shift+Space -> Ctrl+Shift+Space と組み合わせて Shift+Space で開く
  "64 true 32 49 393216"
)

SPOTLIGHT_NEVER_INDEX_RELATIVE_PATHS=(
  ".git"
  ".obsidian"
  "Daily/attachments"
)

apply_symbolic_hotkeys() {
  if [ "${#SYMBOLIC_HOTKEYS[@]}" -eq 0 ]; then
    return 0
  fi

  if ! command -v defaults >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
    echo "スキップ: com.apple.symbolichotkeys（defaults または python3 が見つかりません）"
    return 0
  fi

  local src_plist dst_plist rc
  src_plist=$(mktemp)
  dst_plist=$(mktemp)

  # 未設定の環境でも安全に扱えるよう、export 失敗時は空ファイルとして処理する
  if ! defaults export com.apple.symbolichotkeys - > "$src_plist" 2>/dev/null; then
    : > "$src_plist"
  fi

  rc=0
  python3 - "$src_plist" "$dst_plist" "${SYMBOLIC_HOTKEYS[@]}" <<'PY' || rc=$?
import os
import plistlib
import sys

src_path, dst_path = sys.argv[1], sys.argv[2]
entries = sys.argv[3:]

if os.path.getsize(src_path) == 0:
    data = {}
else:
    with open(src_path, "rb") as f:
        data = plistlib.load(f)
    if not isinstance(data, dict):
        data = {}

hotkeys = data.get("AppleSymbolicHotKeys")
if not isinstance(hotkeys, dict):
    hotkeys = {}
    data["AppleSymbolicHotKeys"] = hotkeys

changed = False
for entry in entries:
    hotkey_id, enabled_str, ascii_str, keycode_str, mod_str = entry.split()
    enabled = enabled_str == "true"
    params = [int(ascii_str), int(keycode_str), int(mod_str)]

    cur = hotkeys.get(hotkey_id)
    cur_enabled = cur.get("enabled") if isinstance(cur, dict) else None
    cur_val = cur.get("value") if isinstance(cur, dict) else None
    cur_type = cur_val.get("type") if isinstance(cur_val, dict) else None
    cur_params = cur_val.get("parameters") if isinstance(cur_val, dict) else None

    is_same = (
        type(cur_enabled) is bool
        and cur_enabled == enabled
        and cur_type == "standard"
        and isinstance(cur_params, list)
        and len(cur_params) == 3
        and all(type(x) is int for x in cur_params)
        and cur_params == params
    )
    if is_same:
        print(f"済み:     com.apple.symbolichotkeys {hotkey_id}")
        continue

    updated = dict(cur) if isinstance(cur, dict) else {}
    updated["enabled"] = enabled
    updated["value"] = {"parameters": params, "type": "standard"}
    hotkeys[hotkey_id] = updated
    print(f"設定:     com.apple.symbolichotkeys {hotkey_id} (enabled={enabled_str}, parameters={params})")
    changed = True

if changed:
    with open(dst_path, "wb") as f:
        plistlib.dump(data, f, fmt=plistlib.FMT_BINARY)
    sys.exit(10)
sys.exit(0)
PY

  if [ "$rc" -eq 10 ]; then
    if ! defaults import com.apple.symbolichotkeys "$dst_plist"; then
      rm -f "$src_plist" "$dst_plist"
      return 1
    fi
    # ログアウトなしで変更後のショートカットを WindowServer へ反映する
    local activate_settings="/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"
    if [ -x "$activate_settings" ]; then
      "$activate_settings" -u
    fi
  elif [ "$rc" -ne 0 ]; then
    rm -f "$src_plist" "$dst_plist"
    return "$rc"
  fi

  rm -f "$src_plist" "$dst_plist"
}

apply_defaults() {
  for entry in "${DEFAULTS[@]}"; do
    local domain key type value
    read -r domain key type value <<< "$entry"

    local current
    current=$(defaults read "$domain" "$key" 2>/dev/null || echo "")

    # defaults read の戻り値を期待値と比較
    local expected
    case "$type" in
      -bool)
        if [ "$value" = "true" ]; then expected="1"; else expected="0"; fi
        ;;
      *)
        expected="$value"
        ;;
    esac

    if [ "$current" = "$expected" ]; then
      echo "済み:     $domain $key"
    else
      echo "設定:     $domain $key = $value"
      defaults write "$domain" "$key" "$type" "$value"
    fi
  done

  apply_symbolic_hotkeys
}

apply_spotlight_never_index() {
  local vault relative_path target marker
  local vault_found=0

  for vault in "$HOME"/Library/CloudStorage/GoogleDrive-*/"My Drive"/Obsidian/u1memo; do
    [ -d "$vault" ] || continue
    vault_found=1

    for relative_path in "${SPOTLIGHT_NEVER_INDEX_RELATIVE_PATHS[@]}"; do
      target="$vault/$relative_path"
      if [ ! -d "$target" ]; then
        echo "スキップ: Spotlight 除外対象がありません: $target"
        continue
      fi

      marker="$target/.metadata_never_index"
      if [ -e "$marker" ]; then
        echo "済み:     $marker"
      else
        : > "$marker"
        chmod 600 "$marker"
        echo "作成:     $marker"
      fi
    done
  done

  if [ "$vault_found" -eq 0 ]; then
    echo "スキップ: Google Drive の Obsidian/u1memo がありません"
  fi
}

# 内蔵ボリューム向け Spotlight 索引停止コマンドを ~/.local/bin へ配布する。
# apply（mdutil -i off）は install では実行しない。利用者が明示的に apply する。
install_disable_spotlight_indexing() {
  local dest="$HOME/.local/bin/disable-spotlight-indexing"

  mkdir -p "$(dirname "$dest")"
  copy_item "scripts/disable-spotlight-indexing.sh" "$dest"
  if [ ! -f "$dest" ]; then
    echo "エラー: $dest を配置できませんでした" >&2
    return 1
  fi
  chmod 755 "$dest"
}

# 読み取り専用で DEFAULTS と SYMBOLIC_HOTKEYS を検査する（一致=0, 差分=1, スキップ=2）
check_defaults() {
  if [ "${DOTFILES_CHECK_SKIP_DEFAULTS:-0}" = "1" ]; then
    echo "スキップ: macOS defaults 検査 (DOTFILES_CHECK_SKIP_DEFAULTS=1)"
    return 2
  fi
  if ! command -v defaults >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
    echo "スキップ: defaults または python3 が見つかりません"
    return 2
  fi

  local drifted=0
  local entry domain key type value current expected
  for entry in "${DEFAULTS[@]}"; do
    read -r domain key type value <<< "$entry"
    current="$(defaults read "$domain" "$key" 2>/dev/null || echo "")"
    case "$type" in
      -bool)
        if [ "$value" = "true" ]; then expected="1"; else expected="0"; fi
        ;;
      *)
        expected="$value"
        ;;
    esac
    if [ "$current" = "$expected" ]; then
      echo "済み:     $domain $key"
    else
      echo "差分:     $domain $key (期待=$expected, 実際=${current:-未設定})"
      drifted=1
    fi
  done

  if [ "${#SYMBOLIC_HOTKEYS[@]}" -gt 0 ]; then
    local src_plist rc=0
    src_plist="$(mktemp)"
    if ! defaults export com.apple.symbolichotkeys - > "$src_plist" 2>/dev/null; then
      : > "$src_plist"
    fi
    python3 - "$src_plist" "${SYMBOLIC_HOTKEYS[@]}" <<'PY' || rc=$?
import os
import plistlib
import sys

src_path = sys.argv[1]
entries = sys.argv[2:]

if os.path.getsize(src_path) == 0:
    data = {}
else:
    with open(src_path, "rb") as fh:
        data = plistlib.load(fh)
    if not isinstance(data, dict):
        data = {}

hotkeys = data.get("AppleSymbolicHotKeys")
if not isinstance(hotkeys, dict):
    hotkeys = {}

drifted = False
for entry in entries:
    hotkey_id, enabled_str, ascii_str, keycode_str, mod_str = entry.split()
    enabled = enabled_str == "true"
    params = [int(ascii_str), int(keycode_str), int(mod_str)]

    cur = hotkeys.get(hotkey_id)
    cur_enabled = cur.get("enabled") if isinstance(cur, dict) else None
    cur_val = cur.get("value") if isinstance(cur, dict) else None
    cur_type = cur_val.get("type") if isinstance(cur_val, dict) else None
    cur_params = cur_val.get("parameters") if isinstance(cur_val, dict) else None

    is_same = (
        type(cur_enabled) is bool
        and cur_enabled == enabled
        and cur_type == "standard"
        and isinstance(cur_params, list)
        and len(cur_params) == 3
        and all(type(x) is int for x in cur_params)
        and cur_params == params
    )
    if is_same:
        print(f"済み:     com.apple.symbolichotkeys {hotkey_id}")
    else:
        print(
            f"差分:     com.apple.symbolichotkeys {hotkey_id} "
            f"(期待: enabled={enabled_str}, parameters={params} / "
            f"実際: enabled={cur_enabled}, parameters={cur_params})"
        )
        drifted = True

sys.exit(1 if drifted else 0)
PY
    rm -f "$src_plist"
    if [ "$rc" -ne 0 ]; then
      drifted=1
    fi
  fi

  return "$drifted"
}

# 読み取り専用で Spotlight 除外スクリプトと .metadata_never_index マーカーを検査する（一致=0, 差分/欠落=1）
check_spotlight() {
  local root_dir="${DOTFILES_DIR:-${SCRIPT_DIR:-}}"
  local bin_dir="${DOTFILES_LOCAL_BIN_DIR:-$HOME/.local/bin}"
  local src="$root_dir/scripts/disable-spotlight-indexing.sh"
  local dest="$bin_dir/disable-spotlight-indexing"
  local drifted=0

  if [ ! -f "$dest" ]; then
    echo "欠落:     $dest"
    drifted=1
  elif ! cmp -s "$src" "$dest"; then
    echo "差分:     $dest (管理ファイルと不一致)"
    drifted=1
  elif [ ! -x "$dest" ]; then
    echo "差分:     $dest (実行権限なし)"
    drifted=1
  else
    echo "済み:     $dest"
  fi

  local vault relative_path target marker
  local vault_found=0
  for vault in "$HOME"/Library/CloudStorage/GoogleDrive-*/"My Drive"/Obsidian/u1memo; do
    [ -d "$vault" ] || continue
    vault_found=1
    for relative_path in "${SPOTLIGHT_NEVER_INDEX_RELATIVE_PATHS[@]}"; do
      target="$vault/$relative_path"
      [ -d "$target" ] || continue
      marker="$target/.metadata_never_index"
      if [ -e "$marker" ]; then
        echo "済み:     $marker"
      else
        echo "欠落:     $marker"
        drifted=1
      fi
    done
  done

  if [ "$vault_found" -eq 0 ]; then
    echo "スキップ: Google Drive の Obsidian/u1memo がありません"
  fi

  return "$drifted"
}
