#!/usr/bin/env bash
# official-ground-truth.sh — sweep every Arena fixture through the bundled
# leanchecker (leanprover/lean4 v4.36.0, --from-export) and record verdicts.
# Output: TSV rel<TAB>accept|reject<TAB>first-message-line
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
