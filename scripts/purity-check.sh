#!/usr/bin/env bash
# purity-check.sh — audit firewall leg for the no-mutation law (PLAN.md "Design laws",
# owner ruling 2026-12-05: NO MUTATION ANYWHERE in bean, kernel, or mean; the only concurrency
# allowed in audited code is the contracted TCB behind functional APIs — Domainslib promises).
#
# Mechanical definition (immutable-by-construction is legal; mutation is not): a value built by a
# single construction expression and never written again (array, record, tuple, list, persistent
# map/set) is an immutable value. Banned forms below. This leg currently runs in REPORT MODE:
# it prints the inventory and exits 0, so the gate stays honest and green while the redesign
# proceeds. Set PURITY_STRICT=1 (or flip the default at the end of the PLAN "path to
# conformance") to make non-zero counts a gate failure.
#
# The libraries (hc, zarith, yojson, domainslib) are the declared trust base: their internals are
# exempt BY DESIGN, which is the point of choosing them — they do the dirty work behind functional
# APIs where the audit says "assumed working".
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
strict="${PURITY_STRICT:-0}"

# Banned in audited tiers: locks, refs, in-place assignment, mutable containers, hidden memoisers,
# raw domain spawning (concurrency only via Domainslib promises).
PATTERNS='Mutex\.|Condition\.|\bref\b|:=|\bmutable\b|<-|Array\.(set|blit|fill|make|make_blocking)|String\.(blit|set)|Hashtbl\.|\bStack\.|\bQueue\.|\bLazy\.|Atomic\.|Domain\.(spawn|join|run)'

total=0
report() {
  local label="$1" dir="$2"
  local n
  n="$(grep -Eoh "$PATTERNS" "$root/$dir"/*.ml 2>/dev/null | wc -l)"
  total=$((total + n))
  printf 'purity: %-8s occurrences=%s\n' "$label" "$n"
  if [ "$n" -ne 0 ]; then
    grep -En "$PATTERNS" "$root/$dir"/*.ml 2>/dev/null | sed 's/^/    /' | head -n 40
  fi
}

echo "purity-check: mode=$([ "$strict" = 1 ] && echo BLOCKING || echo report)"
report kernel kernel
report bean bean
report mean mean

# PART-449 audit visibility (PLAN 5801-5817): Domainslib. is mean's CONTRACTED concurrency
# vocabulary (declared TCB, exempt like hc/yojson/zarith); the audit leg must SEE its use count.
# kernel+bean must stay 0 (single-threaded tiers).
dl_mean="$(grep -Eoh 'Domainslib\.' "$root/mean"/*.ml 2>/dev/null | wc -l)"
dl_kb="$(grep -Eoh 'Domainslib\.' "$root/kernel"/*.ml "$root/bean"/*.ml 2>/dev/null | wc -l)"
echo "purity: visible  Domainslib. uses: mean=$dl_mean kernel+bean=$dl_kb (expect kernel+bean=0; mean>0 since PART-449)"

echo "purity-check: total audited occurrences=$total"
if [ "$strict" = 1 ] && [ "$total" -ne 0 ]; then
  echo "purity-check: FAIL — the no-mutation law binds bean, kernel and mean; counts must reach 0." >&2
  exit 1
fi
exit 0
