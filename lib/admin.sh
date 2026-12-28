#!/usr/bin/env bash
# 管理者権限 (sudo) が要る導入処理
# 引数なしの install.sh では実行せず、./install.sh sudo で実行する。

# Brewfile の tap を登録する（未登録の tap の cask は brew info で引けないため）
tap_brewfile_taps() {
  local tap
  while IFS= read -r tap; do
    brew tap "$tap"
  done < <(sed -n "s/^tap '\([^']*\)'$/\1/p" "$1")
}

# path の置き先 (存在する最も近い親 directory) に今のユーザーで書き込めるかを確かめる
target_writable() {
  local dir="${1/#\~/$HOME}"
  dir="$(dirname "$dir")"
  while [ ! -e "$dir" ]; do
    dir="$(dirname "$dir")"
  done
  [ -w "$dir" ]
}

# Brewfile の cask のうち、導入・更新で sudo を求めるものを出力する。
# 対象は、インストーラ (pkg / installer) で入るもの、uninstall に sudo: true を持つもの、
# 置き先や uninstall.delete / rmdir に書き込めない場所を含むもの
# (例: Docker Desktop の /usr/local/bin、iStat Menus の /Library/LaunchDaemons)。通常の brew bundle から外す。
list_admin_casks() {
  local brewfile="$1"
  local casks=()
  local cask
  while IFS= read -r cask; do
    casks+=("$cask")
  done < <(sed -n "s/^cask '\([^']*\)'$/\1/p" "$brewfile")
  [ "${#casks[@]}" -eq 0 ] && return 0
  # インストーラ形式・sudo 明示は置き先を空で、それ以外は対象パスを 1 行ずつ「cask<TAB>パス」で出す
  local cask_info
  cask_info="$(brew info --cask --json=v2 "${casks[@]}")" || return 1
  printf '%s\n' "$cask_info" \
    | jq -r '.casks[] | .full_token as $token
        | if ([.artifacts[] | objects | keys[]] | any(. == "pkg" or . == "installer")) then "\($token)\t"
          elif ([.artifacts[] | objects | .uninstall? // [] | .. | objects | select(.sudo? == true)] | length > 0) then "\($token)\t"
          else (
            [
              (.artifacts[] | .. | objects | .target? | if type == "object" then .path? else . end | strings),
              (.artifacts[] | objects | .uninstall? // [] | .[] | objects | (.delete?, .rmdir?) | if type == "array" then .[] else . end | strings)
            ] | unique | .[] | "\($token)\t\(.)"
          )
          end' \
    | while IFS=$'\t' read -r cask target; do
        if [ -z "$target" ] || ! target_writable "$target"; then
          echo "$cask"
        fi
      done \
    | uniq
}

# Brewfile から指定した cask の行を除いて書き出す
write_brewfile_without_casks() {
  local brewfile="$1" dest="$2"
  shift 2
  local patterns=()
  local cask
  for cask in "$@"; do
    patterns+=(-e "cask '$cask'")
  done
  if [ "${#patterns[@]}" -eq 0 ]; then
    cp "$brewfile" "$dest"
  else
    grep -v -Fx "${patterns[@]}" "$brewfile" > "$dest" || [ "$?" -eq 1 ]
  fi
}

# Brewfile の cask_args・tap と、指定した cask の行だけを書き出す
write_brewfile_with_casks() {
  local brewfile="$1" dest="$2"
  shift 2
  grep -E '^(cask_args|tap) ' "$brewfile" > "$dest" || true
  local cask
  for cask in "$@"; do
    grep -Fx "cask '$cask'" "$brewfile" >> "$dest"
  done
}

# Brewfile に登録した非公式 tap の cask を信頼対象にする。
trust_brewfile_casks() {
  local brewfile="${1:-${DOTFILES_DIR:-${SCRIPT_DIR:-}}/Brewfile}"
  local cask
  while IFS= read -r cask; do
    [ -z "$cask" ] && continue
    brew trust --cask "$cask"
  done < <(sed -n "s/^cask '\([^']*\/[^']*\/[^']*\)'$/\1/p" "$brewfile")
}

# 管理者権限が要る cask のうち未導入のものを案内する（後方互換ラッパー）
report_missing_admin_casks() {
  report_admin_cask_status "$@"
}

# 管理者権限が要る cask の未導入・更新待ち状態を報告する
# --check 指定時は未導入または更新待ちがある場合に終了コード 1 を返す
# 引数: 省略時は Brewfile から自動算出、ファイルパス 1 個ならその Brewfile から算出、それ以外は cask 一覧として扱う
report_admin_cask_status() {
  local check_mode=0
  if [ "${1:-}" = "--check" ]; then
    check_mode=1
    shift
  fi

  if ! command -v brew &>/dev/null; then
    echo "スキップ: Homebrew がインストールされていません"
    return 2
  fi

  local casks=()
  local cask
  local admin_output
  if [ "$#" -eq 0 ]; then
    local default_brewfile="${DOTFILES_DIR:-${SCRIPT_DIR:-}}/Brewfile"
    if [ -f "$default_brewfile" ]; then
      if ! admin_output="$(list_admin_casks "$default_brewfile")"; then
        echo "エラー:   管理者権限が要る cask の判定に失敗しました" >&2
        return 1
      fi
      while IFS= read -r cask; do
        [ -n "$cask" ] && casks+=("$cask")
      done <<< "$admin_output"
    fi
  elif [ "$#" -eq 1 ] && [ -f "$1" ]; then
    if ! admin_output="$(list_admin_casks "$1")"; then
      echo "エラー:   管理者権限が要る cask の判定に失敗しました" >&2
      return 1
    fi
    while IFS= read -r cask; do
      [ -n "$cask" ] && casks+=("$cask")
    done <<< "$admin_output"
  else
    casks=("$@")
  fi

  if [ "${#casks[@]}" -eq 0 ]; then
    echo "済み:     管理者権限が要る cask はありません"
    return 0
  fi

  local installed outdated_all
  local missing=()
  local outdated=()
  local short
  installed="$(brew list --cask -1 2>/dev/null || true)"
  outdated_all="$(brew outdated --cask --quiet 2>/dev/null || true)"

  for cask in "${casks[@]}"; do
    short="${cask##*/}"
    if ! grep -Fqx "$short" <<< "$installed"; then
      missing+=("$cask")
    elif grep -Fqx "$short" <<< "$outdated_all" || grep -Fqx "$cask" <<< "$outdated_all"; then
      outdated+=("$cask")
    fi
  done

  if [ "${#missing[@]}" -eq 0 ] && [ "${#outdated[@]}" -eq 0 ]; then
    echo "済み:     管理者権限が要る cask (${#casks[@]}件) は導入済み・最新"
    return 0
  fi

  if [ "${#missing[@]}" -gt 0 ]; then
    echo "未導入:   管理者権限が要る cask: ${missing[*]}"
  fi
  if [ "${#outdated[@]}" -gt 0 ]; then
    echo "更新あり: 管理者権限が要る cask: ${outdated[*]}"
  fi
  echo "          ./install.sh sudo で導入・更新する"

  if [ "$check_mode" -eq 1 ]; then
    return 1
  fi
  return 0
}

# mkcert のローカル CA がシステムに登録済みかを、パスワードなしで確認する
mkcert_ca_installed() {
  security find-certificate -c "mkcert" /Library/Keychains/System.keychain &>/dev/null
}

ensure_sudo_askpass() {
  if [ -z "${SUDO_ASKPASS:-}" ]; then
    unset SUDO_ASKPASS
    if ! (: <>/dev/tty) 2>/dev/null; then
      echo "非対話環境で管理者権限が要る処理を実行するには SUDO_ASKPASS を設定してください" >&2
      return 1
    fi
    return 0
  fi
  if [ ! -f "$SUDO_ASKPASS" ] || [ ! -x "$SUDO_ASKPASS" ]; then
    echo "エラー: SUDO_ASKPASS に実行可能なファイルを指定してください" >&2
    return 1
  fi
  export SUDO_ASKPASS
  if ! sudo -A -v </dev/null; then
    echo "エラー: SUDO_ASKPASS を使った sudo の認証に失敗しました" >&2
    return 1
  fi
}

run_mkcert_install() {
  if [ -z "${SUDO_ASKPASS:-}" ]; then
    mkcert -install
    return $?
  fi
  local real_sudo shim_dir rc=0
  real_sudo="$(command -v sudo)" || return 1
  shim_dir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-sudo-shim.XXXXXX")"
  chmod 700 "$shim_dir"
  printf '#!/bin/sh\nexec "%s" -A "$@"\n' "$real_sudo" > "$shim_dir/sudo"
  chmod 700 "$shim_dir/sudo"
  PATH="$shim_dir:$PATH" mkcert -install </dev/null || rc=$?
  rm -rf "$shim_dir"
  return "$rc"
}

# 管理者権限が要る処理をまとめて実行する。
run_admin_tasks() {
  local brewfile="$1"

  echo "--- 管理者権限が要る導入 ---"
  ensure_sudo_askpass || return 1

  tap_brewfile_taps "$brewfile"
  local casks=()
  local cask
  local admin_output
  if ! admin_output="$(list_admin_casks "$brewfile")"; then
    echo "エラー: 管理者権限が要る cask の判定に失敗しました" >&2
    return 1
  fi
  while IFS= read -r cask; do
    [ -n "$cask" ] && casks+=("$cask")
  done <<< "$admin_output"

  if [ "${#casks[@]}" -gt 0 ]; then
    echo "対象:     ${casks[*]}"
    mkdir -p "$SCRIPT_DIR/tmp"
    local admin_brewfile bundle_rc=0
    admin_brewfile="$(mktemp "$SCRIPT_DIR/tmp/brew-admin.XXXXXX")"
    if ! write_brewfile_with_casks "$brewfile" "$admin_brewfile" "${casks[@]}"; then
      rm -f "$admin_brewfile"
      return 1
    fi
    brew bundle --file="$admin_brewfile" </dev/null || bundle_rc=$?
    rm -f "$admin_brewfile"
    [ "$bundle_rc" -eq 0 ] || return "$bundle_rc"
  fi

  echo "--- mkcert ローカル CA ---"
  if command -v mkcert &>/dev/null; then
    ensure_sudo_askpass || return 1
    run_mkcert_install || return 1
  else
    echo "スキップ: mkcert が未導入のためローカル CA を登録しません"
  fi
  echo ""
}
