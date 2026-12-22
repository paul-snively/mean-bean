### Part 442 — **P3.2.0-H CLOSED: THE 4.38 δ LAW, PROOF-IRRELEVANCE AT THE `is_def_eq` ENTRY, KIND-FROM-TAG, AND THE `infer_only` LAW; TWO CONTROLS PINNED** (2026-12-22)

Governing law: the exactness law. Every pin below is DERIVED from a pinned-toolchain measurement
(`elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export`), never chosen. Forensics,
decision trails and the raw captures: `records/442/` (`trace442.md`, `tools/`, `lean438/`,
`captures/` — 48 raw artifacts). Kernel ground truth extracts: `records/442/lean438/`.

**A. The failure being fixed.** §X-h recorded bean/mean FALSE REJECTs on the `List.Perm.pmap`
class: cslib line 606 857, mathlib 450 890, navier-stokes-euler 541 705, against official
ACCEPTs (cslib 184.4 s / 2.51 GB; mathlib 649.2 s / 5.73 GB). Forensics: TWO kernel-law
divergences, both now fixed.

**1. δ law (Lean 4.38).** `has_value() = is_definition()` (`438_declaration.h:235`, consumed by
`is_delta` at `438_type_checker.cpp:568-576`): Theorem and Opaque heads are delta-stuck. bean
unfolded `Definition | Opaque | Theorem` in `const_head` and in `dval` (and accepted an Opaque
body in the `String.ofList` canonical test). All three arms are now `Decl.Definition` only. The
δ gate is global: kernel δ semantics do not vary with export format version (only bean's
hardcoded primitive types did, Part 441). Measured effect: the first failure moves off
`List.Perm.pmap` onto `Multiset.pmap._proof_3` (cslib 607 009, mathlib 451 042, nse 541 871,
identical `argument type mismatch … fn=App/4 arg=Lam/0` signature) — i.e. gap 1 closed, gap 2
exposed.

**2. Proof irrelevance is an ENTRY test in Lean.** `is_def_eq_core` (1246-1266) runs
`quick_is_def_eq` → `Bool.true` reflection → `is_def_eq_proof_irrel` → `whnf_core` →
`lazy_delta`; there is NO proof-irrelevance fallback. bean ran PI last, in the decompose
fallback. With the δ gate alone bean descends through the `Membership.mem` telescope of the
`_proof_3` funext pair and forms a carrier pair official never forms —
`@List α =?= @Quot (List α) (List.Perm α)` (`captures/ms_dbg4.err`, `SC442 args-shortcut-FAIL on
Membership.mem` → `DZ442 stuck L=List R=Quot`). PI now sits at bean's `is_def_eq` loop entry
(and Lean's same-kind quick cases — Lambda/Pi/Sort — are excluded from the probe, matching the
1246-1266 order), and PI is gone from the fallback. 9 `PI442 close` events measured on the
compact control, all on proof spines (`@And.left{}`/`@And.intro` applications differing only in
membership evidence): `captures/dbg_msmin_pi.err`.

**3. Declaration kind comes from the export tag, never from `hints`.** The first gated corpcheck
after legs 1–2 flipped FIVE `tutorial/good` fixtures accept→reject (006_betaReduction,
007_betaReduction2, 055_reduceCtorParam.mk, 118_reduceCtorParamRefl.mk,
119_reduceCtorParamRefl2.mk); pinned `leanchecker` ACCEPTs all five (`captures/gt10_*.err`).
Cause: `handle_def` read `"hints":"opaque"` and built `Decl.Opaque`, which under the correct δ
law is delta-stuck. 4.38 `is_delta` consults only `has_value()`: a `def` carrying opaque hints is
still unfoldable. `bean_scanner.ml` / `mean_scanner.ml` now classify by tag (`axiom` / `thm` /
`opaque` / `def`); all five ACCEPT again.

**4. `infer_only` infers the FUNCTION spine only.** Lean's `infer_app` else-arm
(`438_type_checker.cpp:193-208`) never infers or checks argument types. bean's `io` mode inferred
every argument of every application; combined with the entry-stage PI probe that made 20 003
probes, none of which could fire, on `perf/args-before-unfold-tree` — 128 s of pure cost
(`captures/cnt_args.err`: `CNT defeq=60134 pi=20003 hit=0 miss=20003`). bean now consumes the
codomain directly in io mode: 0.52 s there in the gate lane (Part 441 baseline 0.22 s), and
`perf/loop-unfolded-once-bad` 21.66 s → 6.88 s.

**5. Hints stay unplumbs (perf-only, not verdict-only).** 4.38 uses `ReducibilityHints` to choose
which side to unfold first and to gate the args-eq shortcut
(`is_eqp(*d_t,*d_s) && d_t->get_hints().is_regular()`, `438_type_checker.cpp:1074-1089`); on
shortcut failure Lean unfolds both sides, which is exactly what bean's ungated shortcut does
(`kernel.ml` decompose/lazy_delta fallback chain), and `438_declaration.h:19-30` states the hint
"affects performance only". cslib's closure carries `"hints":"abbrev"` ×182, `{"regular":N}` ×62,
`"hints":"opaque"`; bean discards them. Recorded as a P3.2.0-F-adjacent perf item.

**B. Controls, adjudicated before pinning (the exactness-law order).** Built with
`tools/minim442.ml` (closure minimizer with dense renumbering; `trim442` keeps the `in`/`il`/`ie`
streams verbatim — both bean and the 4.38 loader require dense consecutive streams — so a 318-decl
closure stays 31 MB; `minim442` re-emits it densely: 31 MB → 265 KB / 317 KB):

| control | official 4.38.0-rc1 | bean @ main `4c863bf1` | bean δ-gate only | bean, all four legs |
|---|---|---|---|---|
| `perm442min` 264 856 B (`List.Perm.pmap`) | rc=0 accept 0.06 s | rc=1 reject | rc=0 accept | rc=0 accept 0.05 s |
| `msproof3min` 316 893 B (`Multiset.pmap._proof_3`) | rc=0 accept 0.04 s | rc=1 reject | rc=1 reject (line 6154, leaf `DZ442 stuck L=List R=Quot`) | rc=0 accept 0.07 s |

Per-gap attribution: leg 1 alone closes the first control and NOT the second; legs 1+2 close both.
Vendored byte-identical as `tests/corpora/local/good/bugs/delta442-list-perm-pmap.ndjson`
(`sha256 08a760d4…`) and `…/propirrel442-multiset-pmap.ndjson` (`sha256 a45d2bbe…`), each pinned
`accept` with no gap tag; pinned `leanchecker` re-run on the vendored bytes rc=0 @0.06 s / @0.05 s.
`tests/corpora/expected.tsv` 527 → **529 rows**.

**C. Heavy-corpus supersession of §X-h.** With the fixed kernel the false reject is GONE on all
three exports (bean, slow-ok envelope 6 GB / 600 s: no `List.Perm.pmap` or `_proof_3` diagnostic,
stdout empty, no verdict line at all) and is replaced by a RESOURCE divergence: bean exhausts
memory (`Fatal error: allocation failure during minor GC` — a fatal runtime error, not a raisable
`Out_of_memory`, so bean's exit-3 OOM contract does not engage and the gate class records it as a
timeout):

| export | pre-fix bean | post-fix bean | official 4.38.0-rc1 |
|---|---|---|---|
| cslib (2 754 425 971 B / 48 102 808 lines) | REJECT @27 s | no verdict @284.92 s, peak 5 730 748 kB | ACCEPT 184.4 s / 2.51 GB |
| navier-stokes-euler (1 559 685 706 B / 28 569 038 lines) | REJECT @80 s | no verdict @292.48 s, peak 5 730 188 kB; 8 GB / 900 s probe: still no verdict @328.21 s, peak 7 730 120 kB | DECLINED — blessed class (official renders no verdict either) |
| mathlib (6 744 548 877 B / 118 667 316 lines) | REJECT @16 s | no verdict @157.01 s, peak 5 728 060 kB | ACCEPT 649.2 s / 5.73 GB |

Where the cost is NOT: the plain first 607 012 cslib lines (32 274 901 B), which CONTAIN
`Multiset.pmap._proof_3` (line 607 009), ACCEPT @35.98 s at peak 2 386 012 kB — official-scale
residency. `mean` ACCEPTs the same prefix (rc=0 @73.30 s, peak 1 821 872 kB), so both checkers'
§X-h false rejects are closed there; bean then runs out of memory in the remaining 47.5 M lines. **P3.2.0-H is closed as a verdict gap; cslib and mathlib stay open
as P3.2.0-F resource rows** (official ACCEPTs, bean no verdict — a divergence, not blessed).
First P3.2.0-F task this part names: split environment residency from cache residency at cslib
scale (2 386 012 kB peak against 32 274 901 B of export text ≈ 74×, cache share unmeasured;
`wmap`/`smap`/`cmap` at 2 M entries, `peel_p` at 6 M).

**D. Gates.** `dune build` rc=0; `dune runtest` rc=0 with 65 `[OK]` (4 suites, 7/21/21/16 tests);
locgate rc=0 — bean tier 565/760, kernel 1084/1550, bean footprint 1649/2000, mean footprint
1780/2000 (kernel +3 lines over the Part 441 baseline); purity-check rc=0; ocamlopt-check rc=0;
corpcheck landing run rc=0 in 762.29 s — **all 529 pinned fixtures match** (40 tagged no-verdict
lanes, unchanged). `mean` (shared kernel, scanner fixed identically) reproduces every fixture this
part touched: both new controls rc=0 @0.09 s / @0.11 s and the five `hints`-vs-tag `tutorial/good`
fixtures rc=0.

**E. Perf ledger (gate lanes, Part 441 → Part 442, wall s / peak kB).**
`args-before-unfold-tree` 0.22 → 0.52; `loop-unfolded-once-bad` 21.66 → 6.88;
`local/bad/perf/loop-unfolded-once-bad` 14.88 → 6.76; `magma-string-n4` 8.21 → 10.53;
`magma-string-pair-n9` 9.38 → 10.79; `grind-ring-5` 24.82 → 31.53; `beta-ladder` 7.25 → 10.97;
`magma-list-deep-n21` 61.30 → 59.14; `let-fold` 7.77 → 7.89. Attributed with a same-envelope
sequential differential (bean @ main vs δ-gate-only scratch vs final): on `grind-ring-5` the δ gate
alone costs 1.6× (24–40 s → 63.12 s) because bean can no longer unfold a head Lean 4.38 keeps
delta-stuck; the `infer_only` law pays it back (final 33.51 s, gate lane 31.53 s), landing inside
the pre-fix spread (23.09 / 39.96 / 24.82 s) — box variance is ±40 %, so no net regression is
claimable. The claimable cost is residency: `grind-ring-5` 1 273 584 → 1 553 868 kB (+22 %) at the
same `accept` verdict. All these fixtures stay inside their lanes and match their pins:
P3.2.0-F-adjacent, not verdict gaps. Variance recorded: a contended earlier run reported
grind-ring-5 at 81.78 s / beta-ladder 12.62 s; the landing run ran alone. Both green, verdicts
identical.

**F. Open audit item carried forward (no measured row depends on it yet).** Lean COMMITS a
non-defeq (`l_false`) when `is_prop(infer t)` holds and the type comparison fails; bean treats a
failed PI attempt as "continue to whnf/lazy_delta", i.e. bean is more permissive at that point.
Adjudicate with a fixture before any pin moves.

**G. Roadmap.** **P3.2.0-H CLOSED** (verdict gap). New/heavy resource rows re-tagged to
**P3.2.0-F** (cslib, mathlib no-verdict where official ACCEPTs; hints-unplumbs and the residency
split live there). Remaining: **P-441v** prelude canonicality guard (20 pins flip accept→reject),
**P3.2.0-I** 4.38 loader key validation, P3.2.0-C byte-array literals (21 decline rows),
P3.2.0-G recursor admissibility + OfNat-instance resolution + the 31 false-reject renovation
rules.
