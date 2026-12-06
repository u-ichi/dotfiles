---
name: pkg-add
description: >
  パッケージやツールのインストール依頼を受けて、このリポジトリの管理ファイルに追加し
  install.sh で適用する。直接インストールは行わず、必ずコード管理を経由する。
  TRIGGER when: ユーザーが「〇〇をインストールして」「〇〇を追加して」
  「〇〇入れて」「brew install 〇〇」「npm install -g 〇〇」
  「fisher install 〇〇」「pythonパッケージ入れて」「vscode拡張入れて」
  「herdrプラグイン入れて」「nodeのバージョン追加」と依頼した時。
  DO NOT TRIGGER when: 管理ファイルの閲覧のみ、パッケージの検索・情報確認のみ。
argument-hint: "<package-name> [package-name...]"
allowed-tools: Bash(brew *) Bash(npm *) Bash(fisher *) Bash(fish *) Bash(mise *) Bash(uv *) Bash(code *) Bash(herdr *) Bash(python3 *) Bash(bash *) Bash(git *) Bash(gh *) Read Edit Write
---

# Package Add スキル

パッケージやツールを**このリポジトリの管理ファイルに追加**し、`install.sh` で適用する。

## 大原則

1. **直接インストールしない。** `brew install` / `npm install -g` / `uv pip install` / `code --install-extension` / `fisher install` / `herdr plugin install` などを直接実行せず、必ず対応する管理ファイルに追記してから `install.sh` で適用する。
2. 公式サイトのインストールコマンドはパッケージ情報の確認に使い、導入手順はこのスキルに従う。実機に既に存在する場合も管理ファイルへの登録を確認する。
3. 完了報告では、管理ファイルへの登録・指定経路での適用結果・実機のインストール状態（および `./install.sh check` の結果）を照合して示す。

## パッケージ種別と管理ファイル

| 種別 | 管理ファイル | 形式 | 適用方法 |
|---|---|---|---|
| Homebrew CLI | `Brewfile` | `brew '<name>'` | `./install.sh brew <name>` または `./install.sh` |
| Homebrew cask (GUI) | `Brewfile` | `cask '<name>'` | `./install.sh brew <name>` または `./install.sh`（管理者権限が要る cask は `./install.sh sudo`） |
| Homebrew cask (フォント) | `Brewfile` | `cask 'font-<name>'` | `./install.sh brew font-<name>` または `./install.sh` |
| Homebrew 非公式 tap (formula / 個人 tap cask) | `Brewfile`（個人 tap は `projects/homebrew-tap/Casks/<name>.rb` も管理） | `tap '<owner>/<tap>'` + `brew/cask '<owner>/<tap>/<name>'` | tap へ push → `./install.sh brew <owner>/<tap>/<name>` または `./install.sh`（`brew trust` を自動実行） |
| Antigravity CLI | `Brewfile` | `cask 'antigravity-cli'` | `./install.sh antigravity` または `./install.sh`（設定は別リポジトリ `https://github.com/u-ichi/gemini-config` で管理） |
| npm グローバル | `Npmfile` | 1行1パッケージ名 | `./install.sh npm`（Playwright Chromium も含める場合は `./install.sh playwright`） |
| Node.js の版 (`.node-version` / `.nvmrc` 用) | `Nodefile` | 1行1版（例: `24.19.0`、系列指定 `22`） | `./install.sh node` → `mise install node@<版>` |
| Python 自動化パッケージ | `Pythonfile` | 1行1パッケージ名（例: `python-docx`, `PyMuPDF`） | `./install.sh python` → `uv pip install --target` + user site `.pth` |
| Visual Studio Code 拡張 | `Vscodefile` | 1行1拡張 ID（例: `bierner.github-markdown-preview`） | `./install.sh vscode` → 設定コピー + `code --install-extension` |
| Herdr プラグイン | `Herdrfile` | `plugin_id\|GitHub source\|manifest version\|requested ref`（commit SHA 固定） | `./install.sh herdr` → `herdr plugin install --ref` |
| git ソースビルド (Backlog.md 専用) | `lib/backlog.sh` | `ensure_backlog_head` 関数 | `./install.sh backlog` |
| Fisher プラグイン | `.config/fish/fish_plugins` | 1行1リポジトリパス | `./install.sh fish`（`copy.conf` でコピー後に `fisher update`） |

### 種別の判定基準

ユーザーの依頼から種別を判定する:

1. **明示的に指定がある場合**: そのまま従う（「brew で」「npm で」「Pythonfile に」「VS Code 拡張で」等）
2. **ツール名のみの場合**: 以下の順で判定する
   - `brew info <name>` で存在確認 → Homebrew 公式 (formula / cask) → `Brewfile` に追加
   - Homebrew 公式に無く、GitHub Release で `.dmg` / `.app.tar.gz` を配布する macOS アプリ → **非公式 tap 経路**（後述「Homebrew 公式に無い macOS アプリ」節）
   - Node.js の CLI / ライブラリ（グローバル利用） → `Npmfile`
   - プロジェクトの `.node-version` / `.nvmrc` 向け Node.js 本体版 → `Nodefile`
   - 素の `python3` から import するローカル自動化ライブラリ → `Pythonfile`
   - VS Code 拡張 → `Vscodefile`
   - Herdr プラグイン → `Herdrfile`
   - Fish プラグイン → `.config/fish/fish_plugins`
   - 判断できない場合 → ユーザーに確認する

Backlog.md は Node.js ツールだが npm 経路に戻さず、main HEAD または managed patch でビルドするため `lib/backlog.sh` と MODE `backlog` を使う。

## 手順

### 1. パッケージ情報の確認

```bash
# Homebrew の場合
brew info <package-name>

# npm の場合
npm info <package-name> --json 2>/dev/null | head -20

# Node.js の版の場合
mise ls-remote node | tail -20

# Python パッケージの場合（PyPI 確認）
uv pip compile - <<< "<package-name>" 2>&1 | head -20

# Herdr プラグインの場合（tag 解決済み commit SHA の確認）
gh api repos/<owner>/<repo>/releases/latest

# VS Code 拡張 / Fisher プラグインの場合: 拡張 ID やリポジトリの存在を確認
```

確認事項:
- パッケージやバージョンが存在するか
- Homebrew の場合: formula か cask か、および管理者権限（`pkg` / `installer` や書き込み不可の配置先）が必要か
- 既に管理ファイルに含まれていないか

既に管理ファイルに含まれている場合は、実機のインストール状態も確認した上で報告する。

### 2. 配置先の決定

#### `Brewfile` のセクション

| パッケージの用途 | セクション |
|---|---|
| 非公式 tap 宣言 | `# === 非公式 tap ===` |
| クラウド・インフラ (AWS, GCP, Terraform, セキュリティスキャン等) | `# === CLI: クラウド・インフラ ===` |
| 開発ツール (言語, ビルド, リンタ, VCS 等) | `# === CLI: 開発ツール ===` |
| システム・ユーティリティ (モニタリング, ネットワーク等) | `# === CLI: システム・ユーティリティ ===` |
| GUI: 開発 | `# === GUI: 開発 ===` |
| GUI: ブラウザ・コミュニケーション | `# === GUI: ブラウザ・コミュニケーション ===` |
| GUI: AI | `# === GUI: AI ===` |
| GUI: 生産性 | `# === GUI: 生産性 ===` |
| GUI: システム・ユーティリティ | `# === GUI: システム・ユーティリティ ===` |
| GUI: その他 | `# === GUI: その他 ===` |
| フォント | `# === フォント ===` |

セクション内はアルファベット順を維持し、`brew` (CLI) と `cask` (GUI) を分けて記述する。

#### `Npmfile`

- 1行1パッケージ名（`#` 行で用途コメントを添える）
- ファイルが存在しない場合は新規作成する

#### `Nodefile`

- 1行1版（`mise ls-remote node` に出る版番号、または `22` のような系列指定）、用途をコメントで添える
- mise の global tool には登録しない。プロジェクト側の `.node-version` / `.nvmrc` が解決できる版を書く

#### `Pythonfile`

- 1行1パッケージ名（PyPI の配布パッケージ名。import 名が異なる場合はコメントで補足する）
- 導入先は専用 venv ではなく `~/.local/share/dotfiles/python-site/<X.Y>` で、`dotfiles-python-tools.pth` により素の `python3` から import 可能にする（Homebrew の site-packages 本体は書き換えない）

#### `Vscodefile`

- 1行1拡張 ID（`<publisher>.<extension>` 形式、`#` 行で用途コメントを添える）

#### `Herdrfile`

- 形式: `plugin_id|GitHub source|manifest version|requested ref`
- `requested ref` には tag 名ではなく解決済み commit SHA（40 桁）を指定し、tag の移動に追随しないようにする

#### `.config/fish/fish_plugins`

- 1行1リポジトリパス（例: `oh-my-fish/theme-bobthefish`）
- 末尾に追加

### 3. ユーザーへの確認

```markdown
## パッケージ追加

| パッケージ | 種別 | 配置先 | 適用コマンド | 説明 |
|---|---|---|---|---|
| infracost | brew (CLI) | `Brewfile` (CLI: クラウド・インフラ) | `./install.sh brew infracost` | Terraform のコスト見積もりツール |

追加してよいですか？
```

### 4. 管理ファイルの編集と整合性確認

Edit ツールで管理ファイルにパッケージを追加する（新規ファイルが必要な場合は Write ツールで作成）。
`Brewfile` を編集した場合は重複エントリがないか `./lint.sh --parity-only` で確認する。

### 5. 適用

#### Homebrew（通常の formula / cask）

個別パッケージだけを素早く導入する場合（`--no-upgrade` で既存パッケージを更新せず、非公式 tap の `brew trust --formula` / `brew trust --cask` も自動実行する）:

```bash
./install.sh brew <package-name>
```

複数指定も可能（例: `./install.sh brew <pkg1> <pkg2>`）。全体同期を行う場合は `./install.sh` を実行する。

#### Homebrew（管理者権限が要る cask）

`pkg` / `installer` 形式や書き込み権限が必要な配置先（例: `/usr/local/bin` を含む Docker Desktop 等）を持つ cask は、通常の `./install.sh` では自動分離してスキップされる。`./install.sh brew <cask>` でも既定ではエラーとなり `./install.sh sudo` を案内する（単体で強制続行する場合のみ `--force`）。

パスワードを入力できる状態で以下を実行する（`sudo` 認証は最初の 1 回のみ、管理者権限 cask の導入・更新と `mkcert -install` を実行）:

```bash
./install.sh sudo
```

非公式 tap の cask で `HOMEBREW_REQUIRE_TAP_TRUST` が有効な環境では、必要に応じて事前に `brew trust --cask <owner>/<tap>/<name>`（または `./install.sh`）で信頼登録されていることを確認する。

#### Antigravity CLI

```bash
./install.sh antigravity
```

#### npm グローバル / Playwright

```bash
./install.sh npm
# Playwright Chromium binary も同期する場合
./install.sh playwright
```

#### Node.js の版 (`Nodefile`)

```bash
./install.sh node
```

#### Python 自動化パッケージ (`Pythonfile`)

```bash
./install.sh python
```

#### Visual Studio Code 拡張 (`Vscodefile`)

```bash
./install.sh vscode
```

#### Herdr プラグイン (`Herdrfile`)

```bash
./install.sh herdr
```

#### Fisher プラグイン (`.config/fish/fish_plugins`)

`.config/fish/fish_plugins` は `copy.conf`（`@group fish`）のコピー方式で `~/.config/fish/fish_plugins` へ配置される。
`./install.sh fish` を実行すると、`fish_plugins` を含む Fish 設定ファイルをコピーした上で `fisher update`（未導入なら Fisher 導入込み）を実行する:

```bash
./install.sh fish
```

#### Backlog.md

```bash
./install.sh backlog
```

### 6. インストール確認と全体検査

種別ごとの実機導入状態を確認する:

```bash
# Homebrew
brew list <package-name>

# npm
npm list -g <package-name>

# Node.js (mise)
mise list node

# Python (素の python3 から import 確認)
python3 -c "import <module_name>"

# Visual Studio Code
code --list-extensions | grep -i "<extension-id>"

# Herdr プラグイン
herdr plugin list

# Fisher
fish -c "fisher list"
```

あわせて読み取り専用の総合検査 `./install.sh check` を実行し、以下を確認する:
- `brew bundle check`（`Brewfile` の未満足項目なし）
- `brew bundle cleanup`（`Brewfile` 未記載パッケージの有無）
- 管理者権限 cask の未導入・更新待ち状態
- `brew trust` 登録状態（未信頼・管理外残骸の有無）
- Caskroom リンク整合性・主要コマンドの PATH 競合・設定ファイル同期状態

管理ファイルへの登録・適用結果・実機の導入状態を照合してユーザーへ報告する。

### 7. 複数パッケージの場合

手順 1-2 を全パッケージ分まとめて実施し、手順 3 で一覧を提示する。
手順 4 で一括編集し、手順 5 は必要な MODE を最小回数で実行する（複数 Homebrew パッケージなら `./install.sh brew <pkg1> <pkg2>` のようにまとめる）。

## Homebrew 公式に無い macOS アプリ (非公式 tap 経路)

Homebrew 公式に無いが `cask` で管理したい macOS アプリ (GitHub Release で dmg /
app.tar.gz を直配布するタイプ) は、個人 tap `u-ichi/homebrew-tap`
(`projects/homebrew-tap/`) に cask ファイルを登録する。通常の Brewfile 経路と
違い、**先に tap リポジトリへの commit + push が必要**。

### 手順

#### N1. 情報収集

- upstream の GitHub リポジトリを特定 (`owner/repo`)
- `gh api repos/<owner>/<repo>/releases/latest` で最新 release と assets を取得
- 対象アセット (aarch64 dmg 優先、なければ tar.gz) の URL と GitHub API `size` を控える

#### N2. アセットダウンロード + sha256

```bash
curl -sL -o /tmp/<name>.dmg "<asset url>"
# ダウンロードサイズが GitHub API の assets[].size と一致するか確認
shasum -a 256 /tmp/<name>.dmg
```

サイズ不一致なら sha256 は信用できないので再試行。

#### N3. Cask ファイルを `projects/homebrew-tap/Casks/<name>.rb` に新規作成

最小テンプレート (zap は手順 N5 で追記するので、この時点では含めない):

```ruby
cask "<name>" do
  version "<version>"
  sha256 "<sha256>"

  url "<asset url with #{version} interpolation>",
      verified: "github.com/<owner>/<repo>/"
  name "<Display Name>"
  desc "<one line description>"
  homepage "https://github.com/<owner>/<repo>"

  livecheck do
    url :url
    strategy :github_latest
    regex(/^<tag prefix>(\d+(?:\.\d+)+)$/i)
  end

  depends_on arch: :arm64         # Intel 版もあれば削除
  depends_on macos: ">= :big_sur" # upstream README を参照して調整

  app "<App Bundle Name>.app"
end
```

#### N4. ユーザー承認 + 初回インストール

通常の「手順 3. ユーザーへの確認」サマリーに以下を含めて提示:

- cask 名 / version / upstream owner/repo / アセット URL / sha256
- tap へ push する commit メッセージ案
- dotfiles 側で `Brewfile` に追加する行

承認後、以下を実行:

```bash
# tap リポジトリに cask ファイルを push
# Hook (pre-bash-guardrail) は HEREDOC signature を allow するのでこのパスで通る
git -C "<projects base>/homebrew-tap" add Casks/<name>.rb
git -C "<projects base>/homebrew-tap" commit -m "$(cat <<'EOF'
追加: <name> cask を登録

upstream: <owner>/<repo> v<version>
<一行補足>

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
git -C "<projects base>/homebrew-tap" push

# dotfiles の Brewfile に cask 行追加 (適切なセクション内、アルファベット順)
# Edit で `cask 'u-ichi/tap/<name>'` を追記

# 適用（brew trust --cask を自動実行し、対象 cask のみ --no-upgrade で導入）
./install.sh brew u-ichi/tap/<name>
```

`HOMEBREW_REQUIRE_TAP_TRUST` 有効環境で初回 tap 自体が未信頼の場合は、先に `brew trust --tap u-ichi/tap`（または `./install.sh`）を実行する。

#### N5. bundle ID を実測して zap を追記

IMPORTANT: zap の bundle ID は推測しない。organization 名やドメインからの
推測は誤りやすい (例: `refactoringhq` → 実際は `club.refactoring.tolaria`)。
インストール後に必ず `defaults read` で実測する。

```bash
defaults read "/Applications/<App Bundle Name>.app/Contents/Info" CFBundleIdentifier
```

得られた bundle ID を使って zap ブロックを `Casks/<name>.rb` に追記:

```ruby
  zap trash: [
    "~/Library/Application Support/<App Display Name>",
    "~/Library/Caches/<bundle id>",
    "~/Library/Preferences/<bundle id>.plist",
    "~/Library/Saved Application State/<bundle id>.savedState",
  ]
```

tap リポジトリに追加 commit + push:

```bash
git -C "<projects base>/homebrew-tap" add Casks/<name>.rb
git -C "<projects base>/homebrew-tap" commit -m "$(cat <<'EOF'
fix: <name> の zap bundle ID を <bundle id> に設定

Info.plist 実測値。brew uninstall --zap で設定ファイルが掃除される。

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
git -C "<projects base>/homebrew-tap" push
```

最後に `./install.sh check` で `brew bundle check` と `brew trust` 状態に問題がないことを確認する。

### 以降の version 更新

`cask-update` skill が担当する。本 skill は新規追加のみ。

## 新しい種別の追加

上記の管理ファイルに当てはまらないパッケージマネージャ（cargo, go install 等）が必要になった場合:

1. 管理ファイルの形式を決める（例: `Cargofile` 等）
2. `lib/<name>.sh` と `install.sh` に同期モジュールと MODE を追加する（`all` フローにも組み込む）
3. `docs/architecture.md` とこのスキルの「パッケージ種別と管理ファイル」テーブルを更新する
4. 上記の変更をユーザーに提案し、承認を得てから実施する

**直接インストールで済ませない。** 管理ファイル + `install.sh` のパターンを維持する。

## エラー時の対応

- **パッケージが見つからない**: `brew search` / `npm search` 等で候補を検索して提示する
- **`brew trust` 未登録エラー**: `HOMEBREW_REQUIRE_TAP_TRUST` が有効な環境で非公式 tap の formula / cask が拒否された場合は、`Brewfile` に登録した上で `./install.sh brew <owner>/<tap>/<name>` を実行するか、`brew trust --cask <owner>/<tap>/<name>`（formula なら `--formula`）を確認し、`./install.sh check` で整合を確かめる
- **管理者権限が要る cask の拒否**: `./install.sh brew` が管理者権限 cask を検出して止まった場合は、`./install.sh sudo` で導入・更新する
- **`install.sh` が失敗**: エラー出力を表示してユーザーに報告する
- **PATH の問題**: Fish なら `.config/fish/config.fish`（zsh / bash なら `.config/zsh/{zshenv,zprofile}` や `.config/bash/bash_profile`）を編集し、`./install.sh config fish` / `./install.sh config shell` でコピー反映する（ホームディレクトリを直接編集しない）
