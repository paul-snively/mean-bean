### Part 443 — **P-441v LANDED: PRELUDE CANONICALITY GUARD; ALL 26 `bad-prelude/*` REJECT; 21 PINS FLIP; THE SOUNDNESS SIDE CLOSED BY MEASUREMENT** (2026-12-22)

Governing law: the exactness law. Every pin flip below is DERIVED from measurements on this part's
build plus the pinned-toolchain re-measurement of the class
(`elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export`, `records/443/census443_official.txt`
— 20 accepts / 6 rejects, identical to part 441 §Q). Forensics and captures: `records/443/`
(`trace443.md`, `census443.md`, `census443_beanmean.txt`, `tools/canon443.ml`, `captures/`).

**A. Mandate (owner ruling, part 441 §V(e), 2026-12-22).** bean/mean canonically validate the export's
prelude before enabling the built-in literal machinery, so every `bad-prelude/*` mutant REJECTS; the 20
fixtures where the pinned official measures an ACCEPT are the blessed divergence class under this
ruling; pins carry `prelude-canonicality-policy(P-441v;owner-ruling-2026-12-22)` and flip accept→reject.

**B. Forensics (`tools/canon443.ml`, OCaml export analyzer).** Canonical shapes pinned from the board's
own 4.38.0-rc1 prelude export (`init-prelude.ndjson`; dump `captures/canon443_init.txt`): `Nat` =
inductive `Sort (succ 0)`, ctors exactly `[Nat.zero : Nat, Nat.succ : Π n : Nat. Nat]` in export order;
`String` = inductive `Sort (succ 0)`, exactly one ctor `String.ofByteArray` (2 fields); canonical op
bodies all have δ-reducible heads (`Nat.add/mul/sub/pow/beq/ble` on `Nat.brecOn`, `Nat.mod` on
`Nat.mod.match_1`, `Nat.div` on `dite`). Measured scope: the 4.38 init-prelude export DECLARES only
those 8 op names + the ctors; `Nat.gcd/land/lor/xor/shiftLeft/shiftRight` are not declarations there —
the gate is `None → true` for them, matching official's environment-blind name-keyed `reduce_nat`.
Each mutant's actual deviation (kind swap, Prop sort, ctor rename/order/arity, trivial forged bodies) is
tabulated in `census443.md` §3.

**C. The guard (in the shared kernel; bean and mean get it together).** Three coordinated rules in
`kernel/kernel.ml`:
1. **Literal gate** (infer `B.Other` arm): a `natVal`/`strVal` node is typed by the bare `Nat`/`String`
   constant only when the export's `Nat`/`String` passes `nat_canonical`/`string_canonical` (kind,
   `Sort (succ 0)` via `Level.leq` both directions, no level params/params/indices, exact ctor
   names/order/arity). A literal whose type is provably broken in that export REJECTS.
2. **Fold gate** (whnf `B.nat_arity` arm): when a fold-table name meets all-literal args, the built-in
   arithmetic fold runs only if `fold_canonical` holds — UNDECLARED, a `Constructor` of a canonical
   `Nat`, or a `Definition` whose post-binder head is δ-reducible (a `Definition`/`Recursor` constant,
   or App/Proj/Let — every canonical 4.38 AND 3.1.0-era body qualifies). A contradicting declaration
   REJECTS at the fold site.
3. The pre-existing `String.ofList` gate (`oflist_canonical`) keeps its delta fallback: measured
   2026-12-07, official HAS no name-keyed ofList reduction competing with the export there, so
   unfolding a forged shadow is what the reference does. The Nat fold names are the opposite case.

**D. The design iteration (corpcheck run 1 found the soundness side).** The first draft made the fold
gate merely LOSE the shortcut (delta then follows the export's own body). Corpcheck run 1 (24 failures)
reported `local/bad/bugs/nat-add-lie-consistent` expected=reject **got=accept**: `Nat.add := λx y. lit 0`
+ `rfl : Nat.add 123456789 987654321 = OfNat 0` — a lie consistent with the forged body. Pinned
official measures that fixture REJECT (rc=1, twice): official decides exactly the (fold-name, literals)
applications with name-keyed `reduce_nat` (built-in arithmetic) and NEVER consults the export body. A
bean-accept/official-reject divergence is the soundness side — not blessable. Fix: REJECT at the fold
site on contradiction. The class is then excluded structurally: every fold-site reject mirrors an
official decision made by built-in arithmetic, which is either an accept (the blessed bad-prelude class)
or a reject (matched); δ-headed forgeries keep the built-in fold and are harmless because official folds
those same applications with built-in arithmetic too (census443.md §4). Controls after the fix (bean AND
mean): lie-consistent reject (official match); lie-accepted reject (official loader-reject — the old
bean-only accept gap CLOSED as a side effect); open-core-proof reject (dense-index, unchanged);
open-lie-proof reject; `nat-log2-*` family untouched; `init-prelude` accept; `nat-add-native` reject.

**E. Verdicts, pins, gates.** bean AND mean: 26/26 `bad-prelude/*` reject (`census443_beanmean.txt`).
Official re-measured: 20 accept / 6 reject — the 20 are the blessed class. Pins flipped accept→reject:
the 20 blessed rows + `local/good/bugs/nat-add-lie-accepted` (retagged
`prelude-canonicality-policy(P-441v;was-accepted-only-via-ungated-fold;official-measured-reject-2026-12-22)`);
pre-flip table kept at `/tmp/opencode/run443/expected.tsv.pre443`. Gates on the final tree: corpcheck
**529/529** (832.44 s; run 1's `magma-string-n4` timeout was wall contention, re-measured 10.55 s
inside its Part 442 band); mean sweep vs the flipped table **529 fixtures, 0 divergences** (827.87 s,
`captures/mean443_sweep.log`); runtest rc=0 (69 suites);
locgate GREEN (kernel 1129/1550, bean footprint 1694/2000, mean footprint 1825/2000); purity rc=0 (the
gate block is pure); ocamlopt-check GREEN.

**F. Perf (the shortcut survives canonical preludes; gate cost sub-noise).** Solo re-runs on the final
build (slow-ok envelope, one process at a time; wall s / peak kB): `grind-ring-5` 33.38 and 33.32 /
1 554 212, 1 555 184 — Part 442 solo final-build was 33.51 / 1 553 868; `beta-ladder` 7.15 / 1 263 164
vs 7.23 / 1 263 772; cslib prefix `cslib_trunc442b`: bean rc=0 33.61 / 2 343 400 (baseline 35.98 /
2 386 012), mean rc=0 47.10 / 1 809 264 (baseline 73.30 / 1 821 872). No regression is claimable; the
gate adds one `Env.lookup` + a head walk per fold, under measurement noise. Sweep-time walls in
corpcheck run 2 (grind 65.21 s, beta 25.22 s) are the recorded ±40 % sweep variance (Part 442 variance
law), not build cost.

**G. Known limit, recorded.** The gate is complete against the built-in fold (bean and official now share
the decision structure: literal applications fold the built-in or are refused; everything else
delta-unfolds the export's body on both sides). What it does NOT validate is the SEMANTICS of derived
helper declarations (`Nat.brecOn`, `Nat.add._f`, `Nat.mod.match_1`, `dite`/`ite`): canonical-shape
exports with poisoned helper bodies are handled only by bean's per-declaration re-checks — full
recursor/OfNat admissibility is P3.2.0-G. No board fixture has that shape.

**H. Divergence ledger.** The Part 441 §Q join counted all 26 `bad-prelude/*` as bean-exact matches vs
the measured official; after this part they are 6 exact rejects + 20 BLESSED divergences (bean reject /
official accept), each pinned `reject` with the policy tag. Gap closed: `local/good/bugs/
nat-add-lie-accepted` — one of §Q's 7 false accepts (bean accept vs official reject) — is now an exact
reject; bean's old accept was pure fold-leniency. No new official-reject/bean-accept divergence exists
on any measured fixture: the fold-site reject rule excludes that class structurally (§D). Arena
resubmission remains gated on the owner AND on P-441v landing — **the P-441v gate is now satisfied**.

**Roadmap after this part.** **P-441v CLOSED here.** Remaining: **P3.2.0-I** 4.38 loader key validation;
**P3.2.0-C** byte-array literals (21 decline rows); **P3.2.0-G** recursor admissibility + OfNat-instance
resolution + the 31 false-reject renovation rules (and now also the helper-semantics question from §G);
**P3.2.0-F** kernel evaluator redesign (environment/cache residency split at cslib scale; the
heavy-export no-verdict lanes unchanged from Part 442).
