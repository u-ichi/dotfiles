cask_args appdir: "/Applications"

# === 非公式 tap ===
# Homebrew 公式に無い macOS アプリ用の tap
# cask の追加・更新は dotfiles 側の pkg-add / cask-update skill で行う
tap 'u-ichi/tap'
tap 'manaflow-ai/cmux'

# === CLI ===
# 開発系 CLI ツールと言語ランタイム (Node.js / Python / Java / Rust / Zig / Terraform / tflint / gws 等) は
# .config/mise/global.toml (./install.sh mise) で管理する。
# Brewfile にはシェル起動基盤・OS 依存のネイティブツール・C ライブラリ・mise 本体のみを残す。
cask 'antigravity-cli'
# aws-sam-cli は依存 watchdog==4.0.2 に Python 3.14 wheel が無く mise --no-build 非対応のため残留
brew 'aws-sam-cli'
brew 'bash'
brew 'blueutil'
brew 'ffmpeg'
brew 'fish'
# u1macmini の GitHub Actions runner で、Linux 向けのスクリプトのテストが使う
brew 'flock'
brew 'git'
brew 'git-lfs'
# herdr は公式 installer 管理 (install.sh 参照)。Homebrew formula は
# `herdr update --handoff` (live handoff 更新) の対象外のため brew では入れない。
brew 'htop'
brew 'mise'
brew 'ollama'
brew 'poppler'
brew 'pstree'
brew 'sqlite'
brew 'terminal-notifier'
brew 'tmux'
brew 'wget'

# === GUI: 開発 ===
cask 'codex'
cask 'codex-app'
cask 'cursor'
cask 'docker-desktop'
cask 'ghostty'
cask 'github'
cask 'rex-app'
cask 'session-manager-plugin'
cask 'visual-studio-code'
cask 'gcloud-cli'

# === GUI: ブラウザ・コミュニケーション ===
cask 'google-chrome'
cask 'discord'
cask 'microsoft-teams'
cask 'slack'
cask 'zoom'

# === GUI: AI ===
cask 'claude'
cask 'chatgpt'
cask 'cmux'
cask 'hermes-desktop'

# === GUI: 生産性 ===
cask 'google-drive'
cask 'libreoffice'
cask 'microsoft-office'
cask 'notion'
cask 'notion-calendar'
cask 'notion-mail'
cask 'obsidian'
cask 'raycast'

# === GUI: システム・ユーティリティ ===
cask '1password'
cask 'alt-tab'
cask 'aws-vpn-client'
cask 'atok'
cask 'applite'
# betterdisplaycli は cask が同梱するバイナリを配置する
cask 'betterdisplay'
cask 'bitwarden'
cask 'caffeine'
cask 'deskpad'
cask 'istat-menus'
cask 'karabiner-elements'
# 通知バナー位置変更アプリ。公式 1.4.0 は macOS 26.4.1 必須のため、現行 26.3 で動く
# sk0gen フォーク (個人 tap で管理) を使用。非 notarize のため初回起動時に
# システム設定 > プライバシーとセキュリティで「このまま開く」が必要
cask 'u-ichi/tap/pingplace'
cask 'tailscale-app'

# === GUI: その他 ===
cask 'bambu-studio'
cask 'u-ichi/tap/tolaria'

# === フォント ===
cask 'font-hackgen'
cask 'font-hackgen-nerd'
cask 'font-moralerspace'
cask 'font-moralerspace-hw'
cask 'font-noto-sans-jp'
