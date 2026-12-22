# Trace 443 — P-441v prelude canonicality guard (owner ruling 2026-12-22, part 441 §V(e))

Mandate: bean/mean validate the export's prelude before enabling the built-in literal folds, so
every `bad-prelude/*` mutant REJECTS; the 20 fixtures where the pinned official measures an accept
become the blessed divergence class. Carrier law honored: every verdict below is an exit code read
without pipes; all census/probe logic is OCaml (`tools/canon443.ml`).

## 1. Forensics — what the exports actually contain (canon443)

`tools/canon443.ml` decodes an export and dumps, per target name, the declaration kind, levelParams,
hints, safety, type tree and value tree. Ground truth: the board's own 4.38.0-rc1 prelude export
(`tests/corpora/arena/init-prelude.ndjson`), full dump `captures/canon443_init.txt`:

- `Nat` inductive `Sort (succ 0)`, ctors exactly `[Nat.zero : Nat, Nat.succ : Π n : Nat. Nat]`;
  `Bool` two ctors `[Bool.false, Bool.true]`; `String` one ctor `String.ofByteArray` (2 fields).
- Canonical op bodies all have δ-reducible heads: `Nat.add/mul/sub/pow/beq/ble` head on `Nat.brecOn`
  (a def, hints abbrev), `Nat.mod` on `Nat.mod.match_1`, `Nat.div` on `dite`.
- Fold-surface names declared in the export: exactly `add/mul/sub/pow/mod/div/beq/ble` + `zero/succ`;
  `gcd/land/lor/xor/shiftLeft/shiftRight` are NOT declarations there (gate None→true, matching
  official name-keyed reduce_nat).

Per-mutant dumps (each mutant's deviation: kind swap, Prop sort, ctor renames/order/arity, forged
trivial bodies) are in `census443.md` §3, all read from canon443 output.

## 2. Official re-measurement (pinned v4.38.0-rc1 leanchecker)

`elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export FILE`, rc read without pipes:
`census443_official.txt` — 20 accepts / 6 rejects, identical to part 441 §Q. Rejection messages for
the 6 captured in `captures/off443_*.out` (leanchecker writes the verdict line to stdout).

## 3. The gate (kernel/kernel.ml, shared kernel ⇒ bean and mean)

Two gates, placed at the two places bean's hidden machinery outranks the export:

1. **Fold gate** at the whnf name-keyed fold site (`B.nat_arity` arm): when a fold-table name meets
   all-literal args, fold the built-in only when `fold_canonical env n` — UNDECLARED (official does the
   same), a Constructor of a canonical `Nat`, or a Definition whose post-binder body head is
   δ-reducible (`Definition`/`Recursor` const, or an App/Proj/Let head). **A contradicting declaration
   REJECTS at the fold site** — see §4a for why it may not fall back to delta.
2. **Literal gate** at the kernel infer `B.Other` arm: a `natVal`/`strVal` node is typed by the bare
   `Nat`/`String` const only when the export's `Nat`/`String` is the canonical inductive
   (`nat_canonical` / `string_canonical` — kind, `Sort (succ 0)`, no level params/params/indices,
   exact ctor names/order/arity). A literal whose type is provably broken in that export REJECTS
   (`Nat literal: the export's Nat is not the canonical prelude Nat`).

Shape helpers: `sort_is_type` (universe-level equality to `Type` via `Level.leq` both ways — no
arithmetic on the level tree), `const_is`, `binder_shape` (ctor types are Pi telescopes; `peel`
splits only App elims, so binders must be walked — first-draft bug: `peel` returned the ctor type
with 0 elims and the shape test failed on canonical preludes).

## 4. Verdicts (bean and mean, final build)

`census443_beanmean.txt`: **26/26 reject in bean AND mean** (rc=1, no lane widening). Rejection
routes: 11 fold-site rejects (`non-canonical prelude: Nat.X is not the canonical prelude declaration`,
`nat-add-native` included), 1 infer reject (forged-bool-swapped-beq-false, `body type mismatch` @184 —
its fold condition never fires with literal args), 9 Nat literal-gate, 2 String literal-gate, 2
quot-reserved (P-441q), 2 unsafe-safety (pre-existing). Official re-measured 20 accept / 6 reject →
the 20 official-accept rows are the blessed divergence class (tag
`prelude-canonicality-policy(P-441v;owner-ruling-2026-12-22)`); pins flipped accept→reject.

## 4a. The design iteration: corpcheck run 1 caught a soundness-side divergence

First gate draft made the fold gate merely LOSE the shortcut (delta then follows the export's own
body). corpcheck run 1 (24 failures, ledger `/tmp/opencode/run443/corpcheck443_ledger.tsv`) reported
`local/bad/bugs/nat-add-lie-consistent.ndjson expected=reject got=accept` — bean ACCEPTING a BAD
fixture. The fixture: `Nat.add := λx y. lit 0` + `rfl : Nat.add 123456789 987654321 = OfNat 0` — a lie
consistent with the forged body. Pinned official: **rc=1 REJECT** (measured twice; official's
name-keyed `reduce_nat` computes the true sum 1111111110 ≠ 0 and never consults the export body for
(name, literals) applications). bean-accept/official-reject is not in the blessed class — it is the
soundness side. Fix: the fold site REJECTS on a contradicting declaration instead of delta-falling
back; the class is then excluded structurally (census443.md §2). Controls after the fix
(`/tmp/opencode/run443/controls443.txt`, bean/mean): lie-consistent reject(1)/reject — matches
official; lie-accepted reject/reject — official reject (loader), gap closed; open-core-proof
reject via dense-index (unchanged); open-lie-proof reject; log2 family accept/accept/reject
(untouched); init-prelude accept/accept; nat-add-native reject @170.

## 5. Ledger flips (measurement-derived)

`expected.tsv` (pre-flip copy: `/tmp/opencode/run443/expected.tsv.pre443`): 21 rows flipped
accept→reject — the 20 blessed bad-prelude rows (tags already carried
`prelude-canonicality-policy(P-441v;owner-ruling-2026-12-22)`) plus
`local/good/bugs/nat-add-lie-accepted`, retagged
`prelude-canonicality-policy(P-441v;was-accepted-only-via-ungated-fold;official-measured-reject-2026-12-22)`
(its old accept was a bean-only gap: bean folded the built-in over the forged `Nat.add` while the
official measured rc=1 loader reject; P-441v closes the gap as a side effect). `nat-add-lie-consistent`
keeps its reject pin — the fixture stays reject, now for the mirror reason (§4a). Corpcheck run 1
against the old table: 24 failures = the 21 flips + lie-consistent (soundness finding, fixed in §4a) +
`perf/magma-string-n4` timeout (wall inflation: beta-ladder 7.25→28.47 s, grind-ring-5 24.82→66.22 s in
that run — my runtest/canon443/official measurements overlapped it; Part 442 variance law). Corpcheck
run 2 (final build + flipped table, machine otherwise idle): **all 529 pinned fixtures match**, rc=0,
832.44 s (`captures/corpcheck443_run2.log` + `corpcheck443_run2_ledger.tsv`; run 1 pair also kept).
Mean sweep vs the flipped table (`scripts/mean-corpus-sweep.sh`, mean-only, solo): **529 fixtures, 0
divergences** rc=0, 827.87 s (`captures/mean443_sweep.log`).

## 6. Gates (final tree)

runtest rc=0 (69 suites, `dune runtest --force`); locgate GREEN: kernel 1129/1550 code-only (gate
block ≈ +45 lines), bean tier 565/760, bean footprint 1694/2000, mean footprint 1825/2000; purity
rc=0 (gate block uses no refs/assignments — pure functions only); ocamlopt-check GREEN (bare-ocamlopt
bean binary 3 526 008 B).

## 7. Perf lanes (the fold shortcut must survive canonical preludes)

Solo, final build, slow-ok envelope (`ulimit -v 6000000` + `timeout -k 10 600`), one process at a
time (wall s / peak kB):

| lane | this part | Part 442 solo baseline |
|---|---|---|
| perf/grind-ring-5 | 33.38 / 1 554 212; repeat 33.32 / 1 555 184 | 33.51 / 1 553 868 |
| perf/beta-ladder | 7.15 / 1 263 164 | 7.23 / 1 263 772 |
| perf/magma-string-n4 (corpcheck lane) | 10.55 / 730 904 | 8.21 / 641 320 |
| perf/magma-list-deep-n21 (corpcheck lane) | 59.45 / 1 581 612 | 61.30 / 1 612 644 |
| cslib prefix `cslib_trunc442b` bean | rc=0 33.61 / 2 343 400 | rc=0 35.98 / 2 386 012 |
| cslib prefix `cslib_trunc442b` mean | rc=0 47.10 / 1 809 264 | rc=0 73.30 / 1 821 872 |

No regression claimable in any direction; the gate's added `Env.lookup` + head walk per fold is under
box noise (±40 % variance law, Part 442). The sweep-time walls in corpcheck run 2 (grind 65.21 s, beta
25.22 s) sit inside the recorded sweep variance band and are reported as such.

## 8. Divergence record

Blessed class (bean reject / official accept), 20 rows — all accepts of `census443_official.txt`:
forged-nat-{beq,div,gcd,land,mod,mul,pow,shiftleft,sub,xor}-false, nat-add-native, nat-as-axiom-lit,
nat-as-def-lit, nat-in-prop-lit, nat-one-ctor-lit, nat-swapped-ctor-order-lit,
nat-wrong-ctor-names-lit, nat-zero-ctors-lit, str-empty-type-lit, str-wrong-ctor-lit — each pinned
reject with `prelude-canonicality-policy(P-441v;owner-ruling-2026-12-22)`. Exact rejects (bean matches
official rc=1): forged-bool-swapped-beq-false, forged-quot-def-prereq, forged-quot-mk-axiom-prereq,
nat-univ-poly-lit, unsafe-nat-false, unsafe-string-false, plus the controls lie-consistent /
open-core-proof / open-lie-proof. Gap closed: `local/good/bugs/nat-add-lie-accepted` (§4a, §5).
No bean-accept/official-reject divergence exists on any measured fixture (§4a structural exclusion).

## 9. Landed

`main` = `f7fd4fb43aba3b912e3b64df1a5d553b28fa9b90` (jj `zxymkwwm`), parent `fff08f4db0b6` (Part 442
tip), pushed to origin 2026-12-22. Working tree at landing: kernel gate block + fold-site/literal
sites in `kernel/kernel.ml`, flipped `tests/corpora/expected.tsv` (21 rows), PLAN Part 443 section,
this record (`records/443/`: trace, census ×3, tools/canon443.ml, captures/ — 47 artifacts incl.
README).
