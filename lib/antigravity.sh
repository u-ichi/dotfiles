#!/usr/bin/env bash
# Antigravity CLI の導入と、追加クレジット消費の設定。

ensure_antigravity() {
  local antigravity_brewfile
  mkdir -p "$SCRIPT_DIR/tmp"
  antigravity_brewfile="$(mktemp "$SCRIPT_DIR/tmp/antigravity.XXXXXX")"
  if ! grep -Fx "cask 'antigravity-cli'" "$SCRIPT_DIR/Brewfile" > "$antigravity_brewfile"; then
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

sync_antigravity_settings() {
  python3 - "$SCRIPT_DIR/.config/antigravity/settings.json" "$HOME/.gemini/antigravity-cli/settings.json" <<'PYTHON'
import json
import os
import re
import sys
import tempfile
from pathlib import Path


def expand_rule(rule: str, home: str) -> str:
    # sandbox 内の read_file / write_file は絶対パスが必要なため、先頭の ~/ を $HOME へ展開する
    return re.sub(r"^(read_file|write_file)\(~/", lambda m: f"{m.group(1)}({home}/", rule)


source, destination = map(Path, sys.argv[1:])
home = str(Path.home())
managed = json.loads(source.read_text())
settings = json.loads(destination.read_text()) if destination.exists() else {}
if not isinstance(settings, dict):
    settings = {}

expected_permissions = {}
for key, value in managed.items():
    if key == "permissions" and isinstance(value, dict):
        cur_perms = settings.get("permissions")
        merged_perms = dict(cur_perms) if isinstance(cur_perms, dict) else {}
        for list_key, rules in value.items():
            if not isinstance(rules, list):
                merged_perms[list_key] = rules
                continue
            existing = merged_perms.get(list_key)
            merged_list = []
            if isinstance(existing, list):
                for item in existing:
                    if item not in merged_list:
                        merged_list.append(item)
            expanded_rules = [expand_rule(r, home) if isinstance(r, str) else r for r in rules]
            for item in expanded_rules:
                if item not in merged_list:
                    merged_list.append(item)
            merged_perms[list_key] = merged_list
            expected_permissions[list_key] = expanded_rules
        settings["permissions"] = merged_perms
    else:
        settings[key] = value

destination.parent.mkdir(parents=True, exist_ok=True)
fd, tmp_name = tempfile.mkstemp(dir=str(destination.parent), prefix=".settings.", suffix=".tmp")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(json.dumps(settings, indent=2, ensure_ascii=False) + "\n")
    os.replace(tmp_name, destination)
except Exception:
    if os.path.exists(tmp_name):
        os.unlink(tmp_name)
    raise

written = json.loads(destination.read_text())
for key, value in managed.items():
    if key == "permissions" and isinstance(value, dict):
        written_perms = written.get("permissions", {})
        for list_key, expanded_rules in expected_permissions.items():
            written_list = written_perms.get(list_key, [])
            assert all(rule in written_list for rule in expanded_rules), (
                f"permissions.{list_key} の反映確認に失敗しました"
            )
    else:
        assert written.get(key) == value, f"{key} の反映確認に失敗しました"

print(
    "Antigravity CLI: 管理する設定を適用しました "
    f"(useG1Credits={managed.get('useG1Credits')}, toolPermission={managed.get('toolPermission')})"
)
PYTHON
}
