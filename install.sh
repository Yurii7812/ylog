#!/bin/sh
# ORDOCH のインストールと更新（仕様書 19.5）。
#   curl -fsSL https://raw.githubusercontent.com/Yurii7812/yurii-log/main/install.sh | sh
#
# すること:
#   ・動作確認した版の Neovim を ~/.local/share/ordoch/nvim/ に置く（root・apt 不要。普段の Neovim と設定には混ざらない）
#   ・ORDOCH 本体を ~/.local/share/ordoch/app/ に置く
#   ・アイコン用のフォント（Symbols Nerd Font）を ~/.local/share/fonts/ に置く
#   ・~/.local/bin/ordoch を置く。PATH が通っていなければ ~/.profile に足す
#   ・前の名前（tsuzuri）で入れていれば、tsuzuri と打っても ORDOCH が始まるようにする
# もう一度動かすと更新する。ノートには触らない（前の名前の設定・ノートは起動した時にそのまま引き継ぐ）。
set -eu

NVIM_VERSION=v0.12.7
NVIM_SHA256_X86_64=bb488a65a18b75c4bf35f128ac91b962eab845ba0e89685f33609b70f6090a12
REPO=Yurii7812/yurii-log
BRANCH=main

say() { printf '%s\n' "$*"; }
die() { printf 'ordoch: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Linux ] || die "今は Linux だけに対応しています。"
case "$(uname -m)" in
  x86_64 | amd64) arch=x86_64 ;;
  aarch64 | arm64) arch=arm64 ;;
  *) die "この CPU（$(uname -m)）には対応していません。" ;;
esac
for c in curl tar sha256sum; do command -v "$c" >/dev/null 2>&1 || die "$c が必要です。"; done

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
  tarball=nvim-linux-$arch.tar.gz
  url=https://github.com/neovim/neovim/releases/download/$NVIM_VERSION
  curl -fsSL "$url/$tarball" -o "$tmp/$tarball"
  if [ "$arch" = x86_64 ]; then
    want=$NVIM_SHA256_X86_64
  else
    curl -fsSL "$url/shasum.txt" -o "$tmp/shasum.txt"
    want=$(grep " $tarball\$" "$tmp/shasum.txt" | cut -d' ' -f1)
  fi
  got=$(sha256sum "$tmp/$tarball" | cut -d' ' -f1)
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
fontdir=$data/fonts
if ls "$fontdir"/SymbolsNerdFont*.ttf >/dev/null 2>&1; then
  say "アイコン用のフォントはもう入っています。"
else
  say "アイコン用のフォントを入れています…"
  mkdir -p "$fontdir"
  if curl -fsSL https://github.com/ryanoasis/nerd-fonts/releases/latest/download/NerdFontsSymbolsOnly.tar.xz -o "$tmp/sym.tar.xz" \
    && tar -xJf "$tmp/sym.tar.xz" -C "$fontdir" --wildcards 'SymbolsNerdFont*.ttf' 2>/dev/null; then
    command -v fc-cache >/dev/null 2>&1 && fc-cache -f "$fontdir" >/dev/null 2>&1 || true
  else
    say "（フォントを入れられませんでした。アイコンが □ に見えるときは、Nerd Font を入れてください）"
  fi
fi

# 4. 起動コマンド
ln -sf "$base/app/bin/ordoch" "$bindir/ordoch"
ln -sf "$base/app/bin/ordoch-mcp" "$bindir/ordoch-mcp"
ln -sf "$base/app/bin/ylog" "$bindir/ylog"
ln -sf "$base/app/bin/ylog-mcp" "$bindir/ylog-mcp"
# 前の名前のコマンドがあれば、ORDOCH を起動するものに置き換える
if [ -L "$bindir/tsuzuri" ]; then
  ln -sf "$base/app/bin/tsuzuri" "$bindir/tsuzuri"
fi
# アプリの一覧・検索（KRunner・GNOME のアクティビティなど）から開けるように（Linux のみ）
if [ "$(uname -s)" = "Linux" ]; then
  appdir=${XDG_DATA_HOME:-$HOME/.local/share}/applications
  mkdir -p "$appdir"
  cat > "$appdir/yurii-log.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=yurii-log
GenericName=Structured journaling
Comment=Neovim で書く構造化ジャーナリング
Exec="$bindir/ylog"
Terminal=true
Categories=Utility;TextEditor;
Keywords=journal;note;ylog;ordoch;日記;ノート;
StartupNotify=false
DESKTOP
fi
case ":$PATH:" in
  *":$bindir:"*) path_ok=1 ;;
  *) path_ok=0 ;;
esac
if [ "$path_ok" = 0 ]; then
  line='export PATH="$HOME/.local/bin:$PATH"'
  for rc in "$HOME/.profile" "$HOME/.bashrc"; do
    if [ -f "$rc" ] || [ "$rc" = "$HOME/.profile" ]; then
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
say "  初めての起動ではチュートリアルが始まります。"
