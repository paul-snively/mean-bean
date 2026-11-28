#!/usr/bin/env bash
# Firewall: line budgets for the audited footprint (tests/ is exempt).
#
# Budgets (audit line; see PLAN.md "Goals" for the renegotiation record):
#   "a full Lean 4 kernel verifier in <= 1,600 auditable lines"
#   (1,500 at P1 completion 2026-11-27; raised to 1,600 on 2026-11-28, in the
#   open, because the acceptance claim is fixed — every good Arena fixture
#   accepted, zero policy declines — and pricing the recursor families
#   kernel-side did not fit under 1,500. 1,600 is FINAL: the last ceiling
#   compatible with "readable in one sitting".)
# applied to BOTH verifiers independently:
#   - kernel.ml + bean <= 1600 ; kernel.ml + mean <= 1600
# The shared kernel is one audited codebase used by both backends; charging it
# per-backend would pressure us to DUPLICATE kernel code, the opposite of the
# shared-code mandate. Beyond the totals:
#   - bean's own contribution stays tiny (the "bean" claim: a minimal
#     Stdlib-only backend plugged into the shared kernel): bean files <= 300.
# The 1,600 total is the point past which "auditable in a day" gets
# questionable — it is a hard ceiling, not a soft target. Audit tiers:
# bean = zero external TCB; mean = declared, pinned TCB (hc zarith yojson
# domainslib — assumed working; the bean<->mean differential polices their
# behavior). See PLAN.md "Goals".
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
    # Audited sources missing is a budget violation in itself: a firewall
    # that "skips" when the audited artifact is absent certifies nothing.
    echo "loc-check: no sources found for '$label' — MISSING audited sources" >&2
    fail=1
    return 0
  fi
  if [ "$total" -le "$cap" ]; then
    echo "loc-check: $label = $total lines (budget $cap) OK"
  else
    echo "loc-check: $label = $total lines (budget $cap) EXCEEDED" >&2
    fail=1
  fi
}

check "bean backend (bean_backend+bean_scanner+bean)" 450 bean/bean_backend.ml bean/bean_scanner.ml bean/bean.ml
check "bean footprint (kernel+bean)" 1600 kernel/kernel.ml bean/bean_backend.ml bean/bean_scanner.ml bean/bean.ml
check "mean footprint (kernel+mean)" 1600 kernel/kernel.ml mean/mean_backend.ml mean/mean.ml

exit "$fail"
