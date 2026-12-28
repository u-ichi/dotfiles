cask_args appdir: "/Applications"

# === 非公式 tap ===
# Homebrew 公式に無い macOS アプリ用の tap
# cask の追加・更新は dotfiles 側の pkg-add / cask-update skill で行う
tap 'u-ichi/tap'

# === CLI ===
# 開発系 CLI ツールと言語ランタイム (Node.js / Python / Java / Rust / Zig / Terraform / tflint / gws 等) は
# .config/mise/global.toml (./install.sh mise) で管理する。
# Brewfile にはシェル起動基盤・OS 依存のネイティブツール・C ライブラリ・mise 本体のみを残す。
cask 'antigravity-cli'
# Codex CLI 本体
cask 'codex'
cask 'gcloud-cli'
cask 'session-manager-plugin'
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
# App Store のアプリ (下の mas 行) を brew bundle で入れる
brew 'mas'
brew 'mise'
brew 'poppler'
brew 'pstree'
brew 'sqlite'
brew 'terminal-notifier'
brew 'tmux'
brew 'wget'

# === GUI: 開発 ===
cask 'rex-app'
cask 'visual-studio-code'

# === GUI: ブラウザ・コミュニケーション ===
cask 'google-chrome'
cask 'microsoft-teams'
cask 'slack'
cask 'zoom'

# === GUI: AI ===
cask 'hermes-desktop'

# === GUI: 生産性 ===
cask 'microsoft-excel'
cask 'microsoft-powerpoint'
cask 'microsoft-word'
cask 'notion'
cask 'notion-calendar'

# === GUI: システム・ユーティリティ ===
cask '1password'
cask 'atok'
cask 'aws-vpn-client'
cask 'elgato-camera-hub'
cask 'hiddenbar'
cask 'istat-menus'
cask 'karabiner-elements'
cask 'scansnap-home'
cask 'tailscale-app'
cask 'windows-app'

# === GUI: その他 ===
# ラジオの録音。Homebrew 公式に cask が無いため個人 tap で管理し、更新はアプリ自身 (Sparkle) が行う
cask 'u-ichi/tap/recadio'

# === App Store ===
# App Store にサインインした状態で brew bundle が mas 経由で入れる
mas 'Magnet', id: 441258766
mas 'Mouse Hider', id: 894419721

# === フォント ===
cask 'font-hackgen'
cask 'font-hackgen-nerd'
cask 'font-moralerspace'
cask 'font-moralerspace-hw'
cask 'font-noto-sans-jp'
