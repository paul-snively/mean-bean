#!/usr/bin/env bash
# mean-corpus-sweep.sh — P4 measurement harness (NOT a gate, NOT part of any
# verifier's audited footprint): run mean over the full pinned Arena corpus in
# the same lanes as corpora-check.sh (default 2 GB / 30 s; slow-ok 6 GB / 600 s,
# the ceiling raised from 4 GB by owner decision 2026-12-09, PLAN part 267)
# and report every verdict against bean's expected.tsv pins, with measured
# wall+peak for every fixture. Divergences are findings to investigate, not CI
# failures; exit 0 means "mean reproduced every bean pin".
set -u
cd "$(dirname "$0")/.." || exit 1
MEAN=${MEAN:-_build/default/mean/mean.exe}
TABLE=tests/corpora/expected.tsv
# PART-449 K-ladder support: MEANK=2|4 passes -K; MEANERR=DIR captures each fixture's stderr
# for the line-exact comparison against the k=1 baseline (comparison itself runs in OCaml:
# records/449/tools/stddiff.exe — carrier law: this script only launches and captures).
KARG=(); [ -n "${MEANK:-}" ] && KARG=(-K "$MEANK")
[ -n "${MEANERR:-}" ] && mkdir -p "$MEANERR"
[ -x "$MEAN" ] || { echo "mean-sweep: build first (dune build)"; exit 1; }

fails=0; n=0
while IFS=$'\t' read -r rel want tag; do
  [ -n "$rel" ] || continue
  case "$rel" in
    local/*) f="tests/corpora/$rel" ;;
    *)       f="tests/corpora/arena/$rel" ;;
  esac
  if [ ! -f "$f" ]; then echo "mean-sweep: MISSING fixture $rel"; fails=$((fails+1)); continue; fi
  case "$tag" in
    # PART-449 K-ladder lane policy (PLAN part 355 doctrine: K>1 verdict ladders run on scaled
    # envelopes — each pool domain carries its own instance Env): default 2 GB x K, slow 6 GB x K.
    *slow-ok*) ulimit_v=$((6000000 * ${MEANK:-1})); wall=600 ;;
    *)         ulimit_v=$((2000000 * ${MEANK:-1})); wall=30  ;;
  esac
  tfile=$(mktemp); t0=$SECONDS
  efile=""
  [ -n "${MEANERR:-}" ] && efile="$MEANERR/${rel//\//_}.err"
  (ulimit -v $ulimit_v
   /usr/bin/time -f "wall=%e peak=%MkB" -o "$tfile" timeout $wall "$MEAN" ${KARG+"${KARG[@]}"} "$f" >/dev/null 2>"${efile:-$tfile.err0}")
  ec=$?
  el=$((SECONDS - t0))
  case $ec in
    0) got=accept ;; 1) got=reject ;; 2) got=decline ;; *) got=timeout ;;
  esac
  n=$((n+1))
  echo "mean-sweep: $rel want=$want got=$got ${el}s $(tail -1 "$tfile") tag=${tag:-}"
  if [ "$got" != "$want" ]; then fails=$((fails+1)); fi
  rm -f "$tfile"
done < "$TABLE"

echo "mean-sweep: $n fixtures, $fails divergences from bean pins"
[ "$fails" -eq 0 ]
