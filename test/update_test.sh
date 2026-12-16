#!/bin/sh
# Neovim やネット接続を使わず、--update の分岐とエラー処理を試験する。
set -eu
cd "$(dirname "$0")/.."
launcher=$PWD/bin/ordoch
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/downloads"
export HOME=$tmp/home TMPDIR=$tmp/downloads
export XDG_DATA_HOME=$tmp/data
export ORDOCH_NVIM=$tmp/missing-nvim
export TEST_LOG=$tmp/log
export PATH=$tmp/bin:$PATH
export ORDOCH_SRC=$tmp/local-src

cat > "$tmp/bin/curl" <<'STUB'
#!/bin/sh
set -eu
[ "$#" -eq 4 ]
[ "$1" = -fsSL ]
[ "$2" = https://raw.githubusercontent.com/Yurii7812/yurii-log/main/install.sh ]
[ "$3" = -o ]
printf '%s\n' download >> "$TEST_LOG"
cat > "$4" <<'INSTALLER'
#!/bin/sh
[ -z "${ORDOCH_SRC:-}" ] || exit 99
printf '%s\n' install >> "$TEST_LOG"
exit "${INSTALL_STATUS:-0}"
INSTALLER
[ "${CURL_FAIL:-0}" = 0 ]
STUB
chmod +x "$tmp/bin/curl"

check_cleanup() {
  [ -z "$(ls -A "$TMPDIR")" ]
}

# Neovim がなくても更新でき、取得したスクリプトを1回実行する。
sh "$launcher" --update
[ "$(cat "$TEST_LOG")" = "$(printf 'download\ninstall')" ]
check_cleanup

# 通信失敗（部分的なファイルが残っていても実行しない）。
: > "$TEST_LOG"
if CURL_FAIL=1 sh "$launcher" --update; then exit 1; fi
[ "$(cat "$TEST_LOG")" = download ]
check_cleanup

# インストーラの終了コードをそのまま返す。
: > "$TEST_LOG"
status=0
INSTALL_STATUS=42 sh "$launcher" --update || status=$?
[ "$status" -eq 42 ]
[ "$(cat "$TEST_LOG")" = "$(printf 'download\ninstall')" ]
check_cleanup

# 余計な引数を指定した場合は、何もダウンロードしない。
: > "$TEST_LOG"
status=0
sh "$launcher" --update extra || status=$?
[ "$status" -eq 2 ]
[ ! -s "$TEST_LOG" ]

# 通常の起動は引数と環境を従来どおり渡す。
cat > "$tmp/bin/nvim" <<'STUB'
#!/bin/sh
set -eu
[ "$NVIM_APPNAME" = ordoch ]
[ "$1" = -u ]
[ "$2" = "$ORDOCH_ROOT/init.lua" ]
[ "$3" = --headless ]
[ "$4" = note.md ]
printf '%s\n' launch >> "$TEST_LOG"
STUB
chmod +x "$tmp/bin/nvim"
ORDOCH_NVIM=$tmp/bin/nvim sh "$launcher" --headless note.md
[ "$(cat "$TEST_LOG")" = launch ]
printf '%s\n' 'update_test: OK'
