#!/usr/bin/env bash
# Firewall: line budgets for the audited footprint (tests/ is exempt).
#
# Budgets (audit line; see PLAN.md "Goals" for the renegotiation record):
#   "a full Lean 4 kernel verifier in <= 2,200 auditable lines, auditable
#   in a day"
#   (1,500 at P1 completion 2026-11-27; 1,600 briefly on 2026-11-28 when
#   the acceptance claim was fixed — every good Arena fixture accepted,
#   zero policy declines; 2,200 the same day by owner decision, from the
#   measured C-lit footprint floors (kernel+bean diet floor ~1,860-1,900
#   before the remaining roadmap) and the Arena round data (every
#   sub-1,600 entrant falls on indexed recursors). 2,200 is FINAL: past
#   ~2,400 a full Lean kernel verifier stops being one-person-one-day
#   work for a reviewer fluent in CIC and OCaml.)
# applied to BOTH verifiers independently:
#   - kernel.ml + bean <= 2200 ; kernel.ml + mean <= 2200
# The shared kernel is one audited codebase used by both backends; charging it
# per-backend would pressure us to DUPLICATE kernel code, the opposite of the
# shared-code mandate. Composition caps that keep the total honest
# (mechanical, same gate):
#   - kernel.ml <= 1550
#   - bean's own contribution stays tiny (the "bean" claim: a minimal
#     Stdlib-only backend plugged into the shared kernel): bean files <= 760
#     (measured 744 at the verified-Nat increment 2026-11-29: backend 408 +
#     scanner 302 + driver 34; history 300 -> 450 -> 620 -> 760, the last
#     bump 2026-11-29 by owner decision for bean's verified Nat arithmetic —
#     div/mod/gcd/pow/bitwise/shift computed by bean's own decimal-limb Nat
#     module; each step an explicit recorded decision in PLAN.md, never a
#     silent one).
# The 2,200 total is the point past which "auditable in a day" gets
# questionable — it is a hard ceiling, not a soft target. Post-Arena-
# complete ratchet (owner 2026-11-28): when corpora-check is green with
# zero good-fixture declines and zero gap tags, the diet commits land and
# both footprints ratchet 2200 -> 2000. Until then 2200 is the mechanical
# ceiling; diet never precedes features. Audit tiers:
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

check "bean backend (bean_backend+bean_scanner+bean)" 760 bean/bean_backend.ml bean/bean_scanner.ml bean/bean.ml
check "kernel (shared functor)" 1550 kernel/kernel.ml
check "bean footprint (kernel+bean)" 2000 kernel/kernel.ml bean/bean_backend.ml bean/bean_scanner.ml bean/bean.ml
check "mean footprint (kernel+mean)" 2000 kernel/kernel.ml mean/mean_backend.ml mean/mean.ml mean/mean_scanner.ml mean/mean_shared.ml

exit "$fail"
