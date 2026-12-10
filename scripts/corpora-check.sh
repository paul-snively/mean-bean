#!/usr/bin/env bash
# CARRIER ONLY — zero shell logic (owner infrastructure law: shell may only launch one
# binary; no loops, no arithmetic, no comparisons). The corpora gate itself is the audited
# OCaml binary corpcheck/corpcheck.ml (retirement landed 2026-12-10, PLAN part 299):
# 227-pin expected.tsv differential; two lanes baked in (default 2 000 000 kB / 30 s; tags
# containing slow-ok: 6 000 000 kB / 600 s); child-side RLIMIT_AS between fork and execv;
# verdicts from wait4 status only (0/1/2 = accept/reject/decline; signal death or wall kill
# = timeout); bad-accept guard (a bad/* fixture may exit 0 only with a committed gap tag);
# table/fixture-tree cross-check; slow rows print measured wall+peak from wait4 rusage.
# Exit codes: 0 green, 1 failures, 2 usage/precondition (fail closed). Requires `dune build`
# first (the landing chain builds before it gates). Lane budgets and the pin table UNCHANGED.
# History: this was the 92-line shell gate since 2026-11-29; retired per the owner's
# infrastructure order of 2026-12-10 after a line-by-line semantic port audit and a
# 227-row shell-vs-binary differential (all verdicts identical; PLAN parts 297/299).
exec "$(dirname "$0")/../_build/default/corpcheck/corpcheck.exe" "$(dirname "$0")/.." "$@"
