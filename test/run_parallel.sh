#!/bin/sh
# 試験を4つに分けて並列で流す（PC を固めないよう nice・4つまで）。作業中は ORDOCH_TEST_ONLY=名前の一部 で絞れる。
cd "$(dirname "$0")/.."
data=${XDG_DATA_HOME:-$HOME/.local/share}
nvim=${ORDOCH_NVIM:-$data/ordoch/nvim/v0.12.7/bin/nvim}
[ -x "$nvim" ] || nvim=$data/tsuzuri/nvim/v0.12.7/bin/nvim
export TMPDIR=${TMPDIR:-/tmp}
out=$(mktemp -d)
nice "$nvim" -l test/core_test.lua > "$out/core" 2>&1 &
for i in 1 2 3 4; do
  ORDOCH_TEST_SHARD=$i/4 nice "$nvim" --headless -l test/ui_test.lua > "$out/ui$i" 2>&1 &
done
wait
cat "$out"/core "$out"/ui?
grep -q "失敗" "$out"/* && { rm -rf "$out"; exit 1; }
rm -rf "$out"
