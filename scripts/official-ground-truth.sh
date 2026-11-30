#!/usr/bin/env bash
# official-ground-truth.sh — sweep every Arena fixture through the bundled
# leanchecker (leanprover/lean4 v4.36.0, --from-export) and record verdicts.
# Output: TSV rel<TAB>accept|reject<TAB>first-message-line
#
# RESTORE (the toolchain lives outside the repo in /tmp and can be wiped):
#   curl -fsSL --retry 3 -o /tmp/opencode/lean-4.36.0-linux.tar.zst \
#     https://github.com/leanprover/lean4/releases/download/v4.36.0/lean-4.36.0-linux.tar.zst
#   sha256sum -c <<< '2b7ab1ed8b92d2e6abfaf41344823b510064dbc9c0260cac73eb496ab2dea6eb  /tmp/opencode/lean-4.36.0-linux.tar.zst'
#   mkdir -p /tmp/opencode/lean436 && tar --zstd -xf /tmp/opencode/lean-4.36.0-linux.tar.zst -C /tmp/opencode/lean436
# 607649028 B; unpacks to 3.1 GB containing bin/leanchecker (+ leanchecker-paranoid,
# leanexport, nanoda_bin, con-leche, con-ron, lean4lean). Reports
# `Lean (version 4.36.0, ..., commit 611c117bfaf7b7ae1cfcf246ce6fba31e8f509e9)`.
set -u
LEANBIN=/tmp/opencode/lean436/lean-4.36.0-linux
export PATH="$LEANBIN/bin:$PATH"
export LD_LIBRARY_PATH="$LEANBIN/lib"
cd /home/psnively/mean-bean/tests/corpora/arena || exit 1
for f in good bad; do
  find "$f" -name '*.ndjson' | sort | while read -r rel; do
    out=$(ulimit -v 4000000; timeout 60 leanchecker --from-export "$rel" 2>&1)
    ec=$?
    if [ $ec -eq 0 ]; then verdict=accept; else verdict=reject; fi
    msg=$(printf '%s' "$out" | sed -n '/error\|exception/,$p' | head -1 | tr '\t' ' ')
    printf '%s\t%s\t%s\n' "$rel" "$verdict" "$msg"
  done
done
