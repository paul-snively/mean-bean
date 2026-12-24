# Part 452 new-board-fixtures leg (2026-12-24)

Context: arena master `933727a` (#578, "Add 9 tests found by differential testing") grew the board
since our 480-row vendoring. Eight NEW `.ndjson` fixtures exist in the board git tree that our
corpus does not vendor:

```
bad-prelude/nat-lor-sampled      bugs/anonymous-name-bool      bugs/anonymous-name-nat-ble
bugs/anonymous-name-quot-lift    bugs/ctor-type-lambda         bugs/nested-in-prop-container
other/format-version-escaped     other/rec-duplicate-level-param
```

Fetched from `leanprover/lean-kernel-arena` at `933727a` via the contents API; sha256 pinned in
`newtests/sha256.tsv` (this directory). Binaries: pinned-rev dress build (bean.exe 3,589,800 B =
audited-firewall artifact; mean.exe from `dune build mean/mean.exe` at `23f8f4877a67`).
Official column: `elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export <f>` (pinned).
Carrier law: shell launched binaries only; verdicts from exit codes read without pipes; 600 s caps.

## Measured matrix (rc: 0 accept, 1 reject)

| fixture | official | bean | mean | board declares | bean vs board |
|---|---|---|---|---|---|
| bugs/anonymous-name-bool | 1 | 1 | 1 | reject | MATCH |
| bugs/anonymous-name-nat-ble | 1 | 1 | 1 | reject | MATCH |
| bugs/anonymous-name-quot-lift | 1 | 1 | 1 | reject | MATCH |
| bugs/ctor-type-lambda | 1 | 1 | 1 | reject | MATCH |
| other/format-version-escaped | 0 | 0 | 0 | accept | MATCH |
| other/rec-duplicate-level-param | 1 | 1 | 1 | reject | MATCH |
| bad-prelude/nat-lor-sampled | **0** | **0** | **0** | **reject** | bean scores wrong |
| bugs/nested-in-prop-container | **1** | **0** | **0** | reject | bean scores wrong (SOUNDNESS SIDE) |

6 of 8 match official verdict-for-verdict and board-expectation-for-expectation.

## Divergence 1 — `bad-prelude/nat-lor-sampled` (policy side; blessed-class family)

Official MEASURES accept (rc=0) on these bytes: the 4.38 kernel folds `Nat.lor` natively
(`type_checker.cpp:729  if (f == *g_nat_lor) return reduce_bin_nat_op(nat_lor, e)` — g_nat_lor bound
at `:1380`), so the forged `Nat.lor` (x=0→y, x=1→0, else→7) is never consulted for `Nat.lor 1 0`:
native bitwise gives 1, `isZero 1` whnfs to `False`, and the transport proof checks. bean folds the
same name bitwise (`bean_backend.ml` `logor`, "mirrors Lean's reduce_nat name for name") and accepts
for the identical reason — bean matches the pinned official here. BUT the P-441v canonicality gate
(kernel.ml `fold_canonical`) did NOT reject the contradicting declared `Nat.lor` at the fold site:
gate coverage exists for the original fold names (add/mul/beq/ble/dec/div/mod/sub, String.ofList)
but NOT for the extended `reduce_nat` bitwise/pow names (lor/land/xor/shiftLeft/shiftRight/pow/gcd).
The board declares `outcome: reject` for this row (official's own manifest declines `bad-prelude/*`
un-run), so bean scores wrong on the board on a row where bean equals the official's measured verdict.
Fix direction (Part 453): extend the P-441v canonicality spec to every name in bean's fold table;
bean then REJECTS at the fold site — the blessed class (official-accept/bean-reject), matching the
26 existing `bad-prelude/*` rows and the board's expectation.

## Divergence 2 — `bugs/nested-in-prop-container` (SOUNDNESS side — must fix)

Official MEASURES reject at the block check, stderr exactly:
`while replaying declaration 'T': (kernel) mutually defined inductive types must live in the same universe`.
Doctrine (`src/kernel/inductive.cpp` `check_inductive_types`, cached inductive_438.cpp:277-288): the
block cluster checked by `add_inductive_fn` includes the nested-elimination AUXILIARY inductives
(`elim_nested_inductive_fn` rewrites each nested occurrence into an aux declared in the same cluster);
the first type fixes `m_result_level`, every later cluster member needs `is_equivalent(sort_level,
m_result_level)`. Here `T : Sort (succ …)` with ctor `T.mk : Nonempty T -> T`: the aux replacing the
occurrence `Nonempty T` lives in Prop (Nonempty's result sort is 0 for any universe param) — level
mismatch — the WHOLE FILE rejects at `T`, before `get`/`step`/`boom` are ever replayed. bean derives
validates nested occurrences (Part 445/450 scan/descend/aux machinery) but never mirrors the
cluster-universe law, replays `get`/`step`/`boom`, and ACCEPTS — bean-accept/official-reject is the
unblessable soundness side (PLAN 443 owner ruling). Fix direction (Part 453): when a block member's
ctor types contain nested occurrences, bean must check each occurrence's head-inductive result sort
against the block's result level under the same `is_equivalent` law (equivalently: aux sort == block
sort), rejecting with the official's law when violated. Opposite case `other/nested-container-universe`
(proposition nested in a Type container) is already vendored and official-accepted — the fix must
keep 529/529 green (nested rows that ARE same-universe stay accepts).

## Board-exposure status

Board CI run 51690134760 on PR #583 was running `Run checker on tests` for bean and mean at the time
of this leg; the board scores these rows against its declared outcomes, so bean/mean will show wrong
verdicts on the two rows above in the in-harness ledger. This is disclosed in the PR body ("honest
gaps, stated not buried") and here; the two fixes are Part 453 candidates — the soundness-side row
is mandatory under the exactness law, the policy-side row restores P-441v doctrine coverage.
