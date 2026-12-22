# Part 444 census — P3.2.0-G legs 1+2: the four board-scored unsound accepts

All official verdicts measured with the pinned toolchain via `batt_gt444.conf` +
`../441/batt_run.sh` (carrier-only runner; rc read without pipes):
`/home/psnively/.elan/bin/elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export <fixture>.ndjson`.
bean/mean runs measured via `batt444.conf` against the final build. Logs:
`captures/official444.log`, `captures/beanmean444.log`; rejection messages in
`captures/off444/*.err` (official prints its message on stdout: `captures/official_<name>.out`).

## Ground truth vs bean/mean (post-fix)

| fixture | official | bean | mean | bean message (mean identical) |
|---|---|---|---|---|
| arena/bugs/string-fold-instance | rc=1 | rc=1 | rc=1 | `body type mismatch (at line 10324)` |
| arena/renovation/bad/016_SBoolRules | rc=1 | rc=1 | rc=1 | `Invalid recursor SBoolRules.rec: computation rules require hasLargeElim (at line 32)` |
| arena/renovation/bad/053_KRecNotK | rc=1 | rc=1 | rc=1 | `Invalid recursor KRecNotK.rec: the k flag differs from the inductive's declared isK (at line 19)` |
| arena/renovation/bad/054_KRecK | rc=1 | rc=1 | rc=1 | `Invalid recursor KRecK.rec: the k flag differs from the inductive's declared isK (at line 19)` |

Pre-fix all four were bean/mean **accepts** (pins `accept gap-false-accept(PLAN-441)`).
Pins flipped to `reject` with closure tags in `tests/corpora/expected.tsv`.

Official messages (`captures/official_<name>.out`): 016/053/054 — `Invalid recursor <X>.rec`
(4.38 `src/Lean/Replay.lean`, the loader-side recursor regeneration check);
string-fold-instance — `while replaying declaration 'bad': (kernel) declaration type mismatch,
'bad' has type Eq (String.ofList (List.cons (Char.ofNat 65) List.nil)) ...`.

## Forensics (export facts from `tools/canon443.ml` dumps)

Leg 1 — recursor flag admissibility (016/053/054), mirroring 4.38 `Replay.lean`
(the 4.38 loader REGENERATES each recursor from the validated inductive and throws
`Invalid recursor` when the stored one differs):

- `016_SBoolRules`: SBool is declared `hasLargeElim:false`, `isK:false`, but its recursor
  carries 2 computation `rules` (both ctors, `nfields=0`) producing SBool-values — a
  large-elim/recursion-rules layout the validated inductive cannot license. bean now
  rejects at scan: rules ⇒ hasLargeElim.
- `053_KRecNotK`: recursor `k:true` vs inductive `isK:false` → reject (k-flag ≠ isK).
- `054_KRecK`: recursor `k:false` vs inductive `isK:true` → reject (same law, other direction).
- Vacuous for 3.1.0 exports: no feature-flag group (`flags5 = None`) and no recursor `k` key —
  the 4.36-derived semantics is untouched (init-prelude and all 3.1.0 corpus rows re-measured
  accept: see corpcheck run).

Leg 2 — OfNat instance resolution (`arena/bugs/string-fold-instance`): the export's `bad` claims
`Eq String (String.ofList (cons (Char.ofNat (OfNat.ofNat Nat 65 seven)) nil))
(String.ofList (cons (Char.ofNat (OfNat.ofNat Nat 65 (instOfNatNat 65))) nil))` proven by
`Eq.refl` of the LHS, where `seven : OfNat Nat 65 := OfNat.mk Nat 65 (OfNat.ofNat Nat 7 …)`.
Lean whnf resolves the instance — `OfNat.ofNat Nat n inst` δ-reduces to `inst.ofNat`, so the
LHS character is `seven.ofNat = 7` ("\a"), the RHS is 65 ("A"): official rejects. bean's str
fold previously read the OfNat INDEX argument (65) and folded both sides to "A" → accept.
Fix (shared kernel): the `String.ofList` whnf fold now requires every Char element to be a
literal OR an `OfNat.ofNat Nat lit inst` whose instance resolves, under the export's own env,
to the SAME lit; a contradicting element loses the fold and the export's bodies decide
(defeq congruence then exposes the seven-vs-65 mismatch → kernel reject). The index-reading
fold is kept — it is exactly what the good fixtures need (see controls).

Controls re-measured on the final binary: `local/good/bugs/str-lit-utf8` bean/mean rc=0
(resolvable `instOfNatNat` chain still folds: `Eq String "é€😀" (ofList chain)` proven by
`rfl` — the fold is load-bearing for this official-accept fixture); `arena/init-prelude`
bean/mean rc=0; the P-441v corpus (26 bad-prelude rows) unchanged — full corpcheck +
mean sweep below.
