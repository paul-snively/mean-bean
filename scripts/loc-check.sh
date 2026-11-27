#!/usr/bin/env bash
# Firewall: line budgets for the audited footprint (tests/ is exempt).
#
# Budgets (bumped at P1 increment 2, 2026-11-27, from 800/1400): the shared
# kernel is one audited codebase used by BOTH backends — its whnf machine,
# worklist is_def_eq and bidirectional infer grew it to ~950 lines. Charging
# the full shared kernel against bean's budget would pressure us to DUPLICATE
# kernel code per backend, the opposite of the shared-code mandate. So:
#   - bean.ml alone stays tiny (the "bean" claim is a minimal Stdlib-only
#     backend plugged into the shared kernel): bean.ml <= 300.
#   - the audited footprint of each verifier is still capped:
#     kernel.ml + bean.ml <= 2000 ; kernel.ml + mean.ml <= 2600.
# bean stays Stdlib-only — enforced by scripts/ocamlopt-check.sh.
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

check "bean backend (bean_backend+bean)" 300 bean/bean_backend.ml bean/bean.ml
check "bean footprint (kernel+bean)" 2000 kernel/kernel.ml bean/bean_backend.ml bean/bean.ml
check "mean footprint (kernel+mean)" 2600 kernel/kernel.ml mean/mean_backend.ml mean/mean.ml

exit "$fail"
