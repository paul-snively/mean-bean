# Part 442 draft — P3.2.0-H landing (PLAN text, to be folded into PLAN.md)

## §X-h supersession (heavy-corpus measurements)

The §X-h rows recorded bean/mean FALSE REJECTs on the `List.Perm.pmap` class in cslib
(line 606857), mathlib (450890) and navier-stokes-euler (541705) against official ACCEPTs.
Part 442 forensics show the class is TWO kernel-law divergences, both fixed here:

1. **δ law (Lean 4.38).** `has_value() = is_definition()` (`438_declaration.h:235`,
   consumed at `438_type_checker.cpp:572`): Theorem and Opaque heads are delta-stuck. bean
   unfolded `Definition | Opaque | Theorem` in `const_head` and `dval`. Gating both arms to
   `Decl.Definition` moves the first failure from `List.Perm.pmap` (line 606857) to
   `Multiset.pmap._proof_3` (cslib line 607009, mathlib 451042, nse 541871 — identical
   `argument type mismatch ... fn=App/4 arg=Lam/0` signature), i.e. it closes gap 1 for
   `List.Perm.pmap` (control `local/good/bugs/delta442-list-perm-pmap.ndjson`).
2. **Proof-irrelevance position.** Lean runs `is_def_eq_proof_irrel` at the ENTRY of
   `is_def_eq_core` (1246-1266), before `whnf_core`/`lazy_delta`; bean ran it last in the
   decompose fallback. With the δ gate alone bean descends into the `Membership.mem`
   telescope of the `_proof_3` funext pair and forms a carrier pair official never forms
   (`@List α =?= @Quot (List α) (List.Perm α)`); the entry-position fix closes those pairs
   on their types (9 measured `PI442 close` events on the compact control) and matches the
   official ACCEPT (control `local/good/bugs/propirrel442-multiset-pmap.ndjson`).

Two supporting law corrections fell out of the corpus sweep (§4a/§4b of `records/442/trace442.md`)
and are part of this landing:

3. **Declaration kind follows the export tag, not `hints`.** `handle_def` used to read
   `"hints":"opaque"` and build `Decl.Opaque`, which under the 4.38 δ law is delta-stuck. Five
   `tutorial/good` fixtures (006_betaReduction, 007_betaReduction2, 055_reduceCtorParam.mk,
   118_reduceCtorParamRefl.mk, 119_reduceCtorParamRefl2.mk) flipped accept→reject until the
   classification followed the tag (`def`/`thm`/`opaque`/`axiom`); pinned leanchecker ACCEPTs
   all five, and they ACCEPT again. Hints order `lazy_delta` in Lean; they never remove a value.
4. **`infer_only` infers the function spine only.** Lean's `infer_app` else-arm
   (type_checker.cpp:193-208) never infers argument types; bean's `io` mode did, and the
   entry-stage PI probe turned that into a 128 s blow-up on `perf/args-before-unfold-tree`
   (measured 20 003 probes, 0 eligible). bean now consumes the codomain directly in io mode:
   0.27 s there, 7.58 s on `perf/loop-unfolded-once-bad` (Part 441 baseline 14.88 s), i.e. the
   fix is net faster than the pre-part state.

ReducibilityHints (`"hints":"abbrev"`, `{"regular":N}`) stay unplumbed: 4.38 uses them to
choose which side to unfold first and to gate the args-eq shortcut
(`is_eqp(*d_t,*d_s) && d_t->get_hints().is_regular()`, `438_type_checker.cpp:1074-1089`),
and on shortcut failure Lean unfolds both sides — bean's ungated shortcut falls back the
same way, so hints are a performance divergence, not a verdict divergence
(`438_declaration.h:19-30`). Recorded as a P3.2.0-F-adjacent perf item.

**Heavy lanes, bean, final build** (envelope `RLIMIT_AS` 6 000 000 kB + `timeout -k 10 600`;
full tables in `records/442/trace442.md` §7). The false rejects are gone on all three — no
`List.Perm.pmap` / `Multiset.pmap._proof_3` diagnostic survives — and what is left on the heavy
exports is a resource gap: bean exhausts memory before it answers
(`Fatal error: allocation failure during minor GC`, a fatal runtime error rather than a raisable
`Out_of_memory`, so the exit-3 OOM contract never engages and the gate class records it as a
timeout).

| export | pre-fix bean | post-fix bean | official 4.38.0-rc1 |
|---|---|---|---|
| cslib (2 754 425 971 B / 48 102 808 lines) | REJECT @27 s | no verdict @284.92 s, peak 5 730 748 kB | ACCEPT 184.4 s / 2.51 GB |
| navier-stokes-euler (1 559 685 706 B / 28 569 038 lines) | REJECT @80 s | no verdict @292.48 s, peak 5 730 188 kB; widened 8 GB / 900 s probe: still no verdict @328.21 s, peak 7 730 120 kB | DECLINED (blessed: official renders no verdict either) |
| mathlib (6 744 548 877 B / 118 667 316 lines) | REJECT @16 s | no verdict @157.01 s, peak 5 728 060 kB | ACCEPT 649.2 s / 5.73 GB |

So **P3.2.0-H is closed as a verdict gap** and the remaining heavy-export divergence is
re-tagged to the resource class: bean answers correctly on the parts of those exports it can be
given — the first 607 012 lines of cslib (which contain `Multiset.pmap._proof_3`) ACCEPT @35.98 s
at peak 2 386 012 kB, official-scale residency — and it runs out of memory in the remaining
47.5 M lines. cslib and mathlib stay open P3.2.0-F rows (official ACCEPTs, bean no-verdict);
navier-stokes-euler is blessed-class on both sides. First P3.2.0-F task named by this part:
split environment residency from memo-cache residency at cslib scale (2.39 GB peak for 32 MB of
export text ≈ 74×, cache share unmeasured).

## §Y addendum (gate pins)

`tests/corpora/expected.tsv` grows 527 → 529 rows: the two Part 442 controls, pins derived
from the measured pinned-toolchain verdicts (`accept`, no gap tag):
```
local/good/bugs/delta442-list-perm-pmap.ndjson	accept	
local/good/bugs/propirrel442-multiset-pmap.ndjson	accept	
```
Both were adjudicated BEFORE pinning (exactness law): pinned `leanchecker` rc=0 @0.06 s /
@0.04 s; `bean @ main 4c863bf1` rc=1; bean with the δ gate only rc=0 / rc=1 (attribution);
post-fix bean rc=0. Full table in `records/442/trace442.md`.

## Tooling note

`tools/minim442.ml` (vendored in `records/442/tools/`) is the closure minimizer with dense
renumbering: `trim442` keeps the `in`/`il`/`ie` streams verbatim (bean and the 4.38 loader
both require dense consecutive streams, bean_scanner:157/171/190), which keeps a 318-decl
closure at 31 MB; `minim442` rewrites the closure with dense indices and remapped
references — 31 MB → 265 KB. It mirrors the export index spaces exactly (name refs
`pre/param/name/all/levelParams/typeName/induct/ctor/ctors`, level refs `us/succ/max/imax`
plus the expr-line `sort` payload, expr refs `fn/arg/type/body/value/struct/rhs`; name 0 =
`""` and level 0 = `Level.zero` are reserved, streams start at 1/1/0) and fails closed on
any unmapped reference.
