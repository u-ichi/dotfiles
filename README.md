# dotfiles

macOS 環境の設定ファイルとパッケージを管理するリポジトリ。

## セットアップ

[Homebrew](https://brew.sh/) をインストールした状態で以下を実行する。

```bash
git clone git@github.com:u-ichi/dotfiles.git
cd dotfiles
./install.sh
```

`install.sh` が初回セットアップと日常更新を一括で行う。

1. `git config core.hooksPath hooks` を設定し、`hooks/pre-commit` を有効化
2. Brewfile から起動基盤・OS 依存 CLI・`mise` 本体・GUI cask をインストール・更新（管理者権限が要る cask は `./install.sh sudo` に分離）
3. 設定ファイルを `~/` 配下へ 3-way hash 比較付きでコピー（実機側の未取り込み変更は既定で保護）
4. `mise` (`.config/mise/global.toml` / `global.lock`) から開発系 CLI ツールと言語ランタイム (Node.js / Python / Java / Rust / Zig / Terraform / tflint / gws 等) を導入・reshim
5. Git のユーザー情報を対話的に設定（`~/.config/git/config.local`）
6. Claude Code / Grok Build / Herdr (+ plugin) / mkcert ローカル CA 状態確認 / npm (`~/.local/share/npm-global`) / Playwright / Backlog.md / Python tools / Fisher を同期
7. macOS defaults・Spotlight 除外・Docker 設定を適用

管理者権限が要る cask の導入・更新と `mkcert` ローカル CA のシステム登録を行う場合:

```bash
./install.sh sudo
```

## 差分診断と部分同期

実機とリポジトリの差分や環境の不整合を読み取り専用で診断する場合:

```bash
./install.sh check
./install.sh check --summary
```

`doctor` は `check` の別名として同じ診断を実行する。

`copy.conf` 対象ファイルの具体的な差分確認と逆同期、グループ単位での適用:

```bash
./install.sh diff [filter]          # 差分のあるファイルを diff -u で表示
./install.sh pull <target>          # 実機側の変更をリポジトリへ取り込む
./install.sh config                 # copy.conf のグループ一覧を表示
./install.sh config <group>         # 指定グループだけ同期 (例: fish, herdr, tmux, pnpm)
./install.sh --force                # 実機変更や競合があってもリポジトリ側で上書き
```

Zsh、Bash、Fish、Git の設定は `./install.sh config fish shell git` で反映する。比較と逆同期では次の追記を除外し、コピーでは実機の追記を残す。

- Docker Desktop が Fish、Bash、ログイン時の Zsh の設定の先頭に追加した PATH
- agent-host が `~/.zshenv` の末尾に追加した T3 Code telemetry と local-bin PATH
- Homebrew が `~/.zprofile` の先頭に追加した `brew shellenv`
- Codex installer が `~/.zprofile` の末尾に追加した PATH
- `~/.gitconfig` の末尾にある GitHub と Gist の認証ヘルパー、作成者の名前とメールアドレス

適用履歴がない場合も管理部分が一致すれば現在のホームのパスで記録する。管理部分に差分があるときは保護する。初回は `./install.sh diff` で確認し、管理側の内容にそろえるグループだけを指定して反映する。

上書き前のバックアップはコピー先と同じディレクトリには残さず、`~/.local/state/dotfiles/backups/` へ集約する（対象ごとに最新 3 世代を保持）。
3-way hash 状態は `~/.local/state/dotfiles/applied-hashes.json` に記録する。

Fish 設定と Fisher プラグインだけを復元する場合:

```bash
./install.sh fish
```

`mise` 管理の CLI ツールと言語ランタイムだけを同期・更新する場合:

```bash
./install.sh mise                   # global.toml / global.lock を同期しロック済み版を導入
./install.sh mise --upgrade         # ロックファイルを最新へ更新して導入（--write-lock で repo へ書き戻し可）
```

Brewfile に登録した CLI や GUI アプリだけを導入する場合:

```bash
./install.sh brew tmux htop
./install.sh brew deskpad
```

## Corsair XENEON EDGE のタッチ操作

XENEON EDGE を接続した Mac で `./install.sh edgewise` を実行する。
引数なしの `./install.sh` では Edgewise を導入しない。
導入後は `/Applications/Edgewise.app` を手動で起動する。
初回だけ「システム設定」の「プライバシーとセキュリティ」で「入力監視」と「アクセシビリティ」を許可する。

更新時は `Edgewisefile` の commit SHA を書き換える PR をマージし、変更を反映した Mac で `./install.sh edgewise` を再実行する。
署名にはログインキーチェーンの自己署名証明書を再利用する。

## 定期チェックと日次メンテナンス

日次メンテナンス（自動更新・掃除）は停止中で、引数なしの `./install.sh` では登録しない。
読み取り専用の定期 drift 通知 LaunchAgent（`com.u-kt.dotfiles-drift-check.plist`）を登録する場合:

```bash
./install.sh drift-check
```

日次メンテナンスを有効にする場合、または同期し直す場合:

```bash
./install.sh maintenance
```

Slack 通知を有効にするには `~/.config/dotfiles-maintenance/env` に通知設定を置く（定期 drift 通知は `SLACK_WEBHOOK_URL`、日次メンテナンスは `SLACK_BOT_TOKEN` と `SLACK_CHANNEL_ID`）。
`install.sh maintenance` は env ファイルが無い場合にテンプレートを作る。

## Antigravity CLI

Antigravity CLI の導入と設定同期を行う場合:

```bash
./install.sh antigravity
agy
```

専用モードは未導入時に Homebrew の `antigravity-cli` cask をインストールし（導入済みの版は更新しない）、続けて外部リポジトリ `https://github.com/u-ichi/gemini-config` の `antigravity/settings.json` を `~/.local/share/dotfiles/gemini-config` へ取得・更新して `~/.gemini/antigravity-cli/settings.json` へ部分マージする。
通常の `./install.sh` でも Homebrew 更新後に同じ設定同期を実行する（オフライン等で取得できない場合はキャッシュを使用するか警告のみで継続する）。

部分マージでは認証情報などの管理外キーや TUI から追加したカスタム権限ルールを保持しつつ、`permissions.{allow,ask,deny}` は `~/.local/state/dotfiles/antigravity-managed.json` を使った 3-way 集合差分で廃止済み管理ルールだけを整理する。差分確認は `./install.sh check` に含まれる。

個人の AI Pro を使う場合は、初回起動で `Google OAuth` を選び、AI Pro を契約している個人アカウントでログインする。
Orca ではエージェント一覧の `Antigravity`（起動コマンド `agy`）を使う。
CLI に `Google AI Pro` と表示されることと、`/usage` で利用枠を確認する。

詳細は[アーキテクチャ資料](docs/architecture.md#antigravity-cli)を参照。

## 内部構成

ディレクトリ構成、設定ファイルコピー方式、3-way hash 同期、MODE 一覧など内部設計の詳細は
[`docs/architecture.md`](docs/architecture.md) を参照。

## セキュリティに関する注意

`install.sh` は外部スクリプト（Claude Code、Grok Build、Herdr、Fisher）を `curl` で取得して実行する。
信頼できるネットワーク環境で実行し、必要に応じてスクリプトの内容を事前に確認する。
