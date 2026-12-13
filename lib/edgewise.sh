#!/usr/bin/env bash
# Edgewise の明示導入と署名の確認

EDGEWISE_APP="${EDGEWISE_APP_DIR:-/Applications}/Edgewise.app"
EDGEWISE_KEYCHAIN="${EDGEWISE_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
EDGEWISE_SIGNER="dotfiles Edgewise Local Signing"

_edgewise_pin() {
  local pin
  pin="$(grep -Ev '^[[:space:]]*(#|$)' "$DOTFILES_DIR/Edgewisefile")" || return 1
  if [[ ! "$pin" =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+\|[0-9a-f]{40}$ ]]; then
    echo "エラー: Edgewisefile に GitHub source|commit SHA を1行で指定してください" >&2
    return 1
  fi
  printf '%s\n' "$pin"
}

_edgewise_certificate() {
  security find-certificate -p -c "$EDGEWISE_SIGNER" "$EDGEWISE_KEYCHAIN" |
    /usr/bin/openssl x509 -noout -subject -issuer -nameopt RFC2253 -fingerprint -sha1 |
    awk -v name="CN=$EDGEWISE_SIGNER" '
      /^subject=/ { sub(/^subject= */, ""); subject = $0 }
      /^issuer=/ { sub(/^issuer= */, ""); issuer = $0 }
      /^SHA1 Fingerprint=/ { sub(/^SHA1 Fingerprint=/, ""); gsub(/:/, ""); fingerprint = $0 }
      END {
        if (subject != name || issuer != name || length(fingerprint) != 40) exit 1
        print fingerprint
      }'
}

_edgewise_create_identity() (
  local pass
  dir="$(mktemp -d)"
  trap 'rm -rf "$dir"' EXIT
  pass="$(/usr/bin/openssl rand -hex 32)"
  # 秘密鍵はパイプで渡し、暗号化した PKCS#12 だけを一時保存する。
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -sha256 \
    -subj "/CN=$EDGEWISE_SIGNER" -addext 'basicConstraints=critical,CA:FALSE' \
    -addext 'keyUsage=critical,digitalSignature' -addext 'extendedKeyUsage=critical,codeSigning' \
    -keyout /dev/stdout |
    pass="$pass" /usr/bin/openssl pkcs12 -export -passout env:pass -out "$dir/signing.p12"
  security import "$dir/signing.p12" -k "$EDGEWISE_KEYCHAIN" -P "$pass" -x -T /usr/bin/codesign
)

_edgewise_verify() {
  local cert="$1" app="$2"
  [[ "$cert" =~ ^[0-9A-F]{40}$ ]] &&
    codesign --verify --deep --strict -R="identifier \"io.github.edgewise.Edgewise\" and certificate leaf = H\"$cert\"" "$app"
}

_edgewise_replace_app() (
  mkdir -p "$(dirname "$EDGEWISE_APP")"
  stage="$(mktemp -d "$(dirname "$EDGEWISE_APP")/.edgewise.XXXXXX")"
  trap 'rm -rf "$stage"' EXIT
  ditto "$1" "$stage/Edgewise.app"
  # 同じ bundle ID の別のコピーは終了しない。既存のアプリは同じボリューム上で交換する。
  swift - "$stage/Edgewise.app" "$EDGEWISE_APP" <<'SWIFT'
import AppKit

let source = URL(fileURLWithPath: CommandLine.arguments[1])
let target = URL(fileURLWithPath: CommandLine.arguments[2])
let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.edgewise.Edgewise")
for app in apps where app.bundleURL?.resolvingSymlinksInPath() == target.resolvingSymlinksInPath() {
    guard app.terminate() else { exit(1) }
    let deadline = Date().addingTimeInterval(10)
    while !app.isTerminated && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    guard app.isTerminated else { exit(1) }
}
if FileManager.default.fileExists(atPath: target.path) {
    guard renamex_np(source.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
        perror("Edgewise.app")
        exit(1)
    }
} else {
    try FileManager.default.moveItem(at: source, to: target)
}
SWIFT
)

install_edgewise() (
  local pin sha repo cert state
  pin="$(_edgewise_pin)"
  sha="${pin#*|}"
  repo="$HOME/.local/share/dotfiles/edgewise"
  state="$(_dotfiles_state_dir)"
  mkdir -p "$state"
  git init -q "$repo"
  cd "$repo" || exit 1
  git fetch --depth=1 "https://github.com/${pin%|*}.git" "$sha"
  git checkout --detach "$sha"
  git diff --exit-code HEAD --stat

  if [ ! -f "$EDGEWISE_KEYCHAIN" ]; then
    echo "エラー: キーチェーンがありません: $EDGEWISE_KEYCHAIN" >&2
    return 1
  fi
  if ! security find-certificate -c "$EDGEWISE_SIGNER" "$EDGEWISE_KEYCHAIN" &>/dev/null; then
    _edgewise_create_identity
  fi
  cert="$(_edgewise_certificate)"

  unset DEVELOPER_ID NOTARY_PROFILE
  if [ "$(uname -m)" = arm64 ]; then
    export ARCHS=arm64
  fi
  ./Scripts/build-app.sh
  codesign --force --deep --sign "$cert" --keychain "$EDGEWISE_KEYCHAIN" dist/Edgewise.app
  _edgewise_verify "$cert" dist/Edgewise.app
  _edgewise_replace_app dist/Edgewise.app
  printf '%s\n' "$sha" > "$state/edgewise.sha"
)

check_edgewise() {
  if [ ! -d "$EDGEWISE_APP" ]; then
    echo "スキップ: Edgewise は未導入です"
    return 2
  fi

  local pin installed cert rc=0
  pin="$(_edgewise_pin)" || return 1
  installed="$(cat "$(_dotfiles_state_dir)/edgewise.sha" 2>/dev/null || true)"
  if [ "$installed" = "${pin#*|}" ]; then
    echo "済み:     commit SHA 一致 ($installed)"
  else
    echo "差分:     commit SHA 不一致 (記録: ${installed:-なし}, Edgewisefile: ${pin#*|})"
    rc=1
  fi
  if cert="$(_edgewise_certificate 2>/dev/null)" && _edgewise_verify "$cert" "$EDGEWISE_APP" 2>/dev/null; then
    echo "済み:     自己署名証明書 $EDGEWISE_SIGNER で署名済み"
  else
    echo "差分:     自己署名証明書 $EDGEWISE_SIGNER による署名を確認できません"
    rc=1
  fi
  return "$rc"
}
