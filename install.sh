#!/bin/sh
# ORDOCH のインストールと更新（仕様書 19.5）。
#   curl -fsSL https://raw.githubusercontent.com/Yurii7812/ylog/main/install.sh | sh
#
# すること:
#   ・Linux と macOS（Intel / Apple Silicon）に対応。Windows は install.ps1
#   ・動作確認した版の Neovim を ~/.local/share/ordoch/nvim/ に置く（root・apt・brew 不要。普段の Neovim と設定には混ざらない）
#   ・ORDOCH 本体を ~/.local/share/ordoch/app/ に置く
#   ・画像・アイコンがちゃんと出る端末 WezTerm を ylog 専用に置く（root 不要。ORDOCH_NO_TERM=1 なら入れない）
#   ・アイコン用のフォント（Symbols Nerd Font）を ~/.local/share/fonts/ に置く
#   ・~/.local/bin/ylog を置く。PATH が通っていなければ ~/.profile（macOS は ~/.zprofile も）に足す
#   ・デスクトップに「ylog」のショートカットを作る（Linux は ylog.desktop、macOS は ylog.command）
#   ・前の名前（tsuzuri）で入れていれば、tsuzuri と打っても ORDOCH が始まるようにする
# もう一度動かすと更新する。ノートには触らない（前の名前の設定・ノートは起動した時にそのまま引き継ぐ）。
set -eu

NVIM_VERSION=v0.12.7
# 配布物の sha256（この版に固定。公式のリリースの digest）
sha_for() {
  case "$1" in
    nvim-linux-x86_64.tar.gz) echo bb488a65a18b75c4bf35f128ac91b962eab845ba0e89685f33609b70f6090a12 ;;
    nvim-linux-arm64.tar.gz) echo 30a7b798b35426f6d3197c6b780f6f3860125c14f8cc12d10df1d43e60aee4eb ;;
    nvim-macos-arm64.tar.gz) echo 465d836c7a5bf950f026c4f2debc4764f5699a26e56f431da098bcbbfeab2c70 ;;
    nvim-macos-x86_64.tar.gz) echo 1a50e1483158dd5a12e7ebdbdef194848950e25589e948ddfa00ec02fd49c7b5 ;;
  esac
}
REPO=Yurii7812/ylog
BRANCH=main

say() { printf '%s\n' "$*"; }
die() { printf 'ordoch: %s\n' "$*" >&2; exit 1; }

os=$(uname -s)
case "$os" in
  Linux) nvos=linux ;;
  Darwin) nvos=macos ;;
  *) die "この OS（$os）には対応していません。Windows は install.ps1 を使ってください。" ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) arch=x86_64 ;;
  aarch64 | arm64) arch=arm64 ;;
  *) die "この CPU（$(uname -m)）には対応していません。" ;;
esac
for c in curl tar; do command -v "$c" >/dev/null 2>&1 || die "$c が必要です。"; done
if command -v sha256sum >/dev/null 2>&1; then
  sha256() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then
  sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
else
  die "sha256sum か shasum が必要です。"
fi

data=${XDG_DATA_HOME:-$HOME/.local/share}
base=$data/ordoch
bindir=$HOME/.local/bin
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
mkdir -p "$base" "$bindir"

# 1. Neovim
nvim_dir=$base/nvim/$NVIM_VERSION
old_nvim=$data/tsuzuri/nvim/$NVIM_VERSION
if [ ! -x "$nvim_dir/bin/nvim" ] && [ -x "$old_nvim/bin/nvim" ]; then
  # 前の名前で入れた同じ版を写して使う（もう一度ダウンロードしない）
  mkdir -p "$base/nvim" && cp -a "$old_nvim" "$nvim_dir"
fi
if [ -x "$nvim_dir/bin/nvim" ]; then
  say "Neovim $NVIM_VERSION はもう入っています。"
else
  say "Neovim $NVIM_VERSION を入れています…"
  tarball=nvim-$nvos-$arch.tar.gz
  url=https://github.com/neovim/neovim/releases/download/$NVIM_VERSION
  curl -fsSL "$url/$tarball" -o "$tmp/$tarball"
  want=$(sha_for "$tarball")
  got=$(sha256 "$tmp/$tarball")
  [ -n "$want" ] && [ "$got" = "$want" ] || die "Neovim のファイルが壊れています（sha256 が合いません）。"
  mkdir -p "$tmp/nvim"
  tar -xzf "$tmp/$tarball" -C "$tmp/nvim" --strip-components=1
  mkdir -p "$base/nvim"
  rm -rf "$nvim_dir"
  mv "$tmp/nvim" "$nvim_dir"
fi

# 2. ORDOCH 本体（ORDOCH_SRC があれば、そのフォルダから。試験用）
say "ORDOCH を入れています…"
mkdir -p "$tmp/app"
if [ -n "${ORDOCH_SRC:-}" ]; then
  (cd "$ORDOCH_SRC" && tar -cf - --exclude=.git .) | tar -xf - -C "$tmp/app"
else
  curl -fsSL "https://codeload.github.com/$REPO/tar.gz/refs/heads/$BRANCH" | tar -xzf - -C "$tmp/app" --strip-components=1
fi
[ -f "$tmp/app/init.lua" ] && [ -x "$tmp/app/bin/ordoch" ] || die "ORDOCH の取得に失敗しました。"
rm -rf "$base/app.old"
[ -d "$base/app" ] && mv "$base/app" "$base/app.old"
mv "$tmp/app" "$base/app"
rm -rf "$base/app.old"

# 3. アイコン用のフォント
if [ "$os" = Darwin ]; then fontdir=$HOME/Library/Fonts; else fontdir=$data/fonts; fi
if ls "$fontdir"/SymbolsNerdFont*.ttf >/dev/null 2>&1; then
  say "アイコン用のフォントはもう入っています。"
else
  say "アイコン用のフォントを入れています…"
  mkdir -p "$fontdir" "$tmp/sym"
  if curl -fsSL https://github.com/ryanoasis/nerd-fonts/releases/latest/download/NerdFontsSymbolsOnly.tar.xz -o "$tmp/sym.tar.xz" \
    && tar -xJf "$tmp/sym.tar.xz" -C "$tmp/sym" 2>/dev/null && cp "$tmp"/sym/SymbolsNerdFont*.ttf "$fontdir"/ 2>/dev/null; then
    command -v fc-cache >/dev/null 2>&1 && fc-cache -f "$fontdir" >/dev/null 2>&1 || true
  else
    say "（フォントを入れられませんでした。アイコンが □ に見えるときは、Nerd Font を入れてください）"
  fi
fi

# 3b. 画像・アイコンがちゃんと出る端末（WezTerm）。入れられなくても、ylog 自体は今の端末で使える
wezurl=https://github.com/wezterm/wezterm/releases/download/nightly
if [ -n "${ORDOCH_NO_TERM:-}" ]; then
  :
elif [ "$os" = Darwin ]; then
  if [ -d "$HOME/Applications/WezTerm.app" ]; then
    say "WezTerm はもう入っています。"
  elif command -v unzip >/dev/null 2>&1; then
    say "端末（WezTerm）を入れています…"
    if curl -fsSL "$wezurl/WezTerm-macos-nightly.zip" -o "$tmp/wez.zip" && mkdir -p "$tmp/wez" && unzip -q "$tmp/wez.zip" -d "$tmp/wez"; then
      app=$(find "$tmp/wez" -maxdepth 3 -name WezTerm.app -type d | head -n 1)
      if [ -n "$app" ]; then mkdir -p "$HOME/Applications" && mv "$app" "$HOME/Applications/WezTerm.app"; fi
    fi
    [ -d "$HOME/Applications/WezTerm.app" ] || say "（WezTerm を入れられませんでした。いまの端末で ylog は使えます）"
  fi
elif [ "$arch" = x86_64 ]; then
  wezdir=$base/wezterm
  if [ -x "$wezdir/wezterm.AppImage" ]; then
    say "WezTerm はもう入っています。"
  else
    say "端末（WezTerm）を入れています…"
    img=WezTerm-nightly-Ubuntu20.04.AppImage
    if curl -fsSL "$wezurl/$img" -o "$tmp/$img" && curl -fsSL "$wezurl/$img.sha256" -o "$tmp/$img.sha256" \
      && [ "$(sha256 "$tmp/$img")" = "$(cut -d' ' -f1 "$tmp/$img.sha256")" ]; then
      mkdir -p "$wezdir" && mv "$tmp/$img" "$wezdir/wezterm.AppImage" && chmod +x "$wezdir/wezterm.AppImage"
    else
      say "（WezTerm を入れられませんでした。いまの端末で ylog は使えます。画像は Konsole・kitty などで出ます）"
    fi
  fi
else
  say "（この CPU 向けの WezTerm の配布が無いので、いまの端末を使います）"
fi

# 4. 起動コマンド
ln -sf "$base/app/bin/ordoch" "$bindir/ordoch"
ln -sf "$base/app/bin/ordoch-mcp" "$bindir/ordoch-mcp"
ln -sf "$base/app/bin/ylog" "$bindir/ylog"
ln -sf "$base/app/bin/ylog-mcp" "$bindir/ylog-mcp"
ln -sf "$base/app/bin/ylog-term" "$bindir/ylog-term"
# 前の名前のコマンドがあれば、ORDOCH を起動するものに置き換える
if [ -L "$bindir/tsuzuri" ]; then
  ln -sf "$base/app/bin/tsuzuri" "$bindir/tsuzuri"
fi
# アプリの一覧・検索から開けるように、デスクトップにもショートカットを作る
desktop=$HOME/Desktop
if [ "$os" = Linux ]; then
  command -v xdg-user-dir >/dev/null 2>&1 && desktop=$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop")
  appdir=${XDG_DATA_HOME:-$HOME/.local/share}/applications
  mkdir -p "$appdir"
  icondir=$data/icons/hicolor/256x256/apps
  mkdir -p "$icondir" && cp "$base/app/assets/ylog.png" "$icondir/ylog.png"
  command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q -t "$data/icons/hicolor" >/dev/null 2>&1 || true
  cat > "$appdir/ylog.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=ylog
GenericName=Structured journaling
Comment=Neovim で書く構造化ジャーナリング
Exec="$bindir/ylog-term"
Icon=ylog
Terminal=false
Categories=Utility;TextEditor;
Keywords=journal;note;ylog;yurii-log;ordoch;日記;ノート;
StartupNotify=false
DESKTOP
  if [ -d "$desktop" ]; then
    cp "$appdir/ylog.desktop" "$desktop/ylog.desktop"
    chmod +x "$desktop/ylog.desktop"
    command -v gio >/dev/null 2>&1 && gio set "$desktop/ylog.desktop" metadata::trusted true >/dev/null 2>&1 || true
  fi
else
  # macOS: ダブルクリックでターミナルが開いて始まる
  mkdir -p "$desktop"
  printf '#!/bin/sh\nexec "%s/ylog-term"\n' "$bindir" > "$desktop/ylog.command"
  chmod +x "$desktop/ylog.command"
fi
case ":$PATH:" in
  *":$bindir:"*) path_ok=1 ;;
  *) path_ok=0 ;;
esac
if [ "$path_ok" = 0 ]; then
  line='export PATH="$HOME/.local/bin:$PATH"'
  for rc in "$HOME/.profile" "$HOME/.bashrc" "$HOME/.zprofile" "$HOME/.zshrc"; do
    if [ -f "$rc" ] || [ "$rc" = "$HOME/.profile" ] || { [ "$os" = Darwin ] && [ "$rc" = "$HOME/.zprofile" ]; }; then
      grep -qF "$line" "$rc" 2>/dev/null || printf '\n# ordoch\n%s\n' "$line" >> "$rc"
    fi
  done
fi

say ""
say "できました。"
if [ "$path_ok" = 1 ]; then
  say "  ylog と打つと始まります（ordoch でも同じです）。"
else
  say "  ターミナルを開き直してから、ylog と打つと始まります（ordoch でも同じです）。"
fi
say "  デスクトップの「ylog」からも始められます。"
say "  初めての起動ではチュートリアルが始まります。"
