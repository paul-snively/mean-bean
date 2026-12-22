# Part 442 — P3.2.0-H forensics: the pmap-family false rejects

Toolchain for every official measurement below: `~/.elan/bin/elan run
leanprover/lean4:v4.38.0-rc1 leanchecker --from-export FILE` (lean 4.38.0-rc1,
githash `4b0b4e960f459d46bcc702df65fcda065cba602f`, the same
commit the heavy 3.2.0 exports declare). rc semantics: 0 accept, 1 reject, 2 decline,
3 OOM, 124 timeout. bean rc semantics identical. All walls from
`/usr/bin/time -f 'wall=%e s'`, no pipes.

## 1. The failure signature (bean-only, all three heavy exports)

Gated dbg scratch build (`/tmp/opencode/bean_dbg442`, δ gate already Definition-only,
proof irrelevance still in the fallback), full exports:

| export | rc | wall | failing line | message |
|---|---|---|---|---|
| cslib | 1 | 37.31 s | 607009 | `argument type mismatch [dbg442] fn=App/4 arg=Lam/0` |
| mathlib | 1 | 48.10 s | 451042 | `argument type mismatch [dbg442] fn=App/4 arg=Lam/0` |
| navier-stokes-euler | 1 | 59.05 s | 541871 | `argument type mismatch [dbg442] fn=App/4 arg=Lam/0` |

(`probe442/full_*.err`.) The three failing lines resolve to the same declaration name in
each export: `Multiset.pmap._proof_3` (cslib name 46566, type ie 552662, value ie 552762;
mathlib 36626; nse 40562). The `App/4` slot is the 5th argument of an `@funext`
application inside the `_proof_3` body; the pair there is a `Lam ≟ Lam` (hypothesis) pair.

## 2. Root cause 1 — Lean 4.38 δ law: `has_value() = is_definition()`

`438_declaration.h:235` `bool has_value() const { return is_definition(); }`, consumed by
`438_type_checker.cpp:572` `if (info->has_value() && length(const_levels(f)) ==
info->get_num_lparams())`. Theorems and opaques are delta-stuck in 4.38 (4.36 unfolded
theorems; the `has_value(bool allow_opaque)` variant has no call site inside `src/kernel/`).
bean unfolded `Definition | Opaque | Theorem` at `const_head` (kernel.ml:757) and `dval`
(kernel.ml:887).

Attribution control `perm442min.ndjson` (root decl `List.Perm.pmap`, cslib name 46547):
the δ gate alone (proof irrelevance still in the fallback) already ACCEPTs it.

## 3. Root cause 2 — proof irrelevance is an ENTRY test in Lean, a fallback in bean

`is_def_eq_core` order (4.38 `type_checker.cpp:1246-1266`): `quick_is_def_eq` → Bool.true
reflection → `is_def_eq_proof_irrel` (980: infer `t`'s type; if it is a Prop the pair is
defeq exactly when their types are) → `whnf_core` → `lazy_delta_reduction`. bean ran
`proof_irrel` only in the decompose fallback (kernel.ml:955) after lazy_delta/congruence.

Decision trail on the trimmed reproducer `msproof3.ndjson` (dbg442, δ gate only; full dump
`probe442/ms_dbg4.err`): the membership telescope is compared argument-by-argument, the
args-eq shortcut fails on `Membership.mem`, both sides unfold, and bean forms a pair
official never forms:

```
SC442 args-shortcut-FAIL on Membership.mem
  L=(((((@Membership.mem{u_1,u_1} @ #6) @ (@List{u_1} @ #6)) @ (@List.instMembership{u_1} @ #6)) @ #1) @ FV2367:e@7)
  R=(((((@Membership.mem{u_1,u_1} @ #6) @ (@Multiset{u_1} @ #6)) @ (@Multiset.instMembership{u_1} @ #6)) @ (((@Quot.mk{succ(u_1)} @ (@List{u_1} @ #6)) @ …) @ #1)) @ FV2367:e@7)
UD442 unfold-both Membership.mem
…
DZ442 stuck L=List R=Quot
  L=(@List{u_1} @ #6)
  R=((@Quot{succ(u_1)} @ (@List{u_1} @ #6)) @ ((@Setoid.r{succ(u_1)} @ (@List{u_1} @ #6)) @ (@List.isSetoid{u_1} @ #6)))
```

With the entry-position fix (`PI_ENTRY=1` in the scratch build) the same run ACCEPTs and
the closing pairs are proof applications whose types are the membership propositions — 9
`PI442 close` events (`probe442/dbg_msmin_pi.err` on `msproof3min.ndjson`), the first a
pair of `@And.left` spines differing only in the membership-evidence argument:

```
PI442 close
  L=(((@And.left{} @ (#6 @ FV600:e@9)) @ (pi #8 . (pi (((((@Membership.mem{u_1,u_1} @ #9) @ (@List{u_1} @ #9)) @ (@List.instMembership{u_1} @ #9)) @ FV601:e@10) @ #0) . (#8 @ #1)))) @ …)
  R=(((@And.left{} @ (#6 @ FV600:e@9)) @ (pi #8 . (pi (((((@Membership.mem{u_1,u_1} @ #9) @ (@List{u_1} @ #9)) @ (@List.instMembership{u_1} @ #9)) @ FV602:e@10) @ #0) . (#8 @ #1)))) @ …)
```

bean's `proof_irrel` stays capped (depth 2 + open-frame re-entry); Lean caps by its
recursion-depth guard. Lean *commits* to `l_false` when `is_prop(infer t)` holds and the
type comparison fails; bean treats a false PI attempt as "continue" — recorded as an
open audit item (no corpus row depends on it in the 527-pin sweep measured for this part).

Hints (`"hints":"abbrev"`, `"hints":{"regular":N}`, `"hints":"opaque"`) remain UNPLUMBED.
Lean 4.38 `lazy_delta_reduction_step` (1047-1100) uses them only to pick which side to
unfold, and the args-eq shortcut fires only for `is_eqp(*d_t,*d_s) &&
d_t->get_hints().is_regular()`; on shortcut failure Lean unfolds both sides — bean's
ungated shortcut falls back the same way (kernel.ml:905), so hints are a
performance divergence, not a verdict divergence (declaration.h:19-30 "the hint only
affects performance"). Recorded for the perf lane, not fixed here.

## 4. Corpus fallout and the two laws it exposed

First gated corpcheck run (δ gate + entry PI, before the fixes below): 10 failures — 5 verdict
mismatches and 5 lane timeouts. Two independent causes, both measured against the pinned
toolchain before any pin was touched.

**4a. Declaration kind comes from the export tag, not from `hints`.** All five verdict flips
were `tutorial/good/{006_betaReduction, 007_betaReduction2, 055_reduceCtorParam.mk,
118_reduceCtorParamRefl.mk, 119_reduceCtorParamRefl2.mk}`: pinned leanchecker ACCEPTs every
one (rc=0, re-measured 2026-12-22) while the gated bean REJECTed them. Their exports carry
`def` lines with `"hints":"opaque"`, and `handle_def` classified any such line as
`Decl.Opaque` — which the new δ gate then made delta-stuck. 4.38 `is_delta`
(type_checker.cpp:568-576) tests only `info->has_value()`, i.e. `is_definition()`: a `def`
with opaque hints is still unfoldable (hints only order `lazy_delta` and gate the args-eq
shortcut). Classification now follows the tag: `axiom`/`thm`/`opaque`/`def` (bean_scanner.ml,
mean_scanner.ml). With that fix all five ACCEPT again and all five lanes pass.

**4b. `infer_only` must not descend into arguments.** The lane blow-ups
(`perf/args-before-unfold-tree` 128.75 s, `perf/loop-unfolded-once-bad` 63.62 s,
`perf/magma-string-n4` 21.28 s, `perf/magma-string-pair-n9` 22.52 s) came from the entry-stage
PI probe: bean's `infer` in `infer_only` mode still inferred the type of every ARGUMENT of
every application, while Lean's `infer_app` infer_only branch (type_checker.cpp:190-205)
infers the function spine only and instantiates codomains. Counter build (scratch tree, no
behavior change) on `args-before-unfold-tree`: `defeq=60134 pi=20003 hit=0 miss=20003` —
20 003 probes, none of which can fire, paid 128 s. Mirroring Lean's branch:

| fixture | official rc | bean δ-gate only (PI fallback) | bean PI entry (descent) | bean PI entry + infer_only law |
|---|---|---|---|---|
| perf/args-before-unfold-tree | 0 | 0.20 s | 128.75 s | 0.27 s |
| perf/loop-unfolded-once-bad | 1 | 22.71 s | 63.62 s | 7.58 s |
| perf/magma-string-n4 | 0 (bean gap-false-reject) | 8.38 s | 21.28 s | 11.46 s |
| perf/let-fold | 0 | 8.05 s | 8.22 s | 8.39 s |

Same-kind gating (Lean's `quick_is_def_eq` deciding Lambda/Pi/Sort pairs before PI) was also
measured: it is faithful but not the cure (130.88 s → 128.75 s), so it is kept as an ordering
correction only.

## 5. Controls (built with `tools/minim442.ml`, adjudicated before pinning)

`trim442` closes the declaration closure but keeps the `in`/`il`/`ie` streams verbatim, so
its output stays ~31 MB; the streams must stay dense (bean_scanner:157/171/190 "index out
of order"; the pinned 4.38 loader rejects sparse streams the same way), so `minim442`
re-emits the closure with dense indices — 31 MB → 265 KB / 317 KB.

| control | bytes | official 4.38.0-rc1 | bean @ main `4c863bf1` | bean δ-gate only | bean + both fixes |
|---|---|---|---|---|---|
| `perm442min.ndjson` (`List.Perm.pmap` class) | 264 856 | rc=0 accept, 0.06 s | rc=1 reject, 0.05 s | rc=0 accept | rc=0 accept, 0.08 s |
| `msproof3min.ndjson` (`Multiset.pmap._proof_3` class) | 316 893 | rc=0 accept, 0.04 s | rc=1 reject, 0.06 s | rc=1 reject (fails at line 6154, `fn=App/4 arg=Lam/0`, leaf `DZ442 stuck L=List R=Quot`) | rc=0 accept, 0.10 s |
| `perm442.ndjson` (uncompacted closure) | 31 440 572 | rc=0 accept, 0.19 s | rc=1 reject, 1.38 s | — | rc=0 accept, 1.51 s |
| `msproof3.ndjson` (uncompacted closure) | 31 451 931 | rc=0 accept, 0.16 s | rc=1 reject, 1.37 s | — | rc=0 accept, 1.45 s |

Both compact controls are vendored (exact byte-for-byte copies of the probe artifacts) as
`tests/corpora/local/good/bugs/delta442-list-perm-pmap.ndjson` and
`tests/corpora/local/good/bugs/propirrel442-multiset-pmap.ndjson`, each pinned `accept` with
no gap tag: the pins are the measured official verdicts, and both were adjudicated on the
pinned toolchain BEFORE the pin was written (exactness law). The names carry the part number
because the two gaps are separate laws (δ law / entry-PI law) that need separate attribution —
the δ-gate-only build already ACCEPTs the first and still REJECTs the second.

Pin derivation re-verified on the VENDORED bytes (2026-12-22, pinned toolchain):
`sha256 08a760d4b3a80a6ee54cbc66…` / `a45d2bbe645809b26a87b040…` — identical to the adjudicated
probe artifacts — pinned `leanchecker --from-export` rc=0 @0.06 s and rc=0 @0.05 s. Pins `accept`.

## 6. Gates with the final build (all legs, 2026-12-22)

| leg | command | result |
|---|---|---|
| build | `dune build` | rc=0 |
| tests | `dune runtest` | rc=0, 65 `[OK]` (suites 7/21/21/16 tests) — same as the Part 441 baseline |
| locgate | `./scripts/loc-check.sh` | rc=0: bean tier 565/760, kernel 1084/1550, bean footprint 1649/2000, mean footprint 1780/2000 (kernel +3 lines vs the Part 441 baseline 1081) |
| purity | `./scripts/purity-check.sh` | rc=0 |
| ocamlopt | `./scripts/ocamlopt-check.sh` | rc=0 |
| corpcheck | `./scripts/corpora-check.sh --ledger …/corpcheck442_ledger.tsv` | rc=0, `corpcheck: all 527 pinned fixtures match` (ledger 528 lines = header + 527) |

`mean` reproduces every fixture this part touched (`mean.exe`, same build): the two new controls
rc=0 @0.09 s / @0.11 s, and the five `tutorial/good` fixtures whose `hints`-vs-tag
classification §4a fixed all rc=0 @0.00 s.

Two gated corpcheck runs with the final build: `corpcheck442` (527-row table, before the two
new pins were vendored) and `corpcheck442b` (the landing run, 529 rows, rc=0 in 762.29 s,
`corpcheck: all 529 pinned fixtures match`, 40 tagged no-verdict lanes, unchanged). Its two new
rows are `local/good/bugs/delta442-list-perm-pmap.ndjson accept accept default 0.06 16600` and
`local/good/bugs/propirrel442-multiset-pmap.ndjson accept accept default 0.08 18924`.

Perf rows the kernel changes moved, measured in the gate lanes. Baseline column = Part 441
gate ledger (`records/441/corpcheck441b_ledger.tsv`, same lanes); Part 442 column = the landing
ledger `/tmp/opencode/run442/corpcheck442b_ledger.tsv`. Wall s / peak kB:

| fixture | pin | Part 441 | Part 442 |
|---|---|---|---|
| perf/args-before-unfold-tree | accept | 0.22 / 56 252 | 0.52 / 63 472 |
| perf/loop-unfolded-once-bad | reject | 21.66 / 1 020 976 | 6.88 / 671 284 |
| local/bad/perf/loop-unfolded-once-bad | reject | 14.88 / 996 176 | 6.76 / 672 696 |
| perf/magma-string-n4 | reject (gap-false-reject) | 8.21 / 641 320 | 10.53 / 728 448 |
| perf/magma-string-pair-n9 | reject (gap-false-reject) | 9.38 / 750 024 | 10.79 / 772 776 |
| perf/grind-ring-5 | accept | 24.82 / 1 273 180 | 31.53 / 1 553 832 |
| perf/beta-ladder | accept | 7.25 / 1 263 616 | 10.97 / 1 263 164 |
| perf/magma-list-deep-n21 | accept | 61.30 / 1 612 644 | 59.14 / 1 581 720 |
| perf/let-fold | accept | 7.77 / 794 288 | 7.89 / 801 820 |

Variance note (recorded, not smoothed): the earlier `corpcheck442` run reported grind-ring-5 at
81.78 s and beta-ladder at 12.62 s; that run overlapped a heavy-export bean process on the box.
The landing run ran alone. Both runs green, all verdicts identical.

**Attribution of the `grind-ring-5` / `beta-ladder` movement** (same machine, same envelope
`RLIMIT_AS 6 000 000 kB` + `timeout -k 10 600`, runs sequential; wall s / peak kB):
| build | grind-ring-5 | beta-ladder |
|---|---|---|
| pre-fix, main `4c863bf1` (`/tmp/opencode/bean_pre442`) | 39.96 / 1 273 584; repeat 23.09 | 15.01 / 1 264 164 |
| delta gate + tag classification, PI kept in the FALLBACK (`/tmp/opencode/bean_v1`) | 63.12 / 1 272 260 | 23.81 / 1 263 668 |
| final build (all four legs) | 33.51 / 1 553 868 (gate lane 31.53) | 7.23 / 1 263 772 (gate lane 10.97) |

The delta gate by itself is a real cost: 1.6x on both fixtures, because bean can no longer unfold a
head Lean 4.38 keeps delta-stuck and must run the congruence/recursor path instead. The
`infer_only` law pays it back, and the post-fix walls land INSIDE the pre-fix spread: grind-ring-5
measured 23.09 s and 39.96 s here and 24.82 s in the Part 441 ledger; beta-ladder 15.01 s here and
7.25 s there. Run-to-run variance on this box is roughly +/-40 %, so no NET regression is
claimable in either direction from these fixtures. What IS claimable: residency on grind-ring-5
rose 1 273 584 to 1 553 868 kB (+22 %) at the same verdict (`accept`) - the only measured memory
cost of the correctness fix inside the gate corpus. Both fixtures stay inside the slow-ok lane and
both still match their pins, so this is a P3.2.0-F-adjacent item, not a verdict gap.

## 7. Heavy-corpus lanes with the final build (bean)

Envelope: child-side `RLIMIT_AS = 6 000 000 kB` + `timeout -k 10 600` (the gate's slow-ok
envelope), `/usr/bin/time` for wall and peak RSS, rc read without a pipe. Bean lanes on the
three exports of §X-h, final build (`_build/default/bean/bean.exe`):

| export | bytes | Part 441 bean (pre-fix) | Part 442 bean | official 4.38.0-rc1 |
|---|---|---|---|---|
| cslib | 2 754 425 971 | REJECT @27 s at `List.Perm.pmap` (line 606 857) | **no verdict**: signal 6 (SIGABRT) @284.92 s, peak 5 730 748 kB (envelope hit) | ACCEPT 184.4 s / 2.51 GB |
| navier-stokes-euler | 1 559 685 706 | REJECT @80 s at line 541 705 | **no verdict**: signal 6 @292.48 s, peak 5 730 188 kB | DECLINED (board outcome accept) |
| mathlib | 6 744 548 877 | REJECT @16 s at line 450 890 | **no verdict**: signal 6 @157.01 s, peak 5 728 060 kB | ACCEPT 649.2 s / 5.73 GB |

The FALSE REJECT is gone in all three: no `List.Perm.pmap` / `Multiset.pmap._proof_3` diagnostic
is emitted any more (stdout empty; stderr carries only `Fatal error: allocation failure during
minor GC` + the `timeout` core-dump note + the `/usr/bin/time` line — no bean verdict line).
What replaces it is a RESOURCE gap: bean exhausts the 6 GB envelope. Note the crash class
precisely: an OCaml minor-heap exhaustion is a *fatal* runtime error, not a raisable
`Out_of_memory`, so bean's exit-3 OOM contract does not engage — the process dies by signal and
the gate class would record it as a timeout (no verdict). That is still a divergence from the
pinned official verdicts on cslib and mathlib (official ACCEPTs), so it stays an open gap —
moved from the soundness class (`gap-false-reject`) to the resource class (P3.2.0-F), not blessed.

Widened-envelope probe (diagnostic, envelope stated explicitly: `RLIMIT_AS = 8 000 000 kB` +
`timeout -k 10 900`): navier-stokes-euler still dies the same way — signal 6,
`Fatal error: allocation failure during minor GC`, @328.21 s, peak 7 730 120 kB. So the gap is
not an artifact of the 6 GB lane: 33 % more memory does not reach a verdict on an export official
declines in its own harness too. That makes nse the BLESSED half of the trio (official renders no
verdict there either), while cslib and mathlib remain genuine divergences (official ACCEPTs, bean
never answers).

Where the memory goes is localized by a prefix probe: `cslib_trunc442b.ndjson` — the plain
first 607 012 lines of cslib (32 274 901 B; cslib totals 48 102 808 lines), which CONTAINS
`Multiset.pmap._proof_3` at line 607 009 — bean ACCEPTs @35.98 s at peak 2 386 012 kB, i.e.
official-scale residency (official's full-cslib peak was 2.51 GB). The unbounded growth
therefore happens in cslib's remaining 47.5 M lines, not in the `pmap` region the fix touched.
`mean` on the same prefix (same envelope, same build tree): rc=0 ACCEPT @73.30 s, peak
1 821 872 kB — mean's §X-h false reject is closed on this prefix too (2.0x bean's wall, 24 %
LOWER peak than bean).
The `infer_only` law is visible here too: the same prefix cost 59.30 s / 58.62 s with the
intermediate (δ + entry-PI) build and 35.98 s with the final one. Residency ratio at that point:
2 386 012 kB peak against 32 274 901 B of export text ≈ 74×. That figure mixes environment
residency with the memo caps (`wmap`/`smap`/`cmap` 2 M entries each, `peel_p` 6 M, defeq maps at
`memo_cap`); the split between "holding the environment" and "holding caches" is NOT measured
here, and splitting it is the first task of P3.2.0-F at cslib scale.

The uncompacted controls re-measured with the final build: `perm442.ndjson` rc=0 @1.44 s peak
162 124 kB; `msproof3.ndjson` rc=0 @1.46 s peak 164 796 kB.

## 8. Landing

Landed on `main` = `2bf57584c1729d86cb740d3c85078d5854c5bfec` (jj change `wqskqrtt`), pushed to
`origin` 2026-12-22, parent `4c863bf14048` (Part 441). Legs, in landing order, all green on the
committed tree: `dune build` rc=0 → `dune runtest` rc=0 (65 `[OK]`) → locgate rc=0 →
purity-check rc=0 → ocamlopt-check rc=0 → corpcheck rc=0 (529/529, 762.29 s). PLAN: Part 442
section inserted; §X-h superseded in place; roadmap line updated (P3.2.0-H closed, heavy
no-verdict rows re-tagged to P3.2.0-F).

Still open after this part (unchanged owner gates): **P-441v** prelude canonicality guard (Arena
resubmission stays gated on it AND on owner authorization), **P3.2.0-I** 4.38 loader key
validation, **P3.2.0-C** byte-array literals, **P3.2.0-G** recursor admissibility + OfNat
resolution + renovation rules, **P3.2.0-F** kernel-evaluator redesign — now carrying the cslib and
mathlib no-verdict lanes and the residency/cache split as its first measured task.
