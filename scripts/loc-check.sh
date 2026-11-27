#!/usr/bin/env bash
# Firewall: line budgets for the audited footprint (tests/ is exempt).
# kernel.ml + bean.ml <= 800 ; kernel.ml + mean.ml <= 1400.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail=0

check() {
  local label="$1" cap="$2"
  shift 2
  local total=0 present=0 f n
  for f in "$@"; do
    if [ -f "$root/$f" ]; then
      present=1
      n="$(wc -l < "$root/$f")"
      total=$((total + n))
    fi
  done
  if [ "$present" -eq 0 ]; then
    echo "loc-check: no sources for '$label' yet — skipping"
    return 0
  fi
  if [ "$total" -le "$cap" ]; then
    echo "loc-check: $label = $total lines (budget $cap) OK"
  else
    echo "loc-check: $label = $total lines (budget $cap) EXCEEDED" >&2
    fail=1
  fi
}

check "bean footprint (kernel+bean)" 800 kernel/kernel.ml bean/bean.ml
check "mean footprint (kernel+mean)" 1400 kernel/kernel.ml mean/mean.ml

exit "$fail"
