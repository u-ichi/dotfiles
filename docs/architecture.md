# dotfiles アーキテクチャ

このリポジトリの内部構成と設計判断をまとめる。
セットアップ手順は [README](../README.md) を参照。

## ディレクトリ構成

```
.
├── install.sh                                  # 初回セットアップ / 日常更新 / 診断エントリポイント
├── lint.sh                                     # ShellCheck / fish / taplo / json / 整合性チェックと自動テスト
├── copy.conf                                   # コピー定義 (`# @group <name>` と ソース → コピー先の宣言)
├── Herdrfile                                   # Herdr plugin の source / version / commit 固定一覧
├── Edgewisefile                                # Edgewise の GitHub source / commit 固定
├── scripts/
│   ├── apply-orca-settings.py                  #   Orca 設定ファイルの部分更新と `--check` 読み取り検査
│   ├── check-tmux-safety.sh                    #   default tmux server を落とす unsafe command の検出
│   ├── cleanup-local-disk.sh                   #   再生成可能なローカル開発データの整理
│   ├── daily-maintenance.sh                    #   install.sh + cleanup + Slack 要約の日次実行
│   ├── disable-spotlight-indexing.sh           #   Spotlight 索引停止ユーティリティ
│   ├── docker-disk-maintenance.sh              #   Docker Desktop の容量監視と安全側 prune
│   ├── drift-check-alert.sh                    #   `install.sh check --summary` の読み取り専用定期通知
│   ├── test-antigravity-settings.sh            #   Antigravity 設定同期・3-way permissions マージ・読み取り検査の隔離テスト
│   ├── test-backlog.sh                         #   Backlog.md ビルド・managed patch の隔離テスト
│   ├── test-disable-spotlight-indexing.sh      #   Spotlight 停止判定テスト
│   ├── test-drift-check.sh                     #   3-way hash 同期・doctor・hygiene の隔離テスト
│   ├── test-herdr-plugin-sync.sh               #   Herdr plugin 同期の隔離テスト
│   ├── test-maintenance.sh                     #   日次メンテナンス・cleanup の隔離テスト
│   ├── test-mise-phase2.sh                     #   mise 統合・lockfile 監査・PATH 設定の隔離テスト
│   ├── test-orca-settings.py                   #   Orca 設定部分更新・`--check` テスト
│   └── test-spotlight.sh                       #   Spotlight 配布 call site の隔離テスト
├── lib/
│   ├── admin.sh                                #   管理者権限 cask の分離・状態確認・`brew trust` 補助
│   ├── antigravity.sh                          #   Antigravity CLI cask 導入と u-ichi/gemini-config からの設定部分マージ・読み取り検査
│   ├── aws.sh                                  #   AWS config の config.d 組み立てと読み取り検査
│   ├── backlog.sh                              #   Backlog.md の公式 / managed patch ビルド
│   ├── copy.sh                                 #   3-way hash 同期・集中バックアップ・diff / pull / group 同期
│   ├── defaults.sh                             #   macOS defaults / Spotlight 除外の適用と読み取り検査
│   ├── docker.sh                               #   Docker Desktop の自動起動とホスト別のディスク整理の設定・検査
│   ├── doctor.sh                               #   読み取り専用の総合 drift / hygiene 診断 (`check` / `doctor`)
│   ├── edgewise.sh                             #   Edgewise の固定 commit ビルド・自己署名・導入と検査
│   ├── herdr.sh                                #   Herdr 本体確認・設定同期・plugin 同期
│   ├── maintenance.sh                          #   日次メンテナンス / 定期 drift 通知 LaunchAgent の同期
│   ├── mise.sh                                 #   mise グローバルツール・ロックファイルの同期・更新・読み取り監査
│   ├── orca.sh                                 #   HW フォント導入と Orca フォント設定の適用・検査
│   ├── permissions.sh                          #   リポジトリ内スクリプトの実行権限修復
│   ├── playwright.sh                           #   Playwright Chromium binary の導入
│   └── python.sh                               #   Pythonfile を素の python3 から import できる形で同期
├── Brewfile                                    # Homebrew パッケージ (起動基盤・OS 依存 CLI / GUI cask) 定義
├── Npmfile                                     # npm グローバルパッケージ定義 (prefix は ~/.local/share/npm-global)
├── Pythonfile                                  # uv 経由で導入する Python パッケージ定義 (python-pptx 等)
├── Vscodefile                                  # Visual Studio Code 拡張一覧
├── .config/
│   ├── aws/config.d/00-defaults.conf           # AWS config の共通既定セクション
│   ├── bash/bash_profile                       # bash login shell の Homebrew PATH 優先設定
│   ├── fish/                                   # Fish Shell 設定
│   │   ├── config.fish                         #   メイン設定 (PATH, alias)
│   │   ├── fish_plugins                        #   Fisher プラグイン一覧
│   │   ├── completions/                        #   補完定義 (gcloud, gsutil)
│   │   └── functions/                          #   カスタム関数 (claude/codex/ai-panes/sidebar/x-search/fish_greeting 等)
│   ├── ghostty/config                          # Ghostty ターミナル設定
│   ├── git/config                              # Git 設定 (共通、個人情報は config.local に分離)
│   ├── glow/glow.yml                           # Glow (markdown viewer) 設定
│   ├── herdr/                                  # Herdr 設定
│   │   ├── config.toml                         #   Herdr 本体設定
│   │   ├── reflow_clipboard.py                 #   クリップボード折り返し整形スクリプト
│   │   ├── test_reflow_clipboard.py            #   reflow_clipboard.py の自動テスト
│   │   ├── agent-detection/grok.toml           #   Grok の状態判定表
│   │   └── plugins/config/persiyanov.reviewr/config.toml # reviewr 固有設定
│   ├── karabiner/karabiner.json                # Karabiner-Elements キーリマップ
│   ├── launchd/                                # ユーザー LaunchAgent plist テンプレート
│   │   ├── com.u-kt.docker-disk-maintenance.plist
│   │   ├── com.u-kt.dotfiles-daily-maintenance.plist
│   │   └── com.u-kt.dotfiles-drift-check.plist
│   ├── mise/                                   # mise グローバル設定
│   │   ├── global.toml                         #   CLI ツール・言語ランタイム・設定・NODE_PATH 定義
│   │   └── global.lock                         #   グローバルロックファイル (存在時に ~/.config/mise/mise.lock へ同期)
│   ├── npm/npmrc                               # npm 共通設定 (サプライチェーン防御 + 固定グローバル prefix)
│   ├── orca/settings.json                      # Orca ターミナルフォント設定
│   ├── pnpm/config.yaml                        # pnpm 11 設定 (camelCase YAML)
│   ├── ssh/config                              # SSH 設定 (Include のみ、ホスト定義は ~/.ssh/config.local に分離)
│   ├── tmux/                                   # tmux 設定と AI sidebar 補助スクリプト
│   │   ├── tmux.conf                           #   tmux 設定 (prefix: Ctrl+A)
│   │   ├── rename-windows.sh                   #   tmux window 名の自動更新
│   │   ├── ensure-ai-sidebars.sh               #   tmux AI sidebar の作成・幅調整・版同期
│   │   ├── update-ai-display-indexes.sh        #   tmux AI sidebar 用表示番号の再採番
│   │   ├── cleanup-ai-sidebars.sh              #   orphan 化した tmux AI sidebar の削除
│   │   ├── ai-sidebar-click.sh                 #   tmux AI sidebar のクリック解決
│   │   ├── copy-reflow-to-pbcopy.py            #   copy mode 選択範囲の折り返し整形コピー
│   │   └── test-ai-sidebars-isolated.sh        #   専用 socket 上の tmux AI sidebar 隔離テスト
│   ├── vscode/settings.json                    # Visual Studio Code ユーザー設定
│   └── zsh/{zshenv,zprofile}                   # zsh 起動時の Homebrew PATH 優先設定
├── hooks/
│   └── pre-commit                              # Git pre-commit フック (`core.hooksPath=hooks` で直接参照)
└── docs/
    ├── architecture.md                         # 本ドキュメント
    └── hermes-x-search.md                      # Hermes Agent X Search CLI 運用手順
```

## 同期方式

設定ファイルはこのリポジトリからホームディレクトリへ **コピー** する方式（Stow 等は不使用）。
`copy.conf` に `# @group <name>` タグとソース・コピー先のペアを宣言し、`lib/copy.sh` の `sync_files` / `sync_copy_group` が読み込む。

| 対象 | 方式 | 理由 |
|------|------|------|
| 一般的な設定ファイル | 3-way hash 付きコピー (`copy.conf`) | `~/` 配下に実体を置きリポジトリへの symlink 依存をなくしつつ、実機側編集の無断上書きを防ぐ |
| Fish Shell | 個別ファイル単位のコピー | `fisher` 等が自動生成するファイル (`fish_variables`, テーマ系) の repo 混入を防ぐ |
| zsh / bash 起動ファイル | コピー (`copy.conf`) | 非対話 shell や `#!/usr/bin/env bash` でも Homebrew の CLI を優先する |
| pnpm 11 設定 | `.config/pnpm/config.yaml` を `~/Library/Preferences/pnpm/config.yaml` へコピー | pnpm 11 は旧 `rc` (kebab-case) の `minimum-release-age` 等を無視するため camelCase YAML に移行 |
| Visual Studio Code | `.config/vscode/settings.json` をユーザー設定へコピーし、`Vscodefile` の拡張を導入 | Markdown の既定表示や閲覧用拡張を端末間で再現する |
| Fisher プラグイン | `fish_plugins` のみ追跡 + `fisher update` で復元 | プラグイン本体は upstream で管理されるためリスト管理で十分 |
| Herdr plugin | `Herdrfile` の commit 固定一覧 + `herdr plugin install --ref` で同期 | v0.19.0 の tag を解決した commit を渡し tag の移動に追随しない。版不一致時は自動削除・再導入しない |
| reviewr 固有設定 | `copy.conf` から `~/.config/herdr/plugins/config/persiyanov.reviewr/config.toml` へコピー | Herdr 本体設定と plugin 設定を分離する upstream の配置規約に合わせる |
| AWS config | `config.d/` のスニペットを連結して `~/.aws/config` に書き出す | プロファイルごとに分割管理しつつ AWS CLI が読む単一ファイルを提供 |
| Git pre-commit フック | `install.sh` が `git config core.hooksPath hooks` を設定 | `copy.conf` による `.git/hooks/pre-commit` へのコピー漏れを防ぎ、clone 直後のリポジトリでも有効化する |

### 3-way hash 状態と集中バックアップ

`lib/host_additions.py` は [README の部分同期](../README.md#差分診断と部分同期) に挙げた実機の追記を分離する。比較、差分表示、逆同期は管理部分だけを使う。更新時は新しい管理部分に元の追記を戻してから、既存のファイルを退避して入れ替える。

`lib/copy.sh` は前回適用時の SHA-256 を `${DOTFILES_STATE_DIR:-$HOME/.local/state/dotfiles}/applied-hashes.json` に記録し、リポジトリ側・実機側・前回適用値の 3 者を比較して各ファイルを次の 6 状態に分類する。

- `match`: リポジトリ側と実機側が一致
- `repo-changed`: 実機側は前回適用値と一致し、リポジトリ側のみ更新
- `live-changed`: リポジトリ側は前回適用値と一致し、実機側のみ更新
- `conflict`: リポジトリ側と実機側の双方が前回適用値から変化
- `missing-live`: 実機側ファイルが未配置
- `untracked-diff`: 状態記録が未作成でリポジトリ側と実機側が不一致

`DOTFILES_FORCE=1` (`./install.sh --force`) が未指定の場合、`live-changed` / `conflict` / `untracked-diff` は無断上書きせず警告してスキップする。
差分確認は `./install.sh diff [filter]`、実機側変更のリポジトリ取り込みは `./install.sh pull <target>`、リポジトリ側での強制上書きは `--force` を使う。

上書き前のバックアップはコピー先ディレクトリへ `.backup.*` を置かず、`${DOTFILES_STATE_DIR:-$HOME/.local/state/dotfiles}/backups/<YYYYMMDDHHMMSS>/` 配下へ集約する（対象ごとに最新 3 世代を保持）。
これにより `~/` や `~/.local/bin/` に実行可能なバックアップファイルが残留する問題を防ぐ。

### 外部リポジトリとの管理境界

以下の AI エージェント設定は専用リポジトリで管理し、本リポジトリでは扱わない。

- Codex CLI 設定 (`~/.codex/config.toml` / `~/.codex/AGENTS.md` / `~/.codex/hooks/` / `~/.codex/rules/` / `~/.agents/skills/`): 別 repo (`claude.codex`) で管理する。
- Antigravity CLI 設定 (`~/.gemini/antigravity-cli/settings.json`): 設定内容の管理元は別 repo (`https://github.com/u-ichi/gemini-config` の `antigravity/settings.json`) に置く。本リポジトリの `Brewfile` と `lib/antigravity.sh` は `antigravity-cli` cask の導入と、同リポジトリをローカルへ取得・更新して実機設定へ部分マージする同期および読み取り検査を担当する。

## スクリプトの責務

| スクリプト | 役割 |
|-----------|------|
| `install.sh` | 初回セットアップ・日常更新・診断の単一エントリポイント。宣言的な MODE レジストリを持ち、`--force` オプションと各 MODE (`all` / `check` / `doctor` / `diff` / `pull` / `config` / `brew` / `sudo` / `mise` / `antigravity` / `orca` / `edgewise` / `herdr` / `python` / `npm` / `backlog` / `playwright` / `vscode` / `fish` / `karabiner` / `defaults` / `docker` / `maintenance` / `drift-check` / `spotlight`) を実行する。`all` では `git config core.hooksPath hooks` の設定、Brewfile 適用、設定ファイルコピー、`mise` グローバルツール同期、VS Code 拡張、Karabiner、Git ローカル設定、AWS 設定、Claude Code / Grok Build / Herdr / mkcert ローカル CA 状態確認 / npm / Playwright / Backlog.md / Python tools / Fisher / macOS defaults / Spotlight 除外 / Docker 設定を順に同期する |
| `lib/copy.sh` | `copy.conf` の `@group` 解析、3-way hash 状態管理 (`applied-hashes.json`)、集中バックアップ、`sync_files` / `sync_copy_group` / `check_copy_files` / `diff_copy_files` / `pull_copy_target` を提供する |
| `lib/mise.sh` | `.config/mise/global.toml`・`.config/mise/global.lock` の同期 (`sync_mise_lock`)、グローバルツール導入 (`ensure_mise_tools`)、ロックファイル更新 (`upgrade_mise_tools [--write-lock]`)、読み取り専用監査 (`check_mise_audit`) を提供する |
| `lib/doctor.sh` | `run_dotfiles_check [--summary]` を提供し、`copy.conf` / Karabiner / 部分同期 5 種 (`orca` / `antigravity` / `docker` / `aws` / `defaults`・Spotlight) / `core.hooksPath` / `pnpm config list --json` / Homebrew (`brew bundle check`・`cleanup` dry-run・admin cask・`brew trust`) / `mise` (ロックファイル同期・`mise lock --global --check`・`mise ls --global --missing`) / `which -a` コマンド競合・`codex` quarantine / LaunchAgent plist 整合性 / `~/.local/bin` 衛生状態を読み取り専用で一括診断する |
| `lib/permissions.sh` | `install.sh` / `lint.sh` / `lib/*.sh` / `scripts/*.sh` / `.config/tmux/*.{sh,py}` / `hooks/pre-commit` の実行権限を修復する |
| `lib/backlog.sh` | Backlog.md の公式 `origin` を確認し、通常は `origin/main` を取得してビルドする。managed manifest がある場合は指定した base commit を一時展開し、管理済み patch を順番に適用してビルドする |
| `lib/antigravity.sh` | `Brewfile` から `antigravity-cli` cask を導入し、`u-ichi/gemini-config` (`antigravity/settings.json`) を `~/.local/share/dotfiles/gemini-config` へ同期したうえで `~/.gemini/antigravity-cli/settings.json` へ部分マージ（3-way 権限集合差分と読み戻し検証付き）および読み取り専用検査を行う |
| `lib/herdr.sh` | Herdr 本体の存在確認、Herdrfile の plugin 同期、Herdr 専用 mode の設定コピーを行う。版不一致は非破壊の警告として扱い、`all` では後続の dotfiles 同期を継続する |
| `lib/edgewise.sh` | `Edgewisefile` の commit を `~/.local/share/dotfiles/edgewise` に取得してビルドし、ログインキーチェーンの自己署名証明書 `dotfiles Edgewise Local Signing`（無ければ作成）で署名し直して `/Applications/Edgewise.app` と入れ替える。署名の要件が bundle ID と証明書で決まるため、更新しても「入力監視」と「アクセシビリティ」の許可が残る。`check_edgewise` は記録した commit と署名を読み取り専用で検査する |
| `scripts/docker-disk-maintenance.sh` | Docker Desktop の `Docker.raw` とホスト空き容量を確認し、古い build cache と未使用 image / stopped container / unused network と、どのコンテナにも付いていない無名の volume を削除し、空いた分を `fstrim` で macOS に返す。名前付きの volume は削除しない。`docker` コマンドがないときや Docker daemon が応答しないときは `prune` をスキップして正常終了する |
| `scripts/cleanup-local-disk.sh` | Codex Crashpad dump、crude-morning-report の SQLite backup、aws-cliniconnect-terraform の `.terraform` cache、Homebrew cache を整理する。`WORKSPACE_ROOT` は既定で `$HOME/agent`（`--workspace-root` または `DOTFILES_CLEANUP_WORKSPACE_ROOT` / `DOTFILES_WORKSPACE_ROOT` で上書き可能、`""` と `/` は拒否）とし、存在しないプロジェクトディレクトリはエラーにせずスキップする。既定は dry-run、日次メンテナンスでは `--apply` で実行する |
| `scripts/daily-maintenance.sh` | dotfiles worktree が clean の場合に `git pull --ff-only` と `./install.sh` を実行し、その後 `cleanup-local-disk.sh --apply`、Codex 要約、Slack 投稿を行う |
| `scripts/drift-check-alert.sh` | `./install.sh check --summary` を読み取り専用で実行し、差分なしなら無出力で終了する。差分や警告があり `~/.config/dotfiles-maintenance/env` に `SLACK_WEBHOOK_URL` がある場合のみ要約を Slack へ通知する |
| `lint.sh` | ShellCheck (Bash) / `fish --no-execute` / tmux 隔離テスト / `scripts/test-spotlight.sh` / `scripts/test-disable-spotlight-indexing.sh` / `scripts/test-backlog.sh` / `scripts/test-herdr-plugin-sync.sh` / `scripts/test-maintenance.sh` / `scripts/test-drift-check.sh` / `scripts/test-mise-phase2.sh` / `scripts/test-antigravity-settings.sh` / `scripts/test-orca-settings.py` / `.config/herdr/test_reflow_clipboard.py` / `scripts/check-tmux-safety.sh` / taplo (TOML) / `python3 -m json.tool` (JSON) / `plutil -lint` / `copy.conf`・`.config/`・`Brewfile`・MODE レジストリの整合性検査を実行する |
| `.config/tmux/rename-windows.sh` | tmux window 名を active な通常 pane のプロセス名から更新する。AI sidebar pane が active の場合は最初の通常 pane を基準にする |
| `.config/tmux/ensure-ai-sidebars.sh` | 各 tmux window に AI pane 一覧 sidebar が無ければ作成し（既定幅 32 cells）、重複 sidebar の削除、既存 sidebar の幅リサイズ、`@ai_sidebar_version` 不一致時の再起動を行う |
| `.config/tmux/update-ai-display-indexes.sh` | tmux pane の増減後に AI sidebar 用の表示番号 (`@ai_display_index`) だけを再採番する。sidebar の作成や layout 変更は行わない |
| `.config/tmux/cleanup-ai-sidebars.sh` | 通常 pane が残っていない window の orphan sidebar を閉じる |
| `.config/tmux/ai-sidebar-click.sh` | AI sidebar のクリック行から対象 pane を解決して移動する。`AI_SIDEBAR_CLICK_DRY_RUN=1` では対象 pane の出力だけ行う |
| `.config/tmux/test-ai-sidebars-isolated.sh` | 専用 socket の disposable tmux server だけを使い、sidebar 既定有効化と新規 window hook を検証する |
| `scripts/check-tmux-safety.sh` | server-wide kill が `-S` / `-L` なしで記述されていないかを検出する。`lint.sh` と pre-commit hook から実行する |

`install.sh` は冪等。何度実行しても安全。

## Antigravity CLI

`Brewfile` が `antigravity-cli` cask を管理し、`lib/antigravity.sh` が cask 導入と設定ファイルの部分同期・読み取り検査を担当する。
`./install.sh antigravity` は対象 cask を `brew bundle --no-upgrade` で導入し、続けて `sync_antigravity_settings` を実行する。
引数なしの `./install.sh` は Homebrew 全体の適用の中で `antigravity-cli` を導入・更新し、`sync_antigravity_settings --allow-skip || true` で設定を同期する（オフラインや認証失敗時はキャッシュ済みチェックアウトがあれば適用し、取得できない場合は警告のみで後続処理を継続する）。

設定内容の管理元は外部リポジトリ `https://github.com/u-ichi/gemini-config` の `antigravity/settings.json` とし、`sync_gemini_config_repo` が `${DOTFILES_GEMINI_CONFIG_DIR:-$HOME/.local/share/dotfiles/gemini-config}` へ shallow clone（失敗時は `gh repo clone` へフォールバック）またはクリーンな作業ツリーに対する `git pull --ff-only` で更新する。ローカルチェックアウトに未コミット変更がある場合は上書きせず警告を出して既存のチェックアウトを使う。

`sync_antigravity_settings` は `~/.gemini/antigravity-cli/settings.json` へ Python3 で原子的（`tempfile` + `os.replace`）に部分マージし、認証情報や他の管理外キーおよび TUI から追加したカスタム権限ルールを保持する。

- スカラ設定（`useG1Credits` / `enableTelemetry` / `enableTerminalSandbox` / `toolPermission` / `agentMode` 等）: 管理値へ更新し、管理外キーは変更しない。
- `permissions.{allow,ask,deny}` の 3-way 集合差分マージ: `read_file(~/...)` と `write_file(~/...)` の先頭 `~/` を `$HOME/` へ展開したうえで、前回適用時の管理ルール一覧を `${DOTFILES_STATE_DIR:-$HOME/.local/state/dotfiles}/antigravity-managed.json` に記録する。次回以降は `前回管理集合 - 今回管理集合` だけを廃止済みルールとして実機から除去し、TUI で追加された管理外ルールを保持する。状態ファイル未作成の初回移行時に限り、`ask` が `command(regex:rm .*-[a-zA-Z]*r.*)` を含み `command(rm)` を含まない場合は旧 `command(rm)` を廃止対象として除去する。
- 書き込み後に実機ファイルを読み戻し、管理スカラ値と必須権限ルールの存在および廃止済みルールの非存在を検証する。
- `check_antigravity_settings` は `git pull` やファイル変更を一切行わない読み取り専用検査であり、`install.sh check` / `doctor` から実行される（`DOTFILES_CHECK_SKIP_ANTIGRAVITY=1` またはソース・配置先が読み取れない場合はスキップ扱い）。

Google アカウントへのログインは手動で行い、スクリプトでは実行しない。
導入とログインの操作は [README](../README.md#antigravity-cli) を参照。

## PATH 管理

macOS では標準の `/bin/bash` が古い Bash 3.2 のため、`#!/usr/bin/env bash` のスクリプトが
Bash 4 以降の構文に依存していると失敗する。dotfiles では `brew 'bash'` を管理対象にし、
Fish は `.config/fish/config.fish`、zsh は `.config/zsh/zshenv` と `.config/zsh/zprofile`、bash login shell は
`.config/bash/bash_profile` で次の順序に PATH を揃える。

1. `~/.local/share/mise/shims` (`mise` 管理の CLI ツール・言語ランタイム、および `.node-version` / `.nvmrc` / `.terraform-version` 切替)
2. `~/.local/share/npm-global/bin` (`Npmfile` で導入したグローバル CLI)
3. `/opt/homebrew/bin`（zsh / bash では `/opt/homebrew/sbin` を含む。Homebrew の起動基盤・OS 依存 CLI）
4. Fish では続けて `~/.local/bin`

同じ起動ファイルで `NODE_PATH="$HOME/.local/share/npm-global/lib/node_modules"` もエクスポートし、
`Npmfile` で導入した Node.js パッケージ (`exceljs` / `pptxgenjs` / `playwright` / `@colbymchenry/codegraph` 等) が
`mise` による Node.js 版切替を跨いで常に解決できるようにする。

`.zshenv` は非対話 zsh でも読まれるため、出力や重い処理は置かず PATH と `NODE_PATH` の整備だけに限定する。
login zsh では macOS の `/etc/zprofile` が `.zshenv` の後に PATH を組み直すため、`.zprofile` でも
同じ PATH 優先設定を適用する。

## 補助モジュールと MODE 引数

`install.sh` は `lib/<name>.sh` を source して関数を組み立て、第 1 引数の MODE
で個別実行を切り替える。MODE 未指定 (= `all`) ではメインフローが同期モジュールを順に呼ぶ。
`--force` を渡すと `DOTFILES_FORCE=1` が有効になり、`live-changed` / `conflict` / `untracked-diff` の設定ファイルもリポジトリ側で上書きする。

MODE を追加・変更する場合、認証情報や手動ログインなど repo 管理外の state を除き、
その MODE が導入・同期する実体は必ず `all` フローにも含める。`all` から外す必要がある
処理は、破壊的・対話必須・停止中・読み取り専用診断などの理由をこの節に明記し、MODE 表にも例外として
記録する。専用 MODE だけで導入でき、引数無し `./install.sh` では導入されない実装は禁止。

| MODE | 内容 | `all` との関係 |
|------|------|----------------|
| (none / `all`) | 全同期モジュールを順に走らせる。`core.hooksPath=hooks` の設定を含む | 基準フロー |
| `check` / `doctor` | `run_dotfiles_check [--summary]` で設定差分・部分同期・Homebrew・LaunchAgent・`~/.local/bin` を読み取り専用で診断 | 例外（読み取り専用診断） |
| `diff` | `diff_copy_files [filter]` で `copy.conf` 対象の差分を `diff -u` 表示 | 例外（読み取り専用確認） |
| `pull` | `pull_copy_target <target>` で実機側の変更をリポジトリへ逆同期し `applied-hashes.json` を更新 | 例外（明示逆同期） |
| `config` | `sync_copy_group <group>` で `copy.conf` の `# @group <name>` 単位を同期（引数省略時はグループ一覧表示） | `all` の `sync_files` に全グループを含む |
| `brew` | `Brewfile` 登録済みの指定 formula / cask だけを `tap`・`brew trust` 付きで `--no-upgrade` 導入 | `all` の `sync_homebrew` に全体を含む |
| `sudo` | 管理者権限が要る cask を導入・更新する。`mkcert` があれば `mkcert -install` を実行する | 非対話環境では `SUDO_ASKPASS` が必要。管理者権限が要る `./install.sh brew <cask> --force` も同様 |
| `mise` | `ensure_mise_tools` で `.config/mise/global.toml` と `.config/mise/global.lock` を同期し `mise install [--locked]`・`mise reshim` を実行。`--upgrade` 指定時は `upgrade_mise_tools` で `mise lock --global --bump` → `mise install --locked` → `mise reshim` を実行（`--write-lock` で `.config/mise/global.lock` へ書き戻し可能） | `all` に `ensure_mise_tools` を含む（`--upgrade` は明示更新のみ） |
| `antigravity` | `Brewfile` の `antigravity-cli` cask を `brew bundle --no-upgrade` で導入し、`u-ichi/gemini-config` (`antigravity/settings.json`) から `~/.gemini/antigravity-cli/settings.json` へ設定を部分マージ | `all` の `sync_homebrew` と `sync_antigravity_settings --allow-skip` に含む |
| `herdr` | Herdr 本体確認、Herdr 設定ファイルコピー、`Herdrfile` の plugin 同期。同期失敗は専用 mode の終了 code へ反映 | `all` に含む |
| `edgewise` | `install_edgewise` で `Edgewisefile` の commit から Edgewise をビルド・署名し、起動中の同じアプリを終了して入れ替える。導入した commit を `edgewise.sha` に記録する | 例外（XENEON EDGE を接続した Mac だけで明示導入） |
| `python` | `ensure_python_tools` (`Pythonfile` を `~/.local/share/dotfiles/python-site/<X.Y>` へ `uv pip install --target` し、user site の `.pth` で `mise` 管理の `python3` に載せる。python の minor 更新は state 比較で検出して入れ直す) | `all` に含む |
| `npm` | `update_npm_globals` (`Npmfile` を `.config/npm/npmrc` の固定 `prefix` (`~/.local/share/npm-global`) へ導入) | `all` に含む |
| `orca` | `Brewfile` の `font-moralerspace-hw` だけを導入し、`.config/orca/settings.json` を終了中のローカル Orca に適用 | `all` に含む（起動中はスキップ継続） |
| `backlog` | `ensure_backlog_head` (Backlog.md の main HEAD または managed patch を Bun でビルドし、`~/.local/bin/backlog` へ配置) | `all` に含む |
| `playwright` | `update_npm_globals` (`Npmfile`) の後に `ensure_playwright_chromium` で Codex headless browser 検証用 Chromium binary を導入 | `all` に含む |
| `vscode` | `sync_copy_group vscode` でユーザー設定をコピーし、`Vscodefile` の拡張を導入 | `all` に含む |
| `fish` | Fish 設定ファイルをコピーし、Fisher を導入または `fisher update` で `fish_plugins` を復元 | `all` に含む |
| `karabiner` | `.config/karabiner` を `~/.config/karabiner` へコピーし、差分があれば Karabiner の console user server（v17+ / 旧版両対応）を再起動 | `all` に含む |
| `defaults` | `lib/defaults.sh` の macOS `defaults` と `com.apple.symbolichotkeys`（ID 30/31）を冪等適用し、変更時は `activateSettings -u` で即時反映 | `all` に含む |
| `docker` | Docker Desktop AutoStart を有効化し、`~/.local/bin/docker-disk-maintenance` をコピーする。`~/agent/projects/agent-host/references/hosts.tsv` で `hostname -s` に一致する行が `agents=yes` なら LaunchAgent の登録を解除し、plist を削除する。実行ホストでは agent-host1 の Hermes の cron が毎日 10:20 に `--force` で起動する。それ以外の Mac では `hosts.tsv` がない場合も LaunchAgent を登録する。`check` は実行ホストに plist が残っていれば差分を報告する | `all` に含む |
| `maintenance` | `dotfiles-daily-maintenance` / `dotfiles-cleanup-local-disk` の配置、`~/.config/dotfiles-maintenance/env` テンプレート作成、日次 LaunchAgent 登録 | 例外（日次自動更新を停止中のため明示登録のみ） |
| `drift-check` | `scripts/drift-check-alert.sh` と `com.u-kt.dotfiles-drift-check.plist` を配置し、読み取り専用の定期 drift 通知 LaunchAgent を登録 | 例外（定期通知の有効化は明示選択） |
| `spotlight` | (1) `scripts/disable-spotlight-indexing.sh` を `$HOME/.local/bin/disable-spotlight-indexing` へコピー（索引停止の `apply` は配布のみで暗黙実行しない）(2) Google Drive 内の `Obsidian/u1memo` を検出し、`.git` / `.obsidian` / `Daily/attachments` に `.metadata_never_index` を冪等配置 | `all` に含む |

### Backlog.md の managed patch

通常の `backlog` mode は、公式 `origin` の `main` を source clone に取得し、その作業ツリーを `origin/main` へ揃えてから Bun でビルドする。managed patch を使う場合は、既定の `$HOME/.config/backlog-md/managed/manifest.json`（test では `BACKLOG_MD_PATCH_DIR` で変更可能）に次の形式を置く。

```json
{
  "base_commit": "05fbbdd39a8d009e0d8b40a1e7f241c2c8407c0f",
  "patches": ["backlog-local.patch"]
}
```

`base_commit` は 40 桁の Git commit、`patches` は managed directory からの相対 patch file 名である。manifest がある時は、その commit を `git archive` で一時 build directory へ展開し、patch を配列の順番で適用してから既存の Bun build と原子的な binary 配置を行う。source clone は hard reset しないため、source clone にある未 commit の変更を消さない。`origin` は公式 Backlog.md repository のまま保つ。

installed marker には base commit、recipe、manifest の digest、patch 内容の digest を記録する。manifest または patch が変わると再ビルドし、patch の不足・適用失敗・build 失敗・成果物検証失敗時は利用可能な既存 binary を保持して警告を表示する。この場合は成功扱いの marker を書かず、patch を省略して公式版へ切り替えない。

managed patch を使用している間は manifest の `base_commit` に対応する版へ固定される。現在の managed base は `05fbbdd39a8d009e0d8b40a1e7f241c2c8407c0f` であり、上流の `main` が進んでも自動でその版を置き換えない。manifest がない場合は、従来の `origin/main` 取得・reset・build 経路を使う。

各モジュールは個別失敗が他に波及しないよう、`lib/<name>.sh` 内で必要なツールの有無
(`command -v`) を先頭で確認する。`Brewfile` にはシェル起動基盤・OS 依存 CLI・C ライブラリ・`mise` 本体と GUI cask を残し、
開発系 CLI ツールと言語ランタイムは `.config/mise/global.toml` に集約する。
`Npmfile`・`Pythonfile` は各処理が読み込む形式で行ごとに列挙する。

### `mise` グローバルツール管理とロックファイル

mise の設定は `.config/mise/global.toml` (コピー先 `~/.config/mise/config.toml`) に置く。
repo 側を `config.toml` の名前にすると、checkout や worktree の中で開いた shell で mise が
それを project 設定として検出し「is not trusted」警告を出すため、repo 側だけ名前を変えている。

- `[settings]`: `idiomatic_version_file_enable_tools = ["node", "terraform"]` でプロジェクトの
  `.node-version` / `.nvmrc` / `.terraform-version` を有効にし、`not_found_auto_install = false` で
  未導入版の自動ダウンロードを止める。`lockfile = true` と `lockfile_platforms = ["macos-arm64"]` で
  グローバルロックファイル (`~/.config/mise/mise.lock`) を有効化する。
- `[env]`: `NODE_PATH = "{{env.HOME}}/.local/share/npm-global/lib/node_modules"` を設定し、
  非対話 shell の shim 経由実行でも `Npmfile` のパッケージを解決できるようにする。
- `[tools]`: `node = ["26", "24.19.0", "22"]`（プロジェクト外は配列先頭の `26`、プロジェクトの
  `.node-version` / `.nvmrc` に応じて `24.19.0` や `22` へ自動切替）、`python = "3.14"`、
  `java = "temurin-21"`（`gradle` / `kotlin` 用。shim 経由で `JAVA_HOME` を自動注入）、
  `terraform`、`tflint`、`uv`、`bun`、`pnpm`、`rust`、`zig = "0.15.2"`、`awscli` (`aqua:aws/aws-cli`, `symlink_bins = true`)、
  `aws-sam-cli` (`pypi:`)、`gws` (`github:googleworkspace/cli`)、`cass` (`github:Dicklesworthstone/coding_agent_session_search`) 等の
  開発・インフラ CLI を宣言する。
- ロックファイル同期: リポジトリに `.config/mise/global.lock` がある場合、`lib/mise.sh` の
  `sync_mise_lock` が 3-way ハッシュ保護付きで `~/.config/mise/mise.lock` へコピーし、
  `ensure_mise_tools` が `mise install --locked` → `mise reshim` を実行する（未配置時のみ `mise install`）。
  版を上げる時は `./install.sh mise --upgrade` で `mise lock --global --bump` → `mise install --locked` → `mise reshim` を実行し、
  更新された `mise.lock` を `.config/mise/global.lock` へ反映する（`--write-lock` または案内された `cp` コマンド）。
- 読み取り監査: `lib/doctor.sh` から呼ばれる `check_mise_audit` が、ロックファイル同期状態、
  `mise lock --global --check`、`mise ls --global --missing --no-header` をオフラインで検査する。

`Npmfile` のグローバルパッケージは `.config/npm/npmrc` の `prefix=${HOME}/.local/share/npm-global` に
固定配置する。これにより Node.js の版を `mise` で切り替えても `playwright` CLI や `exceljs` / `pptxgenjs` /
`@colbymchenry/codegraph` が Node のインストールディレクトリごとに分断されず、常に同じ場所から解決できる。

`Pythonfile` の導入先は専用 venv ではなく、`~/.local/share/dotfiles/python-site/<X.Y>`
(dotfiles 専用 dir) で、これを `command -v python3` が指す `mise` 管理の `python = "3.14"` の user site へ置く
`dotfiles-python-tools.pth` で sys.path に載せる。`mise` で Python 系列を固定し shims を PATH 先頭に置くことで、
Homebrew の formula の推移依存による意図しない Python 昇格と ABI 破壊を遮断する。
venv に隔離すると、venv を知らない呼び出し側 (別プロジェクトの agent 等) が `python3 -c "import docx"` で
「ライブラリの無い環境」と判断して自作に走るため、素の python3 から見える形にする。
`mise` の python site-packages 本体には書き込まないためランタイム本体は壊れない。

python の minor が上がると拡張モジュール (lxml / pillow / PyMuPDF) は ABI 不一致で
import できなくなる。`ensure_python_tools` は導入先と series を
`~/.local/share/dotfiles/python-site/state` に記録し、次回実行時に python の series が
変わっていれば「旧 series の dir と旧 .pth を削除 → 新 series へ導入」を自動で行う
(削除対象は dotfiles が作った path のみ)。よって `.config/mise/global.toml` で python の系列を上げた後も、
その後の `./install.sh` が自動で追随する。

Herdr plugin の固定一覧は `Herdrfile` に `plugin_id|GitHub source|manifest version|requested ref`
形式で記録する。reviewr は upstream の `v0.19.0` tag を
`659df1d8d41c0f1092c16e77e776fc6e4637677e` に解決しており、同期時はこの commit SHA を
`herdr plugin install --ref` へ渡す。インストール済み plugin の version、source、requested ref、
resolved commit が一致しない場合は差異を表示するだけで、自動 uninstall / reinstall は行わない。
公式 installer の配置先 `~/.local/bin` は同一 install process の PATH にも反映し、新規導入直後の
plugin 同期が shell 再起動なしで公式配置先の Herdr を使えるようにする。
専用 `herdr` mode は非0で終了し、通常の `all` は警告後に他の同期を継続する。

## Orca のフォント設定

`Brewfile` が HW フォントの導入を管理し、`.config/orca/settings.json` が
`terminalFontFamily` と `terminalFontSize` を管理する。`./install.sh orca` で導入・設定を適用する。
通常の `./install.sh` でも、Brewfile の適用後に Orca の設定を同期する。
Orca が起動中で変更が必要な場合、または初回起動前なら、通常の `./install.sh` では未適用を表示して継続する。
専用 MODE では未適用を失敗として返す。Orca の初回起動を済ませ、終了してから
`./install.sh orca` を実行する。

Orca は設定とセッション情報を同じ保存ファイルで管理するため、`copy.conf` でそのファイルを
上書きしない。`scripts/apply-orca-settings.py` が終了状態と選択中のプロファイルを確認し、
保存ファイルの `settings.terminalFontFamily` と `settings.terminalFontSize` だけを更新して読み戻す。
ほかの設定とセッション情報を保持する。同じ値ならファイルを書き直さない。
保存済みの値が管理ファイルと一致する場合は、起動中でも適用済みとして正常終了する。
`--check` オプションでは Orca の起動中を含めて読み取り専用で一致状態だけを検査できる。
保存先は `~/Library/Application Support/orca` 以下で、Orca CLI と同じ
`ORCA_USER_DATA_PATH` による配置先指定にも対応する。
認証情報や設定全体はログにもリポジトリにも保存しない。

Moralerspace 通常版の半角・全角幅は 3:5、HW 版は 1:2。
HW 版は Orca の変換中の文字幅と確定後の 2 マス幅を揃えるために使う。
20 px では半角幅が 10.5 px となり丸めの差が残るため、実機で確認した 21 px を使う。
元の通常版フォントは残し、Ghostty や IDE のフォント設定は変更しない。
`scripts/test-orca-settings.py` でほかの設定の保持・再実行・起動中の更新拒否・`--check` 挙動を検査し、`lint.sh` からも実行する。

参照: [Moralerspace のバリエーション](https://github.com/yuru7/moralerspace#バリエーション)、
[Orca の保存先の選択](https://github.com/stablyai/orca/blob/04aa03ad620206ec13b00d5204f14ea579b1b7b9/src/cli/handlers/agent-hooks.ts)。

## tmux AI pane navigation

tmux の AI pane 移動は popup と sidebar の 2 系統を持つ。

| UI | 起動 | 役割 |
|----|------|------|
| popup | `prefix+g` | `fish -c ai-panes` を開き、fzf で現在 session の AI / shell pane を選んで移動する |
| sidebar | `prefix+G` | 各 window 左端に AI pane 一覧を表示する sidebar を作成する |

sidebar は責務を 5 ファイルに分ける。

| ファイル | 責務 |
|----------|------|
| `.config/tmux/ensure-ai-sidebars.sh` | sidebar pane の作成・重複削除・幅調整・版不一致時の再起動 |
| `.config/tmux/update-ai-display-indexes.sh` | 通常 pane の表示番号 (`@ai_display_index`) 付与と再採番 |
| `.config/tmux/cleanup-ai-sidebars.sh` | orphan sidebar の削除 |
| `.config/fish/functions/ai-panes-sidebar.fish` | pane 一覧の表示、状態検出、状態遷移時刻、表示行ごとの click target (`@ai_click_target_N`) 更新 |
| `.config/tmux/ai-sidebar-click.sh` | クリックされた表示行を `%pane_id` に解決し、対象 window / pane へ移動 |

sidebar の既定幅は 32 cells とする。`ensure-ai-sidebars.sh [width]` は不足分の sidebar を作成し、重複 sidebar があれば閉じたうえで、既存 sidebar の幅が指定幅と異なる場合は `tmux resize-pane -x <width>` でリサイズする。あわせて `@ai_sidebar_version` が `ai-panes-sidebar.fish` の `state_version` と食い違う場合は `respawn-pane -k` で再起動する。`@ai_sidebars_enabled` は既定で有効化し、tmux client attach 時と新規 window 作成時に hook から不足分の sidebar を作成する。`prefix+G` は既存 window への再同期用として `ensure-ai-sidebars.sh` を実行する。

状態表示は `working` / `waiting` / `idle` の 3 種類に正規化する。Codex の
`Working (` / `Waiting for background terminal` / `background terminal running`、および
AI CLI の `monitor still running` / status line 上の `1 monitor` は `working`、
承認 prompt やユーザーへの明示的な確認文言は `waiting` として扱い、sidebar では `?` で表示する。
過去の Codex session log で確認した `Press enter to confirm or esc to cancel`、
`Would you like to run the following command?` + Yes/No メニュー、`実行してよいですか`、
`承認してください` などを検出対象にする。表示時刻は sidebar 起動時刻や
window 切替時刻ではなく、状態が変化した時刻を示す。状態と遷移時刻は対象 pane の
`@ai_state` / `@ai_state_since` option に保持し、`@ai_state_version` で古い形式の値を無効化する。
Codex の native goal または `Pursuing goal` が active な pane では、1 turn が終わって
prompt が戻っただけの `working` → `idle` 遷移では完了通知を鳴らさない。
sidebar 起動時点で過去の遷移時刻を復元できない pane は `--:--` と表示する。
sidebar 起動後に新規出現した pane は検出時刻を初期時刻として使い、以後の状態変化で現在時刻を入れる。
Codex 起動直後の `project | Context ... used` title は status line 由来なので、pane border では
`@ai_base_title` に保存した短い起動ディレクトリ名を表示する。Codex title watcher は
active native goal がある場合は `~/.codex/goals_1.sqlite` の objective を優先し、なければ
`state_5.sqlite` の thread title を `@ai_base_title` に入れる。タスク名 title になった後は
`#{pane_title}` をそのまま表示する。
Codex の session log に最新 `update_plan` がある場合、sidebar は active Codex pane の下に
`explanation` 由来の上位目標行、Task 一覧、active Task 配下の SubTask 行を表示する。
native goal が active で `explanation` に `Goal:` 行がない場合は、
`~/.codex/goals_1.sqlite` の objective を上位目標行として補完する。
Task 行は `完了数/総数 Task 名` を含むツリーの親行として出し、active Task には `>`、
完了 Task には `✓`、未着手 Task には `-` を付ける。sidebar 上では `Task:` / `SubTask:`
prefix を消し、上位目標行は `Goal:` ラベルを付けず sidebar 幅に合わせて短縮表示する。
pane 表示名と上位目標行が同じ場合は、色付きの上位目標行を詳細ブロックのヘッダとして残し、
plan / task tree 側の重複行だけを省いて同じ文言の二重表示を避ける。
Goal がない plan では
Task 一覧から表示する。
active Claude pane の場合も同じ枠で sidebar に TaskList ツリーを出す。Claude Code 本体の
SessionStart hook (claude-code-base-repository の
`home/scripts/claude/sidepane-session-start.sh`) が tmux pane option
(`@ai_claude_session_id` / `@ai_claude_cwd` / `@ai_claude_started_at`) を直接書き、sidebar は
これらから `~/.claude/projects/<encoded-cwd>/<session_id>.jsonl` を決定論的に組み立てて読む。
encoded-cwd は cwd の英数字とハイフン以外を `-` に置換した形式 (`/`, `@`, `.`, space すべて `-`)。
`TaskCreate` / `TaskUpdate` tool event を順次再生して最新タスク状態を復元する。最初の
`TaskCreate` の `metadata.goal` を上位目標行に、`metadata.parentTaskId` で親子関係を
組み立て、`status` (pending/in_progress/completed) を `-` / `>` / `✓` マーカーに割り当てる。
`status=deleted` のタスクは出さない。Codex plan と同じく Task 行は `完了子数/総数 subject` で出し、
親なしタスク (parentTaskId なし) を親行、それ以外を子行 (2 スペースインデント) として描画する。

旧版 (〜2026-05-16) は `claude.fish` が watcher process を spawn して `mtime + cwd`
ヒューリスティックで jsonl を探索していたが、同 cwd 複数セッションでの誤マッチや
PID=1 reparent 後の orphan watcher による pane option 上書き race が頻発したため廃止。
SessionStart hook 経路に置き換え、`@ai_claude_session_file` (path) と
`@ai_claude_watcher_pids` (PID リスト) は撤廃した。Codex 側はまだ SessionStart hook を
登録していないため、`__ai_pane_title_sync codex-watch` 経由の watcher 経路を維持する。
`@ai_display_index` は `after-split-window` / `after-kill-pane` hook で再採番する。通常 pane が
全て閉じられて sidebar だけが残った window は `after-kill-pane` hook で
`cleanup-ai-sidebars.sh` が sidebar を閉じる。sidebar 作成は hook からは行わず、layout 変更は
orphan cleanup に限定する。
表示順は `working` → `waiting` → `idle` を第一キーにする。`working` / `waiting` では状態遷移時刻の
新しいものを上、古いものを下に出す。`idle` では LLM console (`pane_current_command` /
Codex の `Context ... used` title が codex / claude 系) を通常 shell pane
より先に出し、その中で状態遷移時刻の新しいものを上に出す。LLM console は neutral navy の背景色、
通常 shell pane は gray foreground で区別する。

クリック target は window index / pane index ではなく `%pane_id` を基準とする。pane index は
sidebar の追加・削除で変化しやすいため、表示行と移動先の対応には使わない。
sidebar 側は `@ai_click_target_N` と合わせて表示行テキスト (`@ai_click_line_N`) も保持する。
クリック解決では表示行テキストの一致を優先し、座標 fallback では `#{mouse_y}` を pane 内
0 始まりの行番号として扱う。
sidebar / popup の `tmux list-panes` parse は tab 区切りにする。Codex の pane title には
`project | Context ... used` のように `|` が入るため、`|` 区切りにすると field がずれて
LLM console が通常 shell 扱いになる。
tmux の `pane-scrollbars` は copy/view mode で右端に 1 カラムの scrollbar を出し、折り返し位置を
変えるため無効化する。

通常入力や window 切替で focus が飛ぶのを避けるため、sidebar 作成は `client-attached` /
`after-new-window` / `prefix+G` に限定する。`pane-focus-in` / `after-select-window` などの hook から
sidebar 作成や layout 変更は行わない。

tmux 設定や sidebar 挙動の検証では、default server に対して server-wide kill を実行しない。
動作検証は `.config/tmux/test-ai-sidebars-isolated.sh` を使い、専用 socket の disposable server
だけを作成・破棄する。
server-wide kill を使う検証は同一 command に `-S <socket>` または `-L <name>` がある場合だけ許可する。
`-f` は設定ファイル指定であり server 隔離ではないため、安全条件に含めない。

## 個人情報・マシン依存設定の分離

リポジトリには共通設定のみを置き、個人情報やマシン依存の設定は管理外のファイルに分離する。

| 種別 | 管理外ファイル | 生成方法 |
|------|--------------|---------|
| Git のユーザー名・メール | `~/.config/git/config.local` | `install.sh` 初回実行時に対話入力 |
| SSH ホスト定義 | `~/.ssh/config.local` | 手動作成。`.config/ssh/config` から `Include` で読み込み |
| Claude / Codex CLI worktree | `.claude/worktrees/`, `.codex/worktrees/` | 各 fish function の対話セレクタから作成 |
| Fisher テーマ系生成物 | `.config/fish/functions/.bobthefish_*.fish` 等 | `.gitignore` で除外 |

## よくある落とし穴

- **Google Drive 同期で実行権限が落ちる**: `install.sh` 冒頭で `lib/permissions.sh` が `chmod 755` / `+x` を再付与する。手動で実行する前にエラーが出たら `bash` 経由で起動するか権限を再付与する
- **Fisher プラグインの自動生成ファイルが repo に混入**: Fish の `functions/` を丸ごと管理すると bobthefish 等のテーマファイルが repo に書き込まれる。これを防ぐため個別ファイル単位でコピーしている（`copy.conf` 参照）
- **live tmux の sidebar 再作成で focus が動く**: sidebar pane の kill / recreate は通常 pane が active でも active pane を変える場合がある。live 検証では dry-run / 読み取りを優先し、再作成が必要な場合は現在 pane を記録して復元する

## macOS 固有の設定ファイルパス

一部ツールは macOS で XDG (`~/.config/`) ではなく `~/Library/` 以下を既定の設定ファイル置き場にしている。
リポジトリ内は XDG 風の `.config/<tool>/` に統一してツリー見通しを揃え、`copy.conf` で OS 側の配置先へコピーする。

| ツール | `copy.conf` の配置先 | 備考 |
|-------|----------------------|------|
| Ghostty | `$HOME/.config/ghostty/config` | macOS 版 Ghostty は XDG パス (`~/.config/ghostty/config`) を先に読み込み、続いて `~/Library/Application Support/com.mitchellh.ghostty/config` を読み込む（両方ある場合は Application Support が優先され、`Cmd+,` もそちらを開く）。競合を避けるため Application Support 側には重複ファイルを置かない |
| Glow | `$HOME/Library/Preferences/glow/glow.yml` | `XDG_CONFIG_HOME` は無視される (v2.1.2 で確認済み) |
| pnpm 11 | `$HOME/Library/Preferences/pnpm/config.yaml` | `XDG_CONFIG_HOME` 未設定時の macOS 既定パス。pnpm 11 以降は camelCase YAML (`minimumReleaseAge` / `blockExoticSubdeps` / `trustPolicy`) を読み込み、旧 `rc` の kebab-case 設定は無視する |
| Visual Studio Code | `$HOME/Library/Application Support/Code/User/settings.json` | macOS 版 VS Code のユーザー設定パス |

`~/.config/<tool>/` 配下に置いても読まれないツールがあるため、「リポジトリ内のパス」と「コピー先のパス」は必ずしも一致しない。実際の配置先は `copy.conf` の右辺を参照する。
