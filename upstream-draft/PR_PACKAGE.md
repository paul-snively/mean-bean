# lean-kernel-arena submission — PR package (PREPARED, NOT SUBMITTED)

**Owner ruling on file (2026-12-14, PLAN part 422):** submit after the P9f cure lands. It landed
(`main` = `5943ac4d75402e666891f78cae2ad02e4fa798a0`, five-leg gate green locally, CI `49423912719` GREEN) and
both manifests are re-pinned to that rev. This file is the last gate before anything becomes public.

## What would be submitted

`checkers/bean.yaml` and `checkers/mean.yaml` (validated against `schemas/checker.json` from `master`:
`ocaml` is in the `language` enum; every key we use is in the allowed set; `additionalProperties: false`
satisfied; our two `declines:` names match live test names — `tests/perf/magma-list-deep-n36.yaml` and
`tests/perf/magma-list-pair-n21.yaml` both exist there, with their own `timeout:` fields 360 s / 240 s, which the
arena applies instead of our 600 s because the smaller limit wins).

## PR title

Add bean and mean: two independent Lean 4 kernel verifiers in OCaml

## PR body

Two independent re-deriving checkers for the lean4export NDJSON format, neither built on Lean's own kernel.

**bean** — 1,476 audited code-only lines (1,302-line shared kernel functor + a 695-line backend, scanner and
driver), built by a single **bare `ocamlopt -O2` command with no library dependencies at all**: OCaml stdlib
only, so bean adds no TCB. Export-supplied flags (`isUnsafe`, `k`, `is_structure_like`, recursor
`numParams`/`numMotives`/`numFields`, flattened computation rules, hints) are used only to *decline* what bean
does not verify, never to shortcut a judgment: recursor rules, eta-expansions and proof-irrelevance opportunities
are re-derived from the export and compared with what the export claims.

**mean** — the same audited kernel functor over an 812-line tier (Zarith bignums, hash-consing, an index-streaming
scanner sized for the 93M-fragment `grh-compact` export, a shared DAG scheduler, a streaming driver): 2,166 lines
raw / 1,618 code-only. Its dependency surface (`zarith`, `hc`, `yojson`, `domainslib`) is disclosed in the
manifest instead of hidden.

**Corpus.** Both are pinned against this arena's own corpus: `fixtures.lock` pins the `round-2026-09` tests
tarball (sha256 `98a69742…bee0d`) byte-for-byte, plus 30 committed `local/` controls taken from the live test set
with sha256 provenance — 227 pinned rows. At the pinned rev all 227 match in both binaries and in both gate lanes,
and the bean⇄mean differential shows zero divergences.

**Exit codes.** `0` accept, `1` reject, `2` decline, anything else a checker bug; a wall kill is recorded as
`timeout`. Each manifest's `run:` guards the input path so a missing fixture exits 3 (error) rather than being
recorded as a semantic decline — `exit 2` in our checkers also covers "cannot open the file", and the arena cannot
otherwise tell those apart.

**Declared declines.** `perf/magma-list-deep-n36` and `perf/magma-list-pair-n21`: measured here, bean exceeds the
600 s wall on both (600.15 s / 2.11 GB and 600.14 s / 3.00 GB at the pinned rev, 6 GB lane), and Lean 4.36's own
`leanchecker` OOM-panics on them at 4 GB (exit 134). Declaring them records an honest abstention rather than
scoring a wall as a timeout.

**Known limitation, disclosed in both descriptions.** bean interns every expression it builds and recycles each
intern table at 1,000,000 entries, so past that boundary two structurally identical expressions can be different
physical nodes: physical node identity is not a maintained invariant. Judgment is content-based throughout and no
verdict depends on it. This is not hypothetical: at 10,000,000 fuzz runs per family a `whnf-idempotent`
representation churn appeared on the previous head; the pinned rev carries the cure (whnf's stuck sites return the
source expression when nothing foreign is carried, so a stuck whnf stops re-interning) and the same campaign is
now **rc=0, 10/10 PASS** at that depth. The 1,000,000-entry recycle itself stays: it is a deliberate memory bound,
and raising it measurably inflates peak RSS on the largest tests (`perf/magma-list-pair-n7` 1.76 → 3.98 GB), so the
manifests say which choice was made and why.

**Verification at the pinned rev** `5943ac4d75402e666891f78cae2ad02e4fa798a0`: repo CI green (all 227 pinned
verdicts, the bare-`ocamlopt` firewall, the LOC budget — all enforced on-runner by an audited binary), 4 test
suites green, and the 10-family × 10,000,000-run crowbar campaign green. Wall numbers in the manifests are quoted
with their commit, envelope and date; peak RSS is the reproducible quantity (run-to-run wall spread on one machine
measured 3× while peaks held under 1 %).

**Divergence history stated, not buried.** bean's known-divergence ledger (item (b) of its description) records
what was found and fixed — including one class that was once *unsound*: bean accepted two exports that derive
`False` (`bugs/quot-bad-type`, `bugs/inductive-split-all`), caught by running bean against the live corpus with
each export sha256-matched to its published row. Both are fixed and pinned as rejects at the same records and
lines the arena publishes them at.

## Reviewer notes

- bean's `build:` is deliberately one bare `ocamlopt` command — that command *is* the claim, so it should not be
  swapped for a `dune` build in the manifest.
- Both manifests point at the same `url`/`ref`/`rev`; bean is the stdlib-only entrant, mean the dependency-using
  entrant for the heavy tests.
- Timeouts: we declare 600 s; where a test declares a smaller limit, that one wins, and that is what we measured
  against.

## Mechanical steps (not executed)

1. `gh repo fork leanprover/lean-kernel-arena --clone=false` → `paul-snively/lean-kernel-arena`.
2. Branch `add-bean-mean-ocaml` from `master`; add the two YAMLs byte-identical to `upstream-draft/checkers/`.
3. `gh pr create` with the title/body above.
4. Record the PR URL in `PLAN.md` + `upstream-draft/README.md`; DONE then waits on merged-or-declined.
