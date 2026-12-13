#!/usr/bin/env bash
# dotfiles の設定差分・環境健全性を読み取り専用で総合検査する関数群（install.sh から読み込み）

# Git の core.hooksPath が hooks に設定されているか確認する（一致=0, 不一致=1, スキップ=2）
check_git_hooks_path() {
  local root_dir="${DOTFILES_DIR:-${SCRIPT_DIR:-}}"
  if [ ! -e "$root_dir/.git" ]; then
    echo "スキップ: Git リポジトリではありません ($root_dir)"
    return 2
  fi
  if ! command -v git &>/dev/null; then
    echo "スキップ: git が見つかりません"
    return 2
  fi

  local current
  current="$(git -C "$root_dir" config --get core.hooksPath 2>/dev/null || true)"
  if [ "$current" = "hooks" ]; then
    echo "済み:     git core.hooksPath = hooks"
    return 0
  fi

  echo "差分:     git core.hooksPath が 'hooks' ではありません (現在: ${current:-未設定})"
  echo "          修正: git -C \"$root_dir\" config core.hooksPath hooks"
  return 1
}

# pnpm 実行時設定に最低限のサプライチェーン防御設定が入っているか確認する（一致=0, 不一致=1, スキップ=2）
check_pnpm_runtime_config() {
  if [ "${DOTFILES_CHECK_SKIP_PNPM:-0}" = "1" ]; then
    echo "スキップ: pnpm 実行時設定検査 (DOTFILES_CHECK_SKIP_PNPM=1)"
    return 2
  fi
  if ! command -v pnpm &>/dev/null || ! command -v python3 &>/dev/null; then
    echo "スキップ: pnpm または python3 が見つかりません"
    return 2
  fi

  local raw_json
  if ! raw_json="$(pnpm config list --json 2>/dev/null)"; then
    echo "スキップ: pnpm config list --json の実行に失敗しました"
    return 2
  fi

  python3 - "$raw_json" <<'PY'
import json
import sys

raw = sys.argv[1]
start = raw.find("{")
if start == -1:
    print("スキップ: pnpm config list --json の出力から JSON を抽出できません")
    sys.exit(2)

try:
    data = json.loads(raw[start:])
except ValueError:
    print("スキップ: pnpm config list --json の JSON 解析に失敗しました")
    sys.exit(2)

expected = {
    "minimumReleaseAge": 10080,
    "blockExoticSubdeps": True,
    "trustPolicy": "no-downgrade",
}

drifted = []
for key, exp in expected.items():
    actual = data.get(key)
    if actual != exp:
        drifted.append((key, exp, actual))

if not drifted:
    print("済み:     pnpm 実行時設定 (minimumReleaseAge, blockExoticSubdeps, trustPolicy)")
    sys.exit(0)

for key, exp, actual in drifted:
    print(f"差分:     pnpm {key} (期待={exp!r}, 実際={actual!r})")
sys.exit(1)
PY
}

# Homebrew の整合性（bundle check / cleanup dry-run / admin cask / trust / broken cask links）を検査する
# 戻り値: 問題なし=0, 差分/警告あり=1, スキップ=2
check_homebrew_audit() {
  if [ "${DOTFILES_CHECK_SKIP_BREW:-0}" = "1" ]; then
    echo "スキップ: Homebrew 監査 (DOTFILES_CHECK_SKIP_BREW=1)"
    return 2
  fi
  if ! command -v brew &>/dev/null; then
    echo "スキップ: Homebrew がインストールされていません"
    return 2
  fi

  local root_dir="${DOTFILES_DIR:-${SCRIPT_DIR:-}}"
  local brewfile="$root_dir/Brewfile"
  if [ ! -f "$brewfile" ]; then
    echo "スキップ: Brewfile が見つかりません ($brewfile)"
    return 2
  fi

  local issues=0

  # 1. brew bundle check（読み取り専用）
  local bundle_out
  if bundle_out="$(brew bundle check --file="$brewfile" --no-upgrade --verbose 2>&1)"; then
    echo "済み:     brew bundle check"
  else
    echo "差分:     brew bundle check で未満足項目があります"
    printf '%s\n' "$bundle_out" | sed 's/^/  /'
    issues=1
  fi

  # 2. brew bundle cleanup（--force なしの dry-run）
  local cleanup_out
  cleanup_out="$(brew bundle cleanup --file="$brewfile" 2>/dev/null || true)"
  if [ -n "$cleanup_out" ]; then
    echo "警告:     Brewfile 未記載の Homebrew パッケージがあります (brew bundle cleanup):"
    printf '%s\n' "$cleanup_out" | sed 's/^/  /'
    issues=1
  else
    echo "済み:     brew bundle cleanup (管理外なし)"
  fi

  # 3. 管理者権限が要る cask の未導入・更新待ち状態
  if declare -F report_admin_cask_status >/dev/null 2>&1; then
    local admin_rc=0
    report_admin_cask_status --check "$brewfile" || admin_rc=$?
    if [ "$admin_rc" -eq 1 ]; then
      issues=1
    fi
  fi

  # 4. brew trust 差分検査（非公式 tap formula / cask の未信頼および管理外残骸）
  local trust_json
  if trust_json="$(brew trust --json=v1 2>/dev/null)"; then
    local trust_rc=0
    python3 - "$brewfile" "$trust_json" <<'PY' || trust_rc=$?
import json
import re
import sys

brewfile_path, trust_raw = sys.argv[1:3]
try:
    trust = json.loads(trust_raw)
except ValueError:
    sys.exit(0)

trusted_taps = set(trust.get("taps") or [])
trusted_formulae = set(trust.get("formulae") or [])
trusted_casks = set(trust.get("casks") or [])

bf_taps = set()
bf_formulae = set()
bf_casks = set()
with open(brewfile_path, "r", encoding="utf-8") as fh:
    for line in fh:
        line = line.strip()
        m_tap = re.match(r"^tap '([^']+)'$", line)
        if m_tap:
            bf_taps.add(m_tap.group(1))
            continue
        m_formula = re.match(r"^brew '([^'/]+/[^'/]+/[^'/]+)'$", line)
        if m_formula:
            bf_formulae.add(m_formula.group(1))
            continue
        m_cask = re.match(r"^cask '([^'/]+/[^'/]+/[^'/]+)'$", line)
        if m_cask:
            bf_casks.add(m_cask.group(1))
            continue

def tap_of(full_name: str) -> str:
    parts = full_name.split("/")
    return f"{parts[0]}/{parts[1]}" if len(parts) >= 2 else ""

missing_formulae = sorted(
    f for f in bf_formulae if f not in trusted_formulae and tap_of(f) not in trusted_taps
)
missing_casks = sorted(
    c for c in bf_casks if c not in trusted_casks and tap_of(c) not in trusted_taps
)
extra_formulae = sorted(f for f in trusted_formulae if f not in bf_formulae)
extra_casks = sorted(c for c in trusted_casks if c not in bf_casks)
extra_taps = sorted(t for t in trusted_taps if t not in bf_taps)

drifted = False
if missing_formulae:
    print(f"差分:     brew trust 未登録 formula: {', '.join(missing_formulae)}")
    drifted = True
if missing_casks:
    print(f"差分:     brew trust 未登録 cask: {', '.join(missing_casks)}")
    drifted = True
if extra_taps:
    print(f"警告:     Brewfile にない brew trust tap: {', '.join(extra_taps)}")
    drifted = True
if extra_formulae:
    print(f"警告:     Brewfile にない brew trust formula: {', '.join(extra_formulae)}")
    drifted = True
if extra_casks:
    print(f"警告:     Brewfile にない brew trust cask: {', '.join(extra_casks)}")
    drifted = True

if not drifted:
    print("済み:     brew trust 登録状態")
sys.exit(1 if drifted else 0)
PY
    if [ "$trust_rc" -ne 0 ]; then
      issues=1
    fi
  fi

  # 5. brew list --cask と Caskroom リンク切れ検出
  local brew_prefix caskroom installed_casks
  brew_prefix="$(brew --prefix 2>/dev/null || true)"
  caskroom="$(brew --caskroom 2>/dev/null || true)"
  installed_casks="$(brew list --cask -1 2>/dev/null || true)"
  local broken_rc=0
  python3 - "$brew_prefix" "$caskroom" "$installed_casks" <<'PY' || broken_rc=$?
import os
import sys

brew_prefix, caskroom, installed_raw = sys.argv[1:4]
broken = []

if brew_prefix:
    bin_dir = os.path.join(brew_prefix, "bin")
    if os.path.isdir(bin_dir):
        for name in sorted(os.listdir(bin_dir)):
            path = os.path.join(bin_dir, name)
            if not os.path.islink(path):
                continue
            target = os.readlink(path)
            resolved = target if os.path.isabs(target) else os.path.normpath(os.path.join(bin_dir, target))
            if "Caskroom" in resolved and not os.path.exists(path):
                broken.append(f"リンク切れ: {path} -> {target}")

if caskroom and os.path.isdir(caskroom):
    for cask in sorted(line.strip() for line in installed_raw.splitlines() if line.strip()):
        cask_dir = os.path.join(caskroom, cask)
        if not os.path.isdir(cask_dir):
            broken.append(f"Caskroom 欠落: {cask} ({cask_dir})")

if broken:
    for msg in broken:
        print(f"警告:     Homebrew cask {msg}")
    sys.exit(1)

print("済み:     Homebrew cask リンク整合性")
sys.exit(0)
PY
  if [ "$broken_rc" -ne 0 ]; then
    issues=1
  fi

  return "$issues"
}

# よく重複配置されるコマンドの PATH 競合 (which -a) を検出する（問題なし=0, 競合あり=1, スキップ=2）
check_command_shadowing() {
  if [ "${DOTFILES_CHECK_SKIP_SHADOW:-0}" = "1" ]; then
    echo "スキップ: PATH 競合検査 (DOTFILES_CHECK_SKIP_SHADOW=1)"
    return 2
  fi

  local commands_str="${DOTFILES_SHADOW_COMMANDS:-tflint betterdisplaycli uv node npm codex python3 bun terraform gh mkcert gws}"
  local issues=0
  local cmd found_lines
  for cmd in $commands_str; do
    found_lines="$(which -a "$cmd" 2>/dev/null || true)"
    [ -z "$found_lines" ] && continue

    local shadow_rc=0
    python3 - "$cmd" "$found_lines" "$HOME" <<'PY' || shadow_rc=$?
import os
import sys

cmd = sys.argv[1]
paths = [line.strip() for line in sys.argv[2].splitlines() if line.strip()]
home = sys.argv[3]
# mise shims は版切替の入口であり、/usr/bin 配下は macOS 標準コマンド (python3 スタブ等) のため競合から除く
mise_shims_prefix = os.path.join(home, ".local", "share", "mise", "shims") + os.sep

unique_real = []
display = []
for p in paths:
    if p.startswith(mise_shims_prefix) or p.startswith("/usr/bin/"):
        continue
    real = os.path.realpath(p)
    if real not in unique_real:
        unique_real.append(real)
        display.append(p)

if len(unique_real) > 1:
    print(f"警告:     コマンド競合 ({cmd}): {' / '.join(display)}")
    sys.exit(1)
sys.exit(0)
PY
    if [ "$shadow_rc" -ne 0 ]; then
      issues=1
    fi
  done

  if [ "$issues" -eq 0 ]; then
    echo "済み:     主要コマンドの PATH 競合なし ($commands_str)"
  fi
  return "$issues"
}

# Homebrew Cask の codex に com.apple.quarantine が残っていないか確認する（問題なし=0, 警告=1, スキップ=2）
check_codex_quarantine() {
  local brew_link="${DOTFILES_CODEX_BREW_LINK:-/opt/homebrew/bin/codex}"
  if [ ! -e "$brew_link" ] && [ ! -L "$brew_link" ]; then
    echo "スキップ: codex リンクなし ($brew_link)"
    return 2
  fi

  local real_bin
  real_bin="$(readlink "$brew_link" 2>/dev/null || true)"
  if [ "$real_bin" = "$HOME/.local/bin/codex" ]; then
    if [ -x "$HOME/.local/bin/codex" ]; then
      echo "済み:     codex quarantine 対策済み"
      return 0
    fi
    echo "警告:     codex リンク先が存在しないか実行できません: $HOME/.local/bin/codex"
    return 1
  fi

  local cask_bin cask_dir
  cask_bin="$(realpath "$brew_link" 2>/dev/null || true)"
  if [ -z "$cask_bin" ] || [ ! -x "$cask_bin" ]; then
    echo "警告:     codex の実体バイナリを確認できません: $brew_link"
    return 1
  fi

  cask_dir="$(dirname "$cask_bin")"
  if command -v xattr &>/dev/null && grep -q 'com.apple.quarantine' < <(xattr -l "$cask_dir" 2>/dev/null); then
    echo "警告:     codex に com.apple.quarantine が残っています ($cask_dir)"
    return 1
  fi

  echo "済み:     codex quarantine なし"
  return 0
}

# LaunchAgents 配下の全 plist について存在しない実行ファイル・スクリプト・作業ディレクトリを検出する
# 戻り値: 問題なし=0, 異常あり=1, ディレクトリ未存在=2
check_launchagents_hygiene() {
  local agents_dir="${DOTFILES_LAUNCHAGENTS_DIR:-$HOME/Library/LaunchAgents}"
  if [ ! -d "$agents_dir" ]; then
    echo "スキップ: LaunchAgents ディレクトリが存在しません ($agents_dir)"
    return 2
  fi

  python3 - "$agents_dir" "$HOME" <<'PY'
import os
import plistlib
import re
import shlex
import shutil
import sys

agents_dir, home_dir = sys.argv[1], sys.argv[2]

SHELL_BINS = {"sh", "bash", "zsh", "fish", "dash", "ksh"}
INTERPRETER_BINS = SHELL_BINS | {"python", "python3", "node", "ruby", "perl", "osascript", "env"}
SCRIPT_EXTS = (".sh", ".py", ".js", ".mjs", ".cjs", ".ts", ".rb", ".pl", ".fish", ".zsh", ".command")
OUTPUT_FLAGS = {
    "-o", "--output", "--log", "--log-file", "--stdout", "--stderr",
    "--pid", "--pidfile", "--socket", "--sock", "--out", "--err",
}
REDIR_OPS = {">", ">>", ">&", "1>", "1>>", "2>", "2>>", "&>", "&>>"}


def tokenize_shell(text: str) -> list:
    lx = shlex.shlex(text, posix=True, punctuation_chars=True)
    lx.whitespace_split = True
    return list(lx)


def expand_home(path: str) -> str:
    if path.startswith("~/"):
        return os.path.join(home_dir, path[2:])
    if path == "~":
        return home_dir
    return path


def is_checkable_abs_path(token: str) -> bool:
    if not token.startswith("/"):
        return False
    if any(ch in token for ch in ("$", "*", "?", "`")):
        return False
    if token.startswith("/dev/") or token == "/dev":
        return False
    return True


def check_shell_command_paths(cmd_str: str) -> list:
    missing = []
    try:
        tokens = tokenize_shell(cmd_str)
    except ValueError:
        tokens = re.findall(r'"([^"]+)"|\'([^\']+)\'|(\S+)', cmd_str)
        tokens = [next(x for x in group if x) for group in tokens]

    skip_next = False
    for tok in tokens:
        if skip_next:
            skip_next = False
            continue
        if tok in REDIR_OPS or tok in OUTPUT_FLAGS:
            skip_next = True
            continue
        # リダイレクトとパスが結合した形式 (例: >/tmp/out) は出力先として除外
        if re.match(r"^(?:[0-9&]*>>?)", tok):
            continue
        # KEY=/path の形式は変数代入値を確認しない（PATH 等を誤検出しないため）
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tok):
            continue
        expanded = expand_home(tok)
        if is_checkable_abs_path(expanded) and not expanded.startswith("/tmp/"):
            if not os.path.exists(expanded):
                missing.append(expanded)
    return missing


issues = []
plist_files = sorted(
    f for f in os.listdir(agents_dir)
    if f.endswith(".plist") and os.path.isfile(os.path.join(agents_dir, f))
)

for fname in plist_files:
    fpath = os.path.join(agents_dir, fname)
    try:
        with open(fpath, "rb") as fh:
            data = plistlib.load(fh)
    except Exception as exc:
        issues.append(f"{fname}: plist 解析エラー ({exc})")
        continue

    if not isinstance(data, dict):
        issues.append(f"{fname}: plist ルートが辞書ではありません")
        continue

    # 1. Program
    program = data.get("Program")
    if isinstance(program, str) and program:
        prog_exp = expand_home(program)
        if prog_exp.startswith("/"):
            if not os.path.exists(prog_exp):
                issues.append(f"{fname}: Program が存在しません: {program}")
        elif shutil.which(prog_exp) is None:
            issues.append(f"{fname}: Program が PATH 上に見つかりません: {program}")

    # 2. ProgramArguments
    prog_args = data.get("ProgramArguments")
    if isinstance(prog_args, list) and len(prog_args) > 0:
        arg0 = prog_args[0]
        arg0_base = ""
        if isinstance(arg0, str) and arg0:
            arg0_exp = expand_home(arg0)
            arg0_base = os.path.basename(arg0_exp)
            if arg0_exp.startswith("/"):
                if not os.path.exists(arg0_exp):
                    issues.append(f"{fname}: ProgramArguments[0] が存在しません: {arg0}")
            elif shutil.which(arg0_exp) is None:
                issues.append(f"{fname}: ProgramArguments[0] が PATH 上に見つかりません: {arg0}")

        checked_first_script = False
        idx = 1
        while idx < len(prog_args):
            arg = prog_args[idx]
            if not isinstance(arg, str) or not arg:
                idx += 1
                continue

            # シェルの -c コマンド文字列内にある絶対パスを検査
            if arg0_base in SHELL_BINS and re.match(r"^-[A-Za-z]*c$", arg) and idx + 1 < len(prog_args):
                cmd_str = prog_args[idx + 1]
                if isinstance(cmd_str, str):
                    for missing_path in check_shell_command_paths(cmd_str):
                        issues.append(f"{fname}: -c コマンド内のパスが存在しません: {missing_path}")
                idx += 2
                continue

            # 出力先系フラグの直後引数はスキップ
            if arg in OUTPUT_FLAGS:
                idx += 2
                continue

            expanded = expand_home(arg)
            # シェル/インタプリタ直後の最初の非オプション引数がパスならスクリプトとして検査
            if arg0_base in INTERPRETER_BINS and not checked_first_script and not arg.startswith("-"):
                checked_first_script = True
                if is_checkable_abs_path(expanded):
                    if not os.path.exists(expanded):
                        issues.append(f"{fname}: スクリプト引数({idx})が存在しません: {arg}")
                    idx += 1
                    continue

            # その他の明らかなスクリプト・バイナリパス引数も検査
            if is_checkable_abs_path(expanded) and not expanded.startswith("/tmp/"):
                looks_like_script = (
                    expanded.endswith(SCRIPT_EXTS)
                    or "/.local/bin/" in expanded
                    or "/scripts/" in expanded
                )
                if looks_like_script and not os.path.exists(expanded):
                    issues.append(f"{fname}: 引数({idx})のパスが存在しません: {arg}")

            idx += 1

    # 3. WorkingDirectory
    working_dir = data.get("WorkingDirectory")
    if isinstance(working_dir, str) and working_dir:
        wd_exp = expand_home(working_dir)
        if not os.path.isdir(wd_exp):
            issues.append(f"{fname}: WorkingDirectory が存在しません: {working_dir}")

if issues:
    for item in issues:
        print(f"警告:     LaunchAgent {item}")
    sys.exit(1)

print(f"済み:     LaunchAgents 健全性 ({len(plist_files)} 件検査)")
sys.exit(0)
PY
}

# ~/.local/bin 配下の壊れたリンク・無効な exec ラッパー・残骸ファイル (.tmp.*, .backup.*) を検出する
# 戻り値: 問題なし=0, 異常あり=1, ディレクトリ未存在=2
check_local_bin_hygiene() {
  local bin_dir="${DOTFILES_LOCAL_BIN_DIR:-$HOME/.local/bin}"
  if [ ! -d "$bin_dir" ]; then
    echo "スキップ: $bin_dir が存在しません"
    return 2
  fi

  python3 - "$bin_dir" "$HOME" <<'PY'
import os
import re
import shlex
import sys

bin_dir, home_dir = sys.argv[1], sys.argv[2]
INTERPRETER_BINS = {"sh", "bash", "zsh", "fish", "python", "python3", "node", "ruby", "perl", "env"}
CMD_SEPARATORS = {";", "&&", "||", "|", "&"}
REDIR_OPS = {">", ">>", ">&", "1>", "1>>", "2>", "2>>", "&>", "&>>"}


def tokenize_shell(text: str) -> list:
    lx = shlex.shlex(text, posix=True, punctuation_chars=True)
    lx.whitespace_split = True
    return list(lx)


def expand_home(path: str) -> str:
    if path.startswith("~/"):
        return os.path.join(home_dir, path[2:])
    if path == "~":
        return home_dir
    return path


def is_static_abs_path(token: str) -> bool:
    return (
        token.startswith("/")
        and not any(ch in token for ch in ("$", "*", "?", "`"))
        and not token.startswith("/dev/")
    )


def inspect_exec_targets(fpath: str) -> list:
    missing = []
    try:
        st = os.stat(fpath)
        if st.st_size == 0 or st.st_size > 65536:
            return missing
        with open(fpath, "rb") as fh:
            raw = fh.read()
    except OSError:
        return missing

    if b"\x00" in raw:
        return missing
    if not raw.startswith(b"#!"):
        return missing

    try:
        text = raw.decode("utf-8", errors="replace")
    except Exception:
        return missing

    for line in text.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if not re.search(r"(^|[;&|]\s*)exec\s+", stripped):
            continue
        try:
            tokens = tokenize_shell(stripped)
        except ValueError:
            continue

        # exec トークンの位置を探す
        for i, tok in enumerate(tokens):
            if tok != "exec":
                continue
            j = i + 1
            # exec のオプション (-l, -c, -a name, --) を読み飛ばす
            while j < len(tokens):
                t = tokens[j]
                if t == "--":
                    j += 1
                    break
                if t == "-a":
                    j += 2
                    continue
                if t in ("-l", "-c"):
                    j += 1
                    continue
                break
            if j >= len(tokens):
                break

            target = expand_home(tokens[j])
            target_base = os.path.basename(target)
            if is_static_abs_path(target) and not os.path.exists(target):
                missing.append(target)

            # インタプリタ実行の場合は続く絶対パス引数も検査する（コマンド区切り・リダイレクト先は除外）
            if target_base in INTERPRETER_BINS:
                skip_next = False
                for extra in tokens[j + 1:]:
                    if skip_next:
                        skip_next = False
                        continue
                    if extra in CMD_SEPARATORS:
                        break
                    if extra in REDIR_OPS:
                        skip_next = True
                        continue
                    if extra.startswith("-"):
                        continue
                    extra_exp = expand_home(extra)
                    if is_static_abs_path(extra_exp) and not os.path.exists(extra_exp):
                        missing.append(extra_exp)
            break
    return missing


issues = []
entries = sorted(os.listdir(bin_dir))
for name in entries:
    full = os.path.join(bin_dir, name)

    # 1. 一時ファイル・バックアップ残骸
    if (
        name.startswith(".tmp.")
        or ".tmp." in name
        or name.startswith(".backup.")
        or ".backup." in name
    ):
        issues.append(f"残骸ファイル: {full}")
        continue

    # 2. 壊れたシンボリックリンク
    if os.path.islink(full):
        if not os.path.exists(full):
            issues.append(f"壊れたリンク: {full} -> {os.readlink(full)}")
            continue

    # 3. 存在しないパスを exec するラッパースクリプト
    if os.path.isfile(full):
        for dead in inspect_exec_targets(full):
            issues.append(f"無効な exec 参照: {full} -> {dead}")

if issues:
    for item in issues:
        print(f"警告:     local/bin {item}")
    sys.exit(1)

print(f"済み:     {bin_dir} 健全性 ({len(entries)} 件検査)")
sys.exit(0)
PY
}

# 個別検査を実行し、通常モード・--summary モード双方の整形と異常件数集計を行う内部ヘルパー
_doctor_run_section() {
  local summary_mode="$1"
  local title="$2"
  shift 2

  local out rc=0
  out="$("$@" 2>&1)" || rc=$?

  if [ "$rc" -eq 0 ]; then
    if [ "$summary_mode" -eq 0 ]; then
      echo "--- $title ---"
      [ -n "$out" ] && printf '%s\n' "$out"
      echo ""
    fi
    return 0
  elif [ "$rc" -eq 2 ]; then
    if [ "$summary_mode" -eq 0 ]; then
      echo "--- $title ---"
      [ -n "$out" ] && printf '%s\n' "$out"
      echo ""
    fi
    return 0
  fi

  if [ "$summary_mode" -eq 1 ]; then
    echo "[$title]"
    # summary 出力では一致行・スキップ行を省き、差分・警告行だけを簡潔に出す
    local filtered
    filtered="$(printf '%s\n' "$out" | grep -Ev '^(済み:|スキップ:)' || true)"
    if [ -n "$filtered" ]; then
      printf '%s\n' "$filtered"
    else
      printf '%s\n' "$out"
    fi
  else
    echo "--- $title ---"
    [ -n "$out" ] && printf '%s\n' "$out"
    echo ""
  fi
  return 1
}

# dotfiles の全項目を読み取り専用で総合検査する（問題なし=0, 差分/警告あり=1）
# オプション: --summary (Slack 通知向け簡潔出力。問題なしなら無音で終了コード 0)
run_dotfiles_check() {
  local summary_mode=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --summary)
        summary_mode=1
        ;;
      *)
        echo "エラー: 未知のオプションです: $1" >&2
        return 2
        ;;
    esac
    shift
  done

  if [ "$summary_mode" -eq 0 ]; then
    echo "=== dotfiles 状態検査 (読み取り専用) ==="
    echo ""
  fi

  local issues=0

  if [ "$summary_mode" -eq 1 ]; then
    _doctor_run_section 1 "設定ファイル" check_copy_files --summary || issues=$((issues + 1))
    _doctor_run_section 1 "Karabiner" check_karabiner_files --summary || issues=$((issues + 1))
  else
    _doctor_run_section 0 "設定ファイル" check_copy_files || issues=$((issues + 1))
    _doctor_run_section 0 "Karabiner" check_karabiner_files || issues=$((issues + 1))
  fi

  _doctor_run_section "$summary_mode" "Edgewise" check_edgewise || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "Orca" check_orca_settings || issues=$((issues + 1))
  if declare -F check_antigravity_settings >/dev/null 2>&1; then
    _doctor_run_section "$summary_mode" "Antigravity" check_antigravity_settings || issues=$((issues + 1))
  fi
  _doctor_run_section "$summary_mode" "Docker" check_docker_settings || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "AWS config" check_aws_config || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "macOS defaults" check_defaults || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "Spotlight" check_spotlight || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "Drift-check LaunchAgent" check_dotfiles_drift_alert || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "Git hooks" check_git_hooks_path || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "pnpm 実行時設定" check_pnpm_runtime_config || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "Homebrew" check_homebrew_audit || issues=$((issues + 1))
  if declare -F check_mise_audit >/dev/null 2>&1; then
    _doctor_run_section "$summary_mode" "mise" check_mise_audit || issues=$((issues + 1))
  fi
  _doctor_run_section "$summary_mode" "コマンド競合" check_command_shadowing || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "Codex quarantine" check_codex_quarantine || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "LaunchAgents 健全性" check_launchagents_hygiene || issues=$((issues + 1))
  _doctor_run_section "$summary_mode" "local/bin 健全性" check_local_bin_hygiene || issues=$((issues + 1))

  if [ "$issues" -gt 0 ]; then
    echo "問題検出: ${issues} 項目で差分または警告が見つかりました"
    return 1
  fi

  if [ "$summary_mode" -eq 0 ]; then
    echo "問題なし: すべての検査に通過しました"
  fi
  return 0
}
