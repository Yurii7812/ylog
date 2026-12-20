#!/bin/sh
# ylog を入れる（macOS / Linux）
#   curl -fsSL https://raw.githubusercontent.com/Yurii7812/ylog/main/install.sh | sh
set -e
REPO=Yurii7812/ylog
URL=https://github.com/$REPO/releases/latest/download
case "$(uname -s)" in
  Darwin)
    case "$(uname -m)" in arm64) f=ylog-mac-arm64.zip ;; *) f=ylog-mac-x64.zip ;; esac
    tmp=$(mktemp -d)
    echo "ylog: $f をダウンロード中 / downloading..."
    curl -fL --progress-bar -o "$tmp/$f" "$URL/$f"
    rm -rf /Applications/ylog.app
    ditto -x -k "$tmp/$f" /Applications
    xattr -dr com.apple.quarantine /Applications/ylog.app 2>/dev/null || true
    rm -rf "$tmp"
    echo "入れました / Installed: /Applications/ylog.app"
    open /Applications/ylog.app
    ;;
  Linux)
    dir="$HOME/.local/share/ylog"; bin="$HOME/.local/bin"; apps="$HOME/.local/share/applications"
    mkdir -p "$dir" "$bin" "$apps"
    echo "ylog: ダウンロード中 / downloading..."
    curl -fL --progress-bar -o "$dir/ylog.AppImage.new" "$URL/ylog-linux-x86_64.AppImage"
    mv "$dir/ylog.AppImage.new" "$dir/ylog.AppImage"
    chmod +x "$dir/ylog.AppImage"
    curl -fsSL -o "$dir/icon.png" "https://raw.githubusercontent.com/$REPO/main/build/icon.png" || true
    ln -sf "$dir/ylog.AppImage" "$bin/ylog"
    cat > "$apps/ylog.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=ylog
Comment=Chat-style journaling
Exec=$dir/ylog.AppImage %U
Icon=$dir/icon.png
Terminal=false
Categories=Office;
StartupWMClass=ylog
DESK
    command -v update-desktop-database >/dev/null && update-desktop-database "$apps" 2>/dev/null || true
    echo "入れました / Installed. メニューの ylog か、ylog コマンドで開けます / Open it from the menu or run: ylog"
    ;;
  *) echo "Windows は ylog-setup.exe を使ってください / On Windows, use ylog-setup.exe: https://github.com/$REPO/releases/latest"; exit 1 ;;
esac
