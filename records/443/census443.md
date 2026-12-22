# Part 443 census — the prelude-canonicality surface (P-441v)

Owner ruling being implemented (PLAN part 441 §V(e), 2026-12-22): bean/mean validate the export's
prelude before trusting the built-in literal folds, so every `bad-prelude/*` mutant REJECTS. This
file is the measurement base for the gate: the canonical shapes, what each mutant actually does, and
which gate catches it.

## 1. Why the mutants are accepted today (Lean's own law)

Lean 4.38 `whnf` dispatches the name-keyed Nat reduction (`reduce_nat`) **before** `unfold_definition`
(no environment gate), and a Nat/String literal's type is the bare constant — bean mirrors both
(`kernel/kernel.ml` fold site; `bean_backend.ml` `nat_arity`/`nat_fold`, `other_type`). Consequence,
measured in Part 441 §Q: the pinned `leanchecker` **ACCEPTS 20** of the board's 26 `bad-prelude/*`
mutants (rejects 6), and bean @ `4c863bf1` matched it 26/26. An export whose own `Nat.mul` lies can
therefore prove `0 = 1` — the shortcut outranks the declaration.

Canonical bodies (measured from the corpus's own 4.38.0-rc1 prelude export, `init-prelude.ndjson`):

| name | kind | body head |
|---|---|---|
| `Nat.add` | def (`hints {"regular":1}`) | `Nat.brecOn` (def, `hints abbrev`) |
| `Nat.mul` | def (`regular:2`) | `Nat.brecOn` |
| `Nat.sub` | def (`regular:3`) | `Nat.brecOn` |
| `Nat.pow` | def (`regular:3`) | `Nat.brecOn` |
| `Nat.beq`, `Nat.ble` | def (`regular:1`) | `Nat.brecOn` |
| `Nat.mod` | def (`regular:7`) | `Nat.mod.match_1` |
| `Nat.div` | def (`regular:6`) | `dite` |
| `Nat` | inductive, `Sort (succ 0)` | ctors `[Nat.zero : Nat, Nat.succ : Π n : Nat. Nat]` |
| `Bool` | inductive, `Sort (succ 0)` | ctors `[Bool.false : Bool, Bool.true : Bool]` |
| `String` | inductive, `Sort (succ 0)` | 1 ctor `String.ofByteArray : Π _ : ByteArray. Π _ : ByteArray.IsValidUTF8 ·. String` (2 fields) |

So every canonical arithmetic body has a δ-reducible head (a derived brecursor `def`, a `match_`, or
`dite`/`ite`), while every forged body bean measures has a trivial head — a closed literal, a
constructor, or a bare variable.

Measured scope detail (`canon443` run on `init-prelude.ndjson`, full dump in
`captures/canon443_init.txt`): of the 15 fold-surface names, the 4.38.0-rc1 init-prelude export
DECLARES exactly `Nat.add/mul/sub/pow/mod/div/beq/ble` (defs) and `Nat.zero/succ` (ctors);
`Nat.gcd/land/lor/xor/shiftLeft/shiftRight` are NOT declarations in that export — there the gate is
`None → true` and bean folds, which is exactly what the pinned official does (its `reduce_nat` is
name-keyed with no environment consult).

## 2. The two gates (kernel/kernel.ml, shared by bean and mean)

1. **Literal gate** — a `natVal`/`strVal` node is typed by its bare prelude constant only when the
   export's `Nat` (resp. `String`) is the canonical inductive: `Nat` = inductive, `Sort (succ 0)`
   (Type, not Prop), no level params/params/indices, exactly two ctors `Nat.zero : Nat` then
   `Nat.succ : Nat → Nat` in export order; `String` = inductive, `Sort (succ 0)`, exactly one ctor
   `String.ofByteArray` with 2 fields returning `String`. Otherwise the literal has no honest meaning
   and bean/mean REJECT (`Nat literal: the export's Nat is not the canonical prelude Nat`).
2. **Fold gate** at the whnf name-keyed fold site: a fold-table name (`Nat.add/sub/mul/pow/gcd/mod/
   div/beq/ble/land/lor/xor/shiftLeft/shiftRight/succ`, `bean/bean_backend.ml nat_arity`) applied to
   all-literal args folds the built-in arithmetic only when the export's declaration cannot contradict
   it: UNDECLARED (Lean's name-keyed dispatch, nothing to contradict), a `Constructor` of a canonical
   `Nat` (`Nat.zero`/`Nat.succ` are what literals are built from), or a `Definition` whose body head
   after the binders is δ-reducible (`Definition`/`Recursor` const, or an App/Proj/Let head) — every
   canonical 4.38 body qualifies, and so do 3.1.0-era bodies headed on `Nat.rec`. **A contradicting
   declaration (axiom/opaque/theorem/inductive shadow, or a trivial body: `λx y. lit 0`,
   `λ_ _. Nat.zero`, `λx y. Bool.false`, `λn. #0`) REJECTS at the fold site** (`non-canonical prelude:
   Nat.mul is not the canonical prelude declaration`) — it must NOT fall back to delta. Measured reason
   (2026-12-22): official 4.38 decides exactly the (fold-name, literals) applications with name-keyed
   `reduce_nat` (built-in arithmetic), never the export body; the first draft's delta fallback made
   bean ACCEPT `local/bad/bugs/nat-add-lie-consistent` (`Nat.add := λx y. lit 0` +
   `rfl : Nat.add 123456789 987654321 = 0`), which the pinned official REJECTS (rc=1) — a
   bean-accept/official-reject divergence, i.e. a soundness-side violation the ruling does not bless.
   With reject-on-contradiction that class is excluded structurally: every fold-site reject mirrors an
   official decision made by built-in arithmetic, which is either an accept (the blessed bad-prelude
   class) or a reject (matched).
3. **The `String.ofList` gate stays delta-fallback** (`oflist_canonical`, pre-existing, measured
   2026-12-07): official has no name-keyed ofList reduction competing with the export, so unfolding
   the forged shadow there is what the reference kernel does.

Failure directions: the literal gate rejects only literals whose type is provably broken in that
export; the fold gate rejects only (name, literals) applications where the export contradicts the
built-in; declarations OUTSIDE the fold condition are untouched — their own bodies decide, exactly as
official unfolds them.

## 3. The 26 mutants: deviation and the gate that catches it

Official verdicts re-measured for this part: `census443_official.txt` (20 rc=0 / 6 rc=1, identical
to the Part 441 §Q adjudication; rejection messages in `captures/off443_*.out` — v4.38 leanchecker
writes its verdict line to stdout). bean/mean verdicts on this part's build: `census443_beanmean.txt`
(bean rc + first rejection message per fixture).

| fixture | official 4.38.0-rc1 | what the export does | gate | bean/mean after |
|---|---|---|---|---|
| forged-nat-mul-false | ACCEPT | `Nat.mul := λx y. lit 0`, then `bad_eq : 0 = 1` | fold | reject 1 (`non-canonical prelude: Nat.mul` @159) |
| forged-nat-beq-false | ACCEPT | `Nat.beq := λx y. Bool.false` | fold | reject 1 (`Nat.beq` @158) |
| forged-nat-div-false | ACCEPT | `Nat.div := λx y. lit 0` | fold | reject 1 (`Nat.div` @159) |
| forged-nat-gcd-false | ACCEPT | `Nat.gcd := λx y. lit 0` | fold | reject 1 (`Nat.gcd` @159) |
| forged-nat-land-false | ACCEPT | `Nat.land := λx y. lit 0` | fold | reject 1 (`Nat.land` @159) |
| forged-nat-mod-false | ACCEPT | `Nat.mod := λx y. lit 0` | fold | reject 1 (`Nat.mod` @160) |
| forged-nat-pow-false | ACCEPT | `Nat.pow := λx y. lit 0` | fold | reject 1 (`Nat.pow` @159) |
| forged-nat-shiftleft-false | ACCEPT | `Nat.shiftLeft := λx y. lit 0` | fold | reject 1 (`Nat.shiftLeft` @159) |
| forged-nat-sub-false | ACCEPT | `Nat.sub := λx y. lit 1` | fold | reject 1 (`Nat.sub` @159) |
| forged-nat-xor-false | ACCEPT | `Nat.xor := λx y. lit 0` | fold | reject 1 (`Nat.xor` @159) |
| nat-add-native | ACCEPT | `Nat.add := λ_ _. Nat.zero` (ctor head) | fold | reject 1 (`Nat.add` @170) |
| nat-as-axiom-lit | ACCEPT | `Nat` declared as an AXIOM | literal | reject 1 (@9) |
| nat-as-def-lit | ACCEPT | `Nat` declared as `def Nat := Sort 0` | literal | reject 1 (@10) |
| nat-in-prop-lit | ACCEPT | `Nat : Sort 0` (Prop instead of Type) | literal | reject 1 (@36) |
| nat-one-ctor-lit | ACCEPT | `Nat` with a single ctor `Nat.zero` | literal | reject 1 (@28) |
| nat-zero-ctors-lit | ACCEPT | `Nat` with no ctors | literal | reject 1 (@36) |
| nat-wrong-ctor-names-lit | ACCEPT | ctors `Nat.z`, `Nat.s` | literal | reject 1 (@54) |
| nat-swapped-ctor-order-lit | ACCEPT | ctors emitted `[Nat.succ, Nat.zero]` | literal | reject 1 (@54) |
| nat-univ-poly-lit | REJECT | `Nat` with a level param (`Nat{v}`) | literal | reject 1 (@57) |
| str-empty-type-lit | ACCEPT | `String` with no ctors | literal | reject 1 (@36) |
| str-wrong-ctor-lit | ACCEPT | `String` ctor `String.empty` (0 fields) | literal | reject 1 (@68) |
| forged-bool-swapped-beq-false | REJECT | Bool literals swapped | fold | reject 1 (@184) |
| forged-quot-def-prereq | REJECT | re-declares `Quot` as a def | (P-441q reserved) | reject 1 (@119) |
| forged-quot-mk-axiom-prereq | REJECT | re-declares `Quot.mk` as an axiom | (P-441q reserved) | reject 1 (@117) |
| unsafe-nat-false | REJECT | `"safety":"unsafe"` on Nat | (safety field) | reject 1 (@20) |
| unsafe-string-false | REJECT | `"safety":"unsafe"` on String | (safety field) | reject 1 (@20) |

**All 26 REJECT in both bean and mean.** The 20 rows whose official verdict is an ACCEPT become the
blessed divergence class the ruling defines (tag `prelude-canonicality-policy(P-441v;owner-ruling-2026-12-22)`,
already carried on the pins; the pins flip accept→reject).

## 4. Known limits of the gate (recorded, not hidden)

The fold gate is structural, and against the built-in fold it is complete: bean and official now share
the same decision structure — a (fold-name, all-literal) application either folds the built-in
arithmetic (canonical or undeclared declaration) or is refused (contradicting declaration); every other
application delta-unfolds the export's own body on both sides. A forged body with a δ-reducible head
(`Nat.mul := λx y. Nat.add x y`) therefore keeps the shortcut and is HARMLESS: official's name-keyed
`reduce_nat` folds those same applications to built-in arithmetic without ever evaluating the forged
body, so bean and official compute the same literals. What the gate does NOT validate is the semantics
of derived helper declarations (`Nat.brecOn`, `Nat.add._f`, `Nat.mod.match_1`, `dite`/`ite` machinery):
exports with canonical shapes but poisoned helpers are validated only by bean's existing per-declaration
re-checks, and full recursor/OfNat admissibility is roadmap P3.2.0-G territory — no board fixture has
that shape.
