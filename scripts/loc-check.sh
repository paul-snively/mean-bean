#!/usr/bin/env bash
# CARRIER ONLY — zero shell logic (owner infrastructure law: shell may only launch one
# binary; no loops, no wc, no arithmetic, no comparisons). The LOC firewall itself is
# the audited OCaml binary locgate/locgate.ml: walls bean tier 760 / kernel 1550 /
# kernel+bean 2000 / kernel+mean 2000, measured on CODE-ONLY text per the owner ruling
# of 2026-12-10 (raw counts reported, not binding). Missing audited sources are a
# violation. Exit codes: 0 green, 1 violation, 2 usage. Requires `dune build` first
# (the landing chain builds before it gates).
exec "$(dirname "$0")/../_build/default/locgate/locgate.exe" "$(dirname "$0")/.."
