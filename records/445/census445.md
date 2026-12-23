# Part 445 census — P3.2.0-G leg 3: the three corner-case false accepts, closed by measurement

All official verdicts measured with the pinned toolchain via `batt_gt45.conf` +
`records/441/batt_run.sh` (carrier-only): `elan run leanprover/lean4:v4.38.0-rc1 leanchecker
--from-export <fixture>.ndjson`, 120 s each. bean/mean runs via `batt45.conf` against the final
build. Logs: `captures/official45.log` (rc=1 ×4→×3), `captures/beanmean45.log`; official
messages in `captures/off45/*.out`, bean/mean messages in `captures/bm45/*.err`.

## Ground truth vs bean/mean (post-fix)

| fixture | export | official | bean | mean | bean message (mean identical) |
|---|---|---|---|---|---|
| corner-cases/nested-arg-names-ctor | 3.1.0 (4.36) | rc=1 | rc=1 | rc=1 | `constructor 'T.mk' refers to a constructor of the type being declared` |
| corner-cases/nested-arg-under-var-head | 3.2.0 | rc=1 | rc=1 | rc=1 | `auxiliary nested type 'Fam' mentions the type being declared` |
| corner-cases/nested-duplicate-aux | 3.2.0 | rc=1 | rc=1 | rc=1 | `flat recursor motives repeat: flattened auxiliary types must be distinct` |

All three carry board `outcome: either` (the board documents accept-or-reject as admissible); the
pinned official measures REJECT in all three, so per the exactness law bean/mean REJECT and the
pins flipped `accept gap-false-accept(PLAN-441)` → `reject` with closure tags. Board-scoring
counts are unchanged (either rows are excluded); the exactness census gains 3 rows. The 4.36-era
leniency (official 4.36 ACCEPTED nested-arg-names-ctor per the board docs) is superseded by the
pinned 4.38 verdict.

## The three laws (all in the shared kernel; bean and mean share them)

1. **Constructor types are checked before constructors exist** (`derive_inductive`): a
   constructor's type expression must not reference any constructor constant of its own block.
   Fixture: `mk : Phantom T T.base → T` — official "unknown constant 'T.base'". The 4.36 kernel
   pre-replaced the nested occurrence before checking, which is how this export got produced; 4.38
   checks as-given.
2. **Auxiliary nested kinds are param-closed** (`descend_nested` + new `scan_nested`): 4.38
   flattening builds each aux family `C ds` before the block types are registered; if the family's
   own TYPE mentions a declared type (param-dependent result, `Fam T : T → Type`) the kernel hits
   the unknown-constant failure at flattening. Occurrences are collected SYNTACTICALLY — the new
   `scan_nested` walks every App/Pi/Let/Lam/Proj subterm, including inside `let` values a whnf
   would erase (the fixture hides `Fam T` in an unused `let` inside `J.mk`'s substituted body).
   Containers whose instantiated kinds close over params (List/Array/Prod/Fn at full params) pass —
   re-verified live on `init-prelude` (whose `Lean.Syntax` block legitimately carries `Array
   Syntax` + `List …` aux motives, numNested 2), `nested-redex-aux`, `099_NTree`, `101_NBTree`,
   `102_NBProj`, `other/nested-pi-arg-nested`, `perf/loop-unfolded-once`, `nest-container-box-438`,
   `nest-positive-fnp-438` — all rc=0, bean AND mean.
3. **Flat aux motives are pairwise distinct** (`derive_flat`): flattening dedups auxiliary
   families by structural equality, so no Lean-generated block can export two identical motives.
   The fixture hand-writes `motive_2 = motive_3 = List MdNest` over two identical `List MdNest`
   fields (numNested 2) — exactly the `leanexport`-drops-annotations shape (lean4#17268) the board
   built by hand.

## Forensics

`tools/canon445.ml` (Part 443/444 analyzer, extended this part): recursor summaries now render
each computation rule (`rule ctor=<ctor> rhs=<expr>`) and a new `e<id>` target mode renders raw
expr nodes. Key dump facts: `T.rec_1` citing a foreign ctor (`Phantom.mk`/`J.mk`) is LEGITIMATE
(the legal `NestedRedex.rec_1` cites `List.nil/cons`) — the mutations are the ctor-type reference
(1), the let-hidden aux kind (2), and the motive duplicate (3); confirmed by comparison with the
legal twins.

## Design iteration (corpcheck run 1 caught a regression before landing)

The first positivity draft moved the occurrence guard from post-whnf to pre-whnf (collecting
occurrences syntactically, like 4.38) but dropped the post-whnf re-check — so a field whose
occurrence beta-reduction ERASES (`node : (fun _ : Type => Nat) VanishPos → VanishPos`,
`corner-cases/vanishing-occurrence`, pinned ACCEPT, official accepts) fell through to
"non-valid occurrence" and flipped to reject (corpcheck run 1: `1 failure(s)`, rc=1). Fix: keep the
syntactic pre-guard and the `scan_nested` collection, and restore the post-whnf guard — an
occurrence whnf erases makes the field NON-recursive (return false), which is exactly the official
verdict direction; `corner-cases/positivity-whnf` (occurrence in an arrow domain under the head —
NOT whnf-erasable) stays rejected, matching its pin. Re-measured both directions plus the three
mutants and all nested controls (bean AND mean): `vanishing-occurrence` rc=0,
`positivity-whnf` rc=1, mutants rc=1, `init-prelude`/`nested-redex-aux`/`099_NTree` rc=0.
Corpcheck run 2: (see captures).

## Final sweep and gate numbers

Corpcheck run 2 GREEN single pass (`captures/corpcheck445_run2.log`): `all 529 pinned fixtures
match`, rc=0. Mean sweep (`captures/mean445_sweep.log`): `529 fixtures, 0 divergences from bean
pins`, rc=0. `dune runtest --force` rc=0 (65 tests); locgate GREEN (kernel 1195/1550, bean
1774/2000, mean 1906/2000); purity GREEN (307); ocamlopt GREEN. Solo perf at Part 444 baselines
(trace445.md §8).

## Divergences to record (honest gaps)

- Law 1 checks constructors of the SAME type's ctor array; a mutual block referencing a SIBLING's
  constructor in a ctor type is not yet caught (no board fixture has that shape).
- numNested is not plumbed from the export at all; law 3 catches the duplicate-aux shape via the
  motive structure rather than a declared-vs-derived count (a general count law was ruled out:
  `init-prelude`'s `Lean.Syntax` numNested 2 does not correspond 1:1 to top-level ctor-type
  occurrences, so any naive count would break the corpus).
