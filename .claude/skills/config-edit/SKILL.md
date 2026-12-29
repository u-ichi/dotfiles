---
name: config-edit
description: >
  ツールの設定変更依頼を受けて、このリポジトリ内の設定ファイルを編集し、
  コピー方式で実機へ反映する。ホームディレクトリのファイルを直接編集せず、
  必ずリポジトリ経由で管理する。
  TRIGGER when: ユーザーが「〇〇の設定を変えて」「〇〇を設定して」
  「gitの設定」「fishのalias追加」「ghosttyのフォント変えて」
  「tmuxのキーバインド」「karabinerの設定」「miseの設定」「npmの設定」「pnpmの設定」「vscodeの設定」
  「herdrの設定」「orcaのフォント」「awsの設定」「macOS defaults」と依頼した時。
  DO NOT TRIGGER when: 設定ファイルの閲覧のみ、パッケージの追加（→ pkg-add）。
argument-hint: "<tool> <what-to-change>"
allowed-tools: Bash(bash *) Bash(git *) Bash(fish *) Bash(mise *) Bash(npm *) Bash(python3 *) Bash(taplo *) Bash(plutil *) Bash(pnpm *) Read Edit Write
---

# Config Edit スキル

ツールの設定変更を**このリポジトリ内のファイルを編集**し、`install.sh` のコピー方式で実機（`~/`）へ反映する。

## 大原則

1. **ホームディレクトリのファイルを直接編集しない。**
2. **配置はコピー方式**（`copy.conf` の `# @group <name>` 単位でソースとコピー先を宣言）。リポジトリを編集しただけでは実機に反映されないため、編集後に `./install.sh config <group>` や各専用 MODE で必ず反映する。
3. 実機側で直接変更してしまった場合は、`./install.sh diff [filter]` で差分を確認し、実機側を採用するなら `./install.sh pull <target>` でリポジトリへ逆同期する。

## 管理対象と編集先

### `copy.conf` によるコピー管理（`@group` 単位）

| グループ | ツール | リポジトリ内のパス | コピー先 | 反映方法 |
|---|---|---|---|---|
| `fish` | Fish (メイン / プラグイン / 補完 / 関数) | `.config/fish/config.fish`, `fish_plugins`, `completions/`, `functions/<name>.fish` | `~/.config/fish/...` | `./install.sh config fish`（プラグイン更新も含める場合は `./install.sh fish`） |
| `shell` | zsh / bash 起動設定（PATH 優先順・`NODE_PATH`） | `.config/zsh/{zshenv,zprofile}`, `.config/bash/bash_profile` | `~/.zshenv`, `~/.zprofile`, `~/.bash_profile` | `./install.sh config shell` |
| `git` | Git | `.config/git/config` | `~/.gitconfig` | `./install.sh config git`（個人情報は `~/.config/git/config.local` に分離） |
| `mise` | mise（CLI・言語ランタイム・設定・`NODE_PATH`） | `.config/mise/global.toml` | `~/.config/mise/config.toml` | `./install.sh config mise`（repo 内の untrusted 警告を避けるためソース側のみ `global.toml`。ロックファイル同期・ツール反映も含める場合は `./install.sh mise`、版上げと `.config/mise/global.lock` 更新は `./install.sh mise --upgrade --write-lock`） |
| `npm` | npm（サプライチェーン防御・固定グローバル `prefix=${HOME}/.local/share/npm-global`） | `.config/npm/npmrc` | `~/.npmrc` | `./install.sh config npm` |
| `pnpm` | pnpm 11+ | `.config/pnpm/config.yaml` | `~/Library/Preferences/pnpm/config.yaml` | `./install.sh config pnpm`（camelCase YAML 形式） |
| `vscode` | Visual Studio Code | `.config/vscode/settings.json` | `~/Library/Application Support/Code/User/settings.json` | `./install.sh config vscode`（拡張導入も含める場合は `./install.sh vscode`） |
| `ghostty` | Ghostty | `.config/ghostty/config` | `~/.config/ghostty/config` | `./install.sh config ghostty`、反映後 `Cmd+Shift+,` でリロード |
| `herdr` | Herdr | `.config/herdr/config.toml`, `reflow_clipboard.py`, `agent-detection/grok.toml`, `plugins/config/persiyanov.reviewr/config.toml` | `~/.config/herdr/...` | `./install.sh config herdr`（plugin 同期も含める場合は `./install.sh herdr`） |
| `glow` | Glow | `.config/glow/glow.yml` | `~/Library/Preferences/glow/glow.yml` | `./install.sh config glow` |
| `ssh` | SSH | `.config/ssh/config` | `~/.ssh/config` | `./install.sh config ssh`（ホスト定義は `~/.ssh/config.local` に分離） |
| `tmux` | tmux | `.config/tmux/tmux.conf` および補助スクリプト群 | `~/.config/tmux/...` | `./install.sh config tmux`、反映後 `prefix r` でリロード |

利用可能なグループ一覧は `./install.sh config`（引数なし）で確認できる。

### 部分同期・専用ハンドラで管理する対象（`copy.conf` 外）

以下の対象は全ファイル上書きではなく専用ロジックで同期するため、`copy.conf` には載せない。

| 対象 | リポジトリ内の管理箇所 | 実機への反映先・挙動 | 反映方法 |
|---|---|---|---|
| mise ロックファイル | `.config/mise/global.lock` | `lib/mise.sh`（`sync_mise_lock`）が存在時のみ 3-way ハッシュ保護付きで `~/.config/mise/mise.lock` へコピーし、`mise install --locked` と `mise reshim` を実行（`lint.sh` の許可リスト対象） | `./install.sh mise`（ロック更新・書き戻しは `./install.sh mise --upgrade [--write-lock]`） |
| Karabiner | `.config/karabiner/karabiner.json` | `~/.config/karabiner/karabiner.json` へコピーし、差分がある場合のみ console user server（v17+ / 旧版両対応）を再起動 | `./install.sh karabiner` |
| Orca | `.config/orca/settings.json` | `scripts/apply-orca-settings.py` が `~/Library/Application Support/orca` 配下の設定ファイルのうち `terminalFontFamily` / `terminalFontSize` のみ部分更新（Orca 終了中に実行） | `./install.sh orca` |
| Docker | `lib/docker.sh`, `scripts/docker-disk-maintenance.sh`, `.config/launchd/com.u-kt.docker-disk-maintenance.plist` | Docker Desktop AutoStart を有効化し、`~/.local/bin/docker-disk-maintenance` をコピーする。`~/agent/projects/agent-host/references/hosts.tsv` で `agents=yes` のホストでは Hermes の cron が起動するため LaunchAgent を削除する。それ以外の Mac では LaunchAgent を登録する | `./install.sh docker` |
| AWS | `.config/aws/config.d/*.conf` | `lib/aws.sh`（`assemble_aws_config`）がスニペットを連結して `~/.aws/config` を生成 | `./install.sh`（`all` フロー） |
| macOS defaults | `lib/defaults.sh` | macOS `defaults` と `com.apple.symbolichotkeys`（ID 30/31）を冪等適用し、変更時は `activateSettings -u` で即時反映 | `./install.sh defaults` |
| Git pre-commit フック | `hooks/pre-commit` | `./install.sh` が `git config --local core.hooksPath hooks` を設定して直接参照（`.git/hooks/pre-commit` へのコピーは行わない） | `./install.sh`（または `git config --local core.hooksPath hooks`） |

## 外部リポジトリとの管理境界（本リポジトリ対象外）

以下の AI エージェント設定は専用リポジトリで管理するため、このリポジトリでは編集・追加しない。

- **Codex CLI 設定** (`~/.codex/config.toml` / `~/.codex/AGENTS.md` / `~/.codex/hooks/` / `~/.codex/rules/` / `~/.agents/skills/`): 別リポジトリ `claude.codex` で管理する。
- **Antigravity CLI 設定** (`~/.gemini/antigravity-cli/settings.json`): 別リポジトリ `https://github.com/u-ichi/gemini-config` で管理する。本リポジトリは `Brewfile` と `lib/antigravity.sh` による `antigravity-cli` cask 導入のみを担当する。

## 3-way ハッシュ同期・保護スキップ・集中バックアップ

`lib/copy.sh` は前回適用時の SHA-256 を `~/.local/state/dotfiles/applied-hashes.json`（環境変数 `DOTFILES_STATE_DIR` で変更可能）に記録し、リポジトリ側・実機側・前回適用値の 3 者を比較して次の 6 状態に分類する。

- `match`: リポジトリ側と実機側が一致
- `repo-changed`: 実機側は前回適用値と一致し、リポジトリ側のみ更新（自動コピー対象）
- `missing-live`: 実機側ファイルが未配置（自動コピー対象）
- `live-changed`: リポジトリ側は前回適用値と一致し、実機側のみ更新（保護スキップ）
- `conflict`: リポジトリ側と実機側の双方が前回適用値から変化（保護スキップ）
- `untracked-diff`: 状態記録が未作成でリポジトリ側と実機側が不一致（保護スキップ）

`--force`（`DOTFILES_FORCE=1`）未指定では `live-changed` / `conflict` / `untracked-diff` を無断上書きせず保護スキップする。競合時の操作は次のとおり。

```bash
# 差分確認（読み取り専用）
./install.sh diff [filter]

# 実機側の変更をリポジトリへ逆同期し applied-hashes.json を更新
./install.sh pull <グループ名 | リポジトリ相対パス | 配置先パス>

# リポジトリ側の内容で強制上書き
./install.sh config <group> --force
# または全体適用
./install.sh --force
```

上書き前の既存ファイルはコピー先ディレクトリへ `.backup.*` を残さず、`~/.local/state/dotfiles/backups/<YYYYMMDDHHMMSS>/` に集約して退避する（対象ごとに最新 3 世代を保持）。

## 手順

### 1. 対象ツールと編集ファイルの特定

ユーザーの依頼から以下を特定する。

- どのツールの設定か（外部リポジトリ管理の Codex CLI / Antigravity CLI でないかも確認する）
- リポジトリ内のどのファイルを編集すべきか
- `copy.conf` グループ管理か、部分同期・専用ハンドラ対象か

不明な場合はユーザーに確認する。

### 2. 現在の設定と差分状態の確認

該当ファイルを Read で読み取り、既存設定の文脈を把握する。
実機側に未取り込みの編集がないか確認が必要な場合は `./install.sh diff <group またはパス>` を実行する。

### 3. 変更内容の提示

変更箇所・反映コマンドをユーザーに提示して承認を待つ。

```markdown
## 設定変更

**対象**: Ghostty (`.config/ghostty/config`)
**変更**: フォントサイズを 14 → 16 に変更
**反映コマンド**: `./install.sh config ghostty`

```diff
-font-size = 14
+font-size = 16
```

適用してよいですか？
```

### 4. リポジトリ内ファイルの編集

Edit ツールでリポジトリ内のファイルを編集する。設定ファイル内のコメントは日本語で書く。

### 5. 新規ファイル追加時の手順

リポジトリに存在しない設定ファイルを新規追加する場合は、以下の手順を追加で行う。

#### 5a. ファイルの作成

Write ツールで `.config/<tool>/<file>` など適切な場所にファイルを作成する。

#### 5b. `copy.conf` への登録

`copy.conf` の該当 `# @group <name>` セクション（新規ツールなら新しい `# @group <name>` を追加）へエントリを追記する。

```
# 形式: ソース(リポジトリ相対パス) : コピー先
.config/<tool>/<file> : $HOME/.config/<tool>/<file>
```

`lint.sh` は `.config/` 配下の未登録ファイルを検知するため、`copy.conf` への登録漏れがあると失敗する。
部分同期やリポジトリ内テストなど `copy.conf` に載せないファイルを追加する場合は、`lint.sh` の許可リスト（`config_allowlist_globs`）と整合させる。

### 6. lint 検査と反映・動作確認

#### 6a. リポジトリ検証（`lint.sh`）

編集内容に応じて `./lint.sh` を実行し、構文エラーや整合性崩れがないことを確認する。

```bash
# 全チェック実行（ShellCheck, fish --no-execute, tmux 隔離テスト・安全性検査,
# Orca / Herdr / Backlog / Maintenance / Drift-check / Mise Phase 2 (scripts/test-mise-phase2.sh) / Spotlight テスト,
# taplo (TOML), python3 json.tool (JSON), plutil (plist), 整合性チェック）
./lint.sh

# copy.conf / .config / Brewfile / install.sh MODE / pnpm YAML / Git config / plist の整合性のみ高速確認
./lint.sh --parity-only
```

#### 6b. 実機への反映

```bash
# copy.conf グループ単位での反映
./install.sh config <group>

# 専用ハンドラを持つ対象の例
./install.sh mise                         # global.toml + global.lock 同期と locked 導入・reshim
./install.sh mise --upgrade --write-lock  # ロック更新・導入後に .config/mise/global.lock へ書き戻し
./install.sh fish
./install.sh vscode
./install.sh herdr
./install.sh karabiner
./install.sh orca
./install.sh defaults
./install.sh docker

# AWS config や Git hooks を含めた全体同期
./install.sh
```

保護スキップが出た場合は、`./install.sh diff <target>` で中身を確認してから `./install.sh pull <target>` または `--force` で解決する。

#### 6c. 状態診断とツール別動作確認

```bash
# 読み取り専用の総合状態検査（設定差分・部分同期・mise 監査・which -a 競合・core.hooksPath・pnpm 実行時設定等）
./install.sh check
```

ツールごとの動作確認:

| ツール | 確認方法 |
|---|---|
| Git | `git config --list` で該当設定を確認。フックは `git config --local --get core.hooksPath` が `hooks` であること |
| Fish / zsh / bash | `fish -c "<command>"` や新しいシェルで PATH 優先順（`~/.local/share/mise/shims` → `~/.local/share/npm-global/bin` → `/opt/homebrew/bin`）と `NODE_PATH` を確認 |
| mise | `./install.sh mise` 後に `mise ls --global`、`mise lock --global --check`、`./install.sh check` の mise 監査を確認 |
| npm | `./install.sh config npm` 後に `npm config get prefix` が `~/.local/share/npm-global` であること、および `ignore-scripts` / `min-release-age` を確認 |
| Ghostty | `./install.sh config ghostty` 後、`Cmd+Shift+,` でリロードして動作確認 |
| tmux | `./install.sh config tmux` 後、`tmux source-file ~/.config/tmux/tmux.conf` または `prefix r`。sidebar 変更時は `.config/tmux/test-ai-sidebars-isolated.sh` で検証 |
| Karabiner | `./install.sh karabiner` で差分があれば自動再起動される。反映されなければ Karabiner-Elements を確認 |
| pnpm | `pnpm config list --json` で `minimumReleaseAge` / `blockExoticSubdeps` / `trustPolicy` を確認 |
| Orca | Orca 終了状態で `./install.sh orca` を実行し、`./install.sh check` で一致を確認 |
| VS Code | `./install.sh config vscode`（または `./install.sh vscode`）後に VS Code で設定反映を確認 |
| AWS | `./install.sh` 後に `~/.aws/config` の内容と `./install.sh check` の AWS セクションを確認 |

## 注意事項

### Git の個人情報とフック

- `.config/git/config` には個人情報（name, email）を直接書かない。`include.path = ~/.config/git/config.local` で分離されており、個人情報は `~/.config/git/config.local`（リポジトリ外）に書く。
- `hooks/pre-commit` は `git config --local core.hooksPath hooks` で直接参照する。`copy.conf` へ追加しない。

### SSH のホスト定義

`.config/ssh/config` には `Include config.local` のみ記述する。実際のホスト定義（IP, ユーザー名等）は `~/.ssh/config.local`（リポジトリ外）に書く。

### Fish の `functions/`

Fish の `functions/` は個別ファイル単位で `copy.conf` に登録する方式。新しい関数ファイルを追加したら `copy.conf` の `# @group fish` に追記する。テーマ生成物（bobthefish, fisher 自動生成）は `.gitignore` で除外済み。

### mise 設定とロックファイル

- `.config/mise/global.toml`（コピー先 `~/.config/mise/config.toml`）でグローバル CLI ツール・言語ランタイム・`[settings]`・`[env]`（`NODE_PATH = "{{env.HOME}}/.local/share/npm-global/lib/node_modules"`）を管理する。リポジトリ側を `config.toml` にすると checkout 内で untrusted 警告が出るため `global.toml` と命名している。
- `.config/mise/global.lock` は `copy.conf` には載せず、`lib/mise.sh`（`sync_mise_lock`）が存在時のみ `~/.config/mise/mise.lock` へ 3-way ハッシュ保護付きで同期する（`lint.sh` の許可リストに登録済み）。
- `global.toml` でツールや版を変更した場合は `./install.sh mise --upgrade --write-lock` でロックファイルを更新して `.config/mise/global.lock` へ書き戻す。設定のみ同期する場合は `./install.sh config mise`、既存ロックでの再現同期は `./install.sh mise` を使う。

### npm グローバル `prefix` と PATH 優先順

- `.config/npm/npmrc`（コピー先 `~/.npmrc`）はサプライチェーン防御に加えて `prefix=${HOME}/.local/share/npm-global` を固定している。これにより `Npmfile` のグローバルパッケージが `mise` の Node.js 版切替を跨いで同じ場所に配置される。
- Fish（`.config/fish/config.fish`）、zsh（`.config/zsh/{zshenv,zprofile}`）、bash（`.config/bash/bash_profile`）の PATH 優先順は次の順序で統一している。
  1. `~/.local/share/mise/shims`
  2. `~/.local/share/npm-global/bin`
  3. `/opt/homebrew/bin`（zsh / bash では `/opt/homebrew/sbin` を含む）
  4. Fish では続けて `~/.local/bin`
- あわせて各シェル起動ファイルで `NODE_PATH="$HOME/.local/share/npm-global/lib/node_modules"` を設定する。PATH や `mise` / `npm` 周りの設定を変更した場合は、`./lint.sh` に組み込まれた `scripts/test-mise-phase2.sh` で整合性を検証する。

### pnpm 11 設定

pnpm 11 以降は旧 `rc`（kebab-case）の `minimum-release-age` 等を無視するため、`.config/pnpm/config.yaml` に camelCase YAML 形式で記述する。`lint.sh` と `./install.sh check` が必須キー（`minimumReleaseAge` / `blockExoticSubdeps` / `trustPolicy`）を検証する。

### Karabiner

`karabiner.json` は Karabiner-Elements の FSEvents 監視制約があるため `copy.conf` には載せず、`./install.sh karabiner`（`sync_karabiner`）でコピーと console user server 再起動を行う。手動編集時は JSON 構文を壊さないよう `./lint.sh` で確認する。

### Orca

Orca は設定とセッション情報を同じ保存ファイルで管理するため、`copy.conf` で上書きせず `scripts/apply-orca-settings.py` でフォント項目のみ部分更新する。Orca 起動中は更新を拒否するため、終了後に `./install.sh orca` を実行する。

### AWS config

`~/.aws/config` を直接編集した場合、次回の `./install.sh` 実行時に新規セクションが `.config/aws/config.d/90-imported.conf` へ自動取り込みされる。適切なファイル（`10-<org>.conf` 等）へ整理し、`90-imported.conf` を削除する。

### tmux 検証時の安全制約

default の tmux server に対して `-S` / `-L` なしの server-wide kill を実行しない。動作確認は `.config/tmux/test-ai-sidebars-isolated.sh`（専用 socket の使い捨て server）を使い、`scripts/check-tmux-safety.sh --all`（`lint.sh` に含む）を通過させる。

## エラー時の対応

- **保護スキップ（`live-changed` / `conflict` / `untracked-diff`）が出た**: `./install.sh diff <target>` で差分を確認し、実機側を残すなら `./install.sh pull <target>`、リポジトリ側で上書きするなら `--force` を使う。
- **`lint.sh` で `.config 未登録ファイル` が出る**: `copy.conf` にエントリを追加する。部分同期やテスト用ファイルなら `lint.sh` の許可リストを確認する。
- **設定構文エラー**: `./lint.sh` または個別の検査コマンドで確認する。
  - Bash: `shellcheck -x <file>`
  - Fish: `fish --no-execute <file>`
  - JSON (Karabiner / VS Code / Orca): `python3 -m json.tool <file>`
  - TOML (mise / Herdr): `taplo check <file>`
  - plist (LaunchAgent): `plutil -lint <file>`
  - pnpm YAML: `./lint.sh --parity-only` および `pnpm config list --json`
- **変更が実機に反映されない**: リポジトリ編集後に `./install.sh config <group>`（または専用 MODE）を実行したか確認し、`./install.sh diff <target>` と `./install.sh check` で差分と状態を確認する。
