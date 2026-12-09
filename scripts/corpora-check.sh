#!/usr/bin/env bash
# corpora-check.sh — corpus gate (not part of either verifier's audited
# footprint; a CI harness around bean).
#
# Every pinned Arena fixture must produce exactly its committed verdict from
# tests/corpora/expected.tsv (accept/reject/decline, bean's 0/1/2 exit codes;
# a pinned `timeout` row records the honest measured outcome that bean
# produced no verdict within the ulimit+timeout — slow is tolerated, a
# non-verdict can never match accept).
# A BAD fixture may only exit 0 when its line carries an explicit gap tag —
# new bad-fixture accepts therefore always fail CI unless someone commits a
# tagged known-gap entry, and good-fixture rejections likewise need a commit.
# Fixtures run under ulimit+timeout: untrusted terms must never freeze a box.
# Two fixture roots (owner decision 2026-12-07, "fix the gate"): a table row
# whose path starts `local/` is a REPO-COMMITTED fixture under tests/corpora/local
# — used for arena fixtures that the pinned upstream tarball (fixtures.lock,
# round-2026-09) does not ship, so the soundness/completeness controls for a
# known defect can be policed by the gate instead of only by scratch audits.
# Upstream bytes stay upstream: nothing is overlaid into tests/corpora/arena.
# Two lanes (owner decision 2026-11-30): the default lane is 2 GB / 30 s; a
# fixture tagged `slow-ok` is verified in the slow lane, 6 GB / 600 s — the
# owner accepts verification inside that envelope, so no perf work is spent
# shrinking fixtures that already verify there. (Wall raised 300 -> 600 s by
# owner decision 2026-12-01: fueled-chain accepts in 175 s on the local box but
# exceeds 300 s on CI's 2-vCPU ubuntu-latest runner. Ceiling raised 4 GB -> 6 GB
# by owner decision 2026-12-09 (Q19, PLAN part 267): the live-corpus
# fueled-chain bytes peak 3.68-3.73 GB and die at rc=3 under a 4 GB cap. Both
# raises are owner calls, never an agent's; the default lane is untouched.)
set -u
cd "$(dirname "$0")/.." || exit 1
BEAN=_build/default/bean/bean.exe
TABLE=tests/corpora/expected.tsv
[ -x "$BEAN" ] || { echo "corpora-check: build bean first (dune build)"; exit 1; }
[ -f "$TABLE" ] || { echo "corpora-check: missing $TABLE"; exit 1; }

fails=0
while IFS=$'\t' read -r rel want tag; do
  [ -n "$rel" ] || continue
  case "$rel" in
    local/*) f="tests/corpora/$rel" ;;
    *)       f="tests/corpora/arena/$rel" ;;
  esac
  if [ ! -f "$f" ]; then
    echo "corpora-check: MISSING fixture $rel"; fails=$((fails+1)); continue
  fi
  case "$tag" in
    *slow-ok*) ulimit_v=6000000; wall=600 ;;
    *)         ulimit_v=2000000; wall=30  ;;
  esac
  tfile=$(mktemp); t0=$SECONDS
  (ulimit -v $ulimit_v
   /usr/bin/time -f "wall=%e peak=%MkB" timeout $wall "$BEAN" "$f" >/dev/null 2>"$tfile")
  ec=$?
  el=$((SECONDS - t0))
  case $ec in
    0) got=accept ;;
    1) got=reject ;;
    2) got=decline ;;
    *) got=timeout ;;
  esac
  if [ "$got" != "$want" ]; then
    echo "corpora-check: $rel expected=$want got=$got"; fails=$((fails+1))
  fi
  stem=${rel#local/}
  if [ "$got" = accept ] && [ "${stem#bad/}" != "$stem" ] && [ -z "$tag" ]; then
    echo "corpora-check: BAD fixture accepted without gap tag: $rel"
    fails=$((fails+1))
  fi
  # slow-lane fixtures report their measured wall and peak: the numbers a pin is
  # based on must be visible in the gate output, not only in a private log.
  case "$tag" in
    *slow-ok*) echo "corpora-check: $rel got=$got ${el}s $(tail -1 "$tfile")" ;;
  esac
  rm -f "$tfile"
done < "$TABLE"

listed=$(cut -f1 "$TABLE" | sort)
actual=$( { find tests/corpora/arena -name '*.ndjson' | sed 's|^tests/corpora/arena/||'
            find tests/corpora/local -name '*.ndjson' 2>/dev/null | sed 's|^tests/corpora/||'; } | sort)
if [ "$listed" != "$actual" ]; then
  echo "corpora-check: table/fixture-tree mismatch:"
  diff <(echo "$listed") <(echo "$actual") | head -10
  fails=$((fails+1))
fi

total=$(wc -l < "$TABLE")
if [ "$fails" -eq 0 ]; then
  echo "corpora-check: all $total pinned fixtures match"
  exit 0
fi
echo "corpora-check: $fails failure(s)"
exit 1
