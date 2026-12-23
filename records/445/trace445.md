# Part 445 trace — P3.2.0-G leg 3: the three corner-case false accepts

## 1. Mandate

Exactness law, owner priority order (2026-12-22): soundness side first (done, Parts 443–444), then
the three remaining corner-case FALSE ACCEPTS, then the 31 false-reject renovation rules. Targets:
`arena/corner-cases/{nested-arg-names-ctor, nested-arg-under-var-head, nested-duplicate-aux}`, all
board `outcome: either`, all pinned `accept gap-false-accept(PLAN-441)`.

## 2. Ground truth (official, pinned toolchain)

`records/445/batt_gt45.conf` via `records/441/batt_run.sh` (carrier only):
`elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export <fixture>.ndjson`, 120 s each.
Result (`captures/official45.log`, messages in `captures/off45/*.out`): **rc=1 all three** —
`unknown constant 'T.base'` (names-ctor), `unknown constant 'T'` (var-head),
`Invalid inductive type MdNest` (duplicate-aux). Pins therefore flip accept → reject.

## 3. Forensics (`tools/canon445.ml` = Part 443/444 analyzer, extended)

Extensions this part: recursor summaries render each computation rule (`rule ctor=<ctor>
rhs=<expr>`), and an `e<id>` target mode renders raw expr nodes. Findings:
- names-ctor (a 3.1.0 / 4.36 export): ctor `T.mk` type expr 88 = `Πp : Phantom [T, T.base]. T` —
  self-block ctor reference; 4.36 accepted (pre-replaced), 4.38 checks as-given. `T.rec_1` citing
  foreign ctors is NOT the anomaly — legal twin `nested-redex-aux` (official ACCEPT) has
  `NestedRedex.rec_1/rec_2` citing `List.nil/cons`.
- var-head: ctors `T.leaf`/`T.node`, `T.rec_1` type 107 contains `Πmk : Πa : let z := Fam [T] in
  T` — `Fam T` occurs only inside an UNUSED let's value inside `J.mk`'s substituted body; a
  whnf-first checker (bean's old `positivity`) never sees it. `Fam T : T → Type` is
  param-dependent: flattening such a family against undeclared `T` is the official failure.
- duplicate-aux (lean4#17268 shape): `MdNest` numNested 2, two IDENTICAL `List MdNest` ctor fields,
  flat recursor motives `motive_2 = motive_3 = List MdNest` — impossible for a regenerated block
  (flattening dedups aux families structurally).
- numNested census (`grep -rl '"numNested":[1-9]'`): 45 fixtures; ACCEPT-pinned numNested-2 blocks
  include `init-prelude` (`Lean.Syntax`: legit `Array Syntax` + `List …` aux motives over ctors
  whose types nest at DIFFERENT depths — naive derived-count ≠ declared, so no count law).

## 4. The fix (all three laws in the shared kernel; bean and mean share; zero scanner changes)

1. **Law 1** (`derive_inductive`, kernel/kernel.ml): syntactic walk of every `ctor_type`; a `Const`
   naming any ctor of the same block → `TypeError "constructor '<c>' refers to a constructor of the
   type being declared"` (mirrors 4.38 checking ctor types before `add_constructors`).
2. **Law 2** (`positivity` + new `scan_nested` + `descend_nested`): occurrence collection becomes
   SYNTACTIC (pre-whnf guard; walk App/Pi/Let/Lam/Proj, descending into `let` VALUES); each
   saturated `C ds` occurrence (C inductive, ≥1 param, params mention the declared name, no loose
   locals) descends; before expanding a family, instantiate C's type at the params and reject if
   the instantiated kind mentions the declared name:
   `TypeError "auxiliary nested type '<c>' mentions the type being declared"`. Aux dedup key and
   the 1000-expansion budget unchanged.
3. **Law 3** (`check_recursors`, flat path): the `n_motives` motive domains of a flat recursor must
   be pairwise `same`-distinct: `TypeError "flat recursor motives repeat: flattened auxiliary types
   must be distinct"`.

## 5. Design iteration (corpcheck run 1 caught a regression before landing)

Draft positivity moved the guard pre-whnf but dropped the post-whnf re-check:
`corner-cases/vanishing-occurrence` (`node : (fun _ : Type => Nat) VanishPos → VanishPos`, pinned
ACCEPT, official accepts) fell to "non-valid occurrence" → reject; corpcheck run 1 `1 failure(s)`
(`captures/corpcheck445_run1.log`). Fix: pre-whnf guard + `scan_nested` collection AND post-whnf
re-check — a whnf-erased occurrence makes the field non-recursive (false). Re-measured both
directions: `vanishing-occurrence` rc=0 bean+mean; `positivity-whnf` rc=1 (pin `reject`), bean+mean.

## 6. Pins (`tests/corpora/expected.tsv`)

- L76 `corner-cases/nested-arg-names-ctor.ndjson` → `reject`
  `ctor-types-checked-before-constructors(P-445;official-measured-reject-2026-12-22)`
- L77 `corner-cases/nested-arg-under-var-head.ndjson` → `reject`
  `aux-nested-kind-must-not-mention-declared-type(P-445;official-measured-reject-2026-12-22)`
- L78 `corner-cases/nested-duplicate-aux.ndjson` → `reject`
  `flat-aux-motives-must-be-distinct(P-445;official-measured-reject-2026-12-22)`

The `gap-false-accept(PLAN-441)` tag now appears on zero rows.

## 7. Verdicts, sweeps, gates

- bean+mean on the three (`batt45.conf` → `captures/beanmean45.log`, `captures/bm45/*.err`):
  rc=1 ×6, identical lines (182 / 187 / 402) and law messages.
- Nested controls, bean AND mean rc=0: `init-prelude`, `nested-redex-aux`, `099_NTree`,
  `101_NBTree`, `102_NBProj`, `other/nested-pi-arg-nested`, `perf/loop-unfolded-once`,
  `good/bugs/nest-container-box-438`, `good/bugs/nest-positive-fnp-438`; `nested-nonuniform-param`
  stays rc=1 (pin `reject`).
- Corpcheck run 2 GREEN single pass: `all 529 pinned fixtures match` (rc=0).
- Mean sweep: `529 fixtures, 0 divergences from bean pins` (rc=0).
- `dune runtest --force` rc=0 (4 groups, 65 tests).
- locgate GREEN: kernel 1195/1550 code-only (+44), bean footprint 1774/2000, mean 1906/2000.
- purity GREEN (307 audited occurrences); ocamlopt GREEN (bare ocamlopt, 3 539 488 B).

## 8. Perf attribution (solo, sequential, final binary; vs Part 444 solo baselines)

`grind-ring-5` 32.88 s / 1 552 908 kB @accept (444: 32.98 / 1 554 004); `beta-ladder` 7.16 s
(7.19); `magma-string-n4` 10.95 s @reject (10.97); `magma-string-pair-n9` 11.17 s @reject (11.22);
cslib prefix (`/tmp/opencode/probe442/cslib_trunc442b.ndjson`) bean 33.52 s / 2 364 368 kB rc=0
(444: 33.58 / 2 361 500), mean 46.78 s / 1 828 952 kB rc=0 (444: 47.10 / 1 804 908). Flat.

## 9. Census delta and landing

Bean exact 405 → **408** / 480; mean 404 → **407**. Divergences 75 → 72: 31 false rejects, 21
byte-array declines, 18 perf no-verdicts, 2 blessed no-verdicts; gap-false-accept class EMPTY.
Board-scoring join unchanged (either-rows excluded). Next roadmap item: P3.2.0-G renovation leg
(31 false rejects).

**Landed:** code+records commit `34b28d767ee71281e5ee8225a2faeabbceeaee0d` (jj `lwkmnqqr`), parent
`296e01d4aca7` (Part 444 record fixup); pushed to origin 2026-12-22 with this fixup on top.
