#!/usr/bin/env bash
# dotfiles の差分・健全性を読み取り専用で定期検査し、問題がある時だけ Slack に通知する。
# LLM 呼び出し・ファイル変更は一切行わない。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null || true)"
REPO_ROOT="${DOTFILES_DIR:-$DEFAULT_REPO_ROOT}"
ENV_FILE="${DOTFILES_MAINTENANCE_ENV_FILE:-$HOME/.config/dotfiles-maintenance/env}"
NO_SLACK=0

usage() {
  cat <<'EOF'
Usage: scripts/drift-check-alert.sh [--repo-root PATH] [--env-file PATH] [--no-slack]

dotfiles の設定差分・環境健全性を読み取り専用で検査する。
問題がない場合は何も出力せず終了コード 0 で終了する。
差分・警告があり SLACK_WEBHOOK_URL が設定されている場合は Slack Webhook に要約を通知する。
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo-root)
      [[ $# -ge 2 ]] || { echo "--repo-root requires PATH" >&2; exit 2; }
      REPO_ROOT="$2"
      shift
      ;;
    --env-file)
      [[ $# -ge 2 ]] || { echo "--env-file requires PATH" >&2; exit 2; }
      ENV_FILE="$2"
      shift
      ;;
    --no-slack)
      NO_SLACK=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if [[ -z "$REPO_ROOT" ]]; then
  echo "エラー: リポジトリのルートを特定できません。--repo-root PATH を指定してください" >&2
  exit 2
fi

if [[ -r "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  . "$ENV_FILE"
  set +a
fi

CHECK_CMD="${DOTFILES_DRIFT_CHECK_CMD:-$REPO_ROOT/install.sh}"
CURL_BIN="${DOTFILES_DRIFT_CURL_BIN:-curl}"

if [[ ! -x "$CHECK_CMD" ]]; then
  echo "エラー: 検査コマンドが実行できません: $CHECK_CMD" >&2
  exit 2
fi

set +e
SUMMARY_OUT="$("$CHECK_CMD" check --summary 2>&1)"
CHECK_RC=$?
set -e

# 差分・警告がなければ無音で正常終了する
if [[ "$CHECK_RC" -eq 0 ]]; then
  exit 0
fi

printf '%s\n' "$SUMMARY_OUT"

if [[ "$NO_SLACK" -eq 0 && -n "${SLACK_WEBHOOK_URL:-}" ]]; then
  payload_file="$(mktemp)"
  trap 'rm -f "$payload_file"' EXIT

  host_name="$(hostname -s 2>/dev/null || hostname 2>/dev/null || echo 'unknown')"
  now_jst="$(TZ=Asia/Tokyo date '+%Y-%m-%d %H:%M %Z' 2>/dev/null || date '+%Y-%m-%d %H:%M')"

  python3 - "$payload_file" "$host_name" "$now_jst" "$SUMMARY_OUT" <<'PY'
import json
import sys

payload_file, host_name, now_jst, summary = sys.argv[1:5]
max_chars = 3500
body = summary.strip()
if len(body) > max_chars:
    body = body[:max_chars] + "\n...(省略)"

text = f"[dotfiles drift-check] {host_name} ({now_jst})\n```\n{body}\n```"
with open(payload_file, "w", encoding="utf-8") as fh:
    json.dump({"text": text}, fh, ensure_ascii=False)
PY

  if ! "$CURL_BIN" -fsS \
    -X POST \
    -H 'Content-Type: application/json; charset=utf-8' \
    --data @"$payload_file" \
    "$SLACK_WEBHOOK_URL" >/dev/null; then
    echo "エラー: Slack Webhook への通知に失敗しました" >&2
    exit 2
  fi
fi

exit "$CHECK_RC"
