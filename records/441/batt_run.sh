#!/bin/zsh
# Carrier-only battery runner: reads conf lines "label timeout argv...", launches one
# process per line with wall-clock timeout, records exit code + wall + stderr head.
# No verification logic: verdicts are raw exit codes.
set -u
conf=$1; log=$2; errdir=$3
mkdir -p "$errdir"
while read -r label tmo rest; do
  [ -z "$label" ] && continue
  start=$SECONDS
  timeout "$tmo" ${=rest} >"$errdir/$label.out" 2>"$errdir/$label.err"
  rc=$?
  wall=$((SECONDS-start))
  echo "$label rc=$rc wall=${wall}s" >> "$log"
done < "$conf"
