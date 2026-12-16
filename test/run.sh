#!/bin/sh
# 試験をすべて流す。vault や設定はすべて一時フォルダに作り、本物のノートには触らない。
set -e
cd "$(dirname "$0")/.."
data=${XDG_DATA_HOME:-$HOME/.local/share}
nvim=${ORDOCH_NVIM:-$data/ordoch/nvim/v0.12.7/bin/nvim}
[ -x "$nvim" ] || nvim=$data/tsuzuri/nvim/v0.12.7/bin/nvim
export TMPDIR=${TMPDIR:-/tmp}
sh test/update_test.sh
nice "$nvim" -l test/core_test.lua
nice "$nvim" --headless -l test/ui_test.lua
