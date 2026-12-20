# Manifest rewrite draft (part 441, owner rulings 2026-12-22 applied) — fill the two remaining
# brackets at final landing measurement, then rewrite upstream-draft/checkers/{bean,mean}.yaml.
# DO NOT SUBMIT: owner gate (parts 291/439) AND submission rev must be at or after P-441v lands.

## Status-paragraph replacement (both yamls)
Export-format status at this revision (measured, PLAN 441): bean/mean read export format 3.2.0 and
IMPLEMENT the kernel semantics the v4.38.0-rc1 renovation added: the five per-inductive feature
flags (`isImpredicative`, `isK`, `hasProjections`, `hasEta`, `hasLargeElim`) are taken as raw
inputs and validated against Lean's admissibility rules before use (not re-derived); canonical
universe-level comparison, extended eta rules, and the 4.38 `Quot` rules are implemented;
byte-array literals are NOT yet implemented (`byteArrayVal` expressions DECLINE at the scanner —
the only unimplemented expression key). The loader's format invariants (dense-sequential
name/level/expr indices, duplicate-declaration rejection, surrogate-escape validation) are
enforced with the official's verdicts (P-441u/t). Nat/String literal folding is Lean-faithful
(P-441q), the 4.38 numeral-size/count guards are rejected verdicts (P-441s), string-literal data
is byte-transparent with loader-side surrogate validation (P-441r/t). Prelude canonicality:
[P-441v landed wording: the built-in literal folds are enabled only after the export's own
Nat/String/Bool/OfNat/Quot prelude declarations validate against the canonical 4.38 prelude, so
every `bad-prelude/*` mutant is REJECTED — the slean/hyperlean template; measured N/N at landed
rev]. [pre-P-441v fallback wording if ever submitted early: bean folds the canonical Nat/String
operations by name exactly like the pinned kernel, which accepts 20 of the 26 bad-prelude
mutants at v4.38.0-rc1 — bean matches those measurements 26/26.]

## Declines
NONE (owner ruling 2026-12-22: run everything; recorded gaps score honestly).
- `bad-prelude/*` (26): NOT declined. P-441v makes bean/mean reject the whole class via prelude
  validation (owner §V(e) ruling; the divergence from the official's raw measured accepts on 20
  of 26 is owned by the ruling; the board itself records official as declining the class
  un-run and declares outcome=reject for all 26). Until P-441v lands these rows score 20
  unsound accepts — submission rev MUST include P-441v.
- byteArray class (21 fixtures, renovation/{good,bad}): bean/mean genuinely decline these at the
  runtime scanner (gap P3.2.0-C) — that is a rendered verdict (exit 2), not a manifest decline;
  leave them out of `declines` (the runtime decline is the honest behavior and board-ignored).
- Perf/heavy no-verdict rows (init, con-leche, cslib, mathlib, std, navier-stokes-euler,
  reachability + the 18 timeout-class perf fixtures, gap P3.2.0-F): run them; timeouts are
  scored like declined by the board. [OPTIONAL bracket for the owner: declaring the 7 heavy
  exports as declines only saves CI wall; the rulings say run everything.]
- Semantic gap rows (31 false rejects, 7 false accepts): run them; recorded in PLAN 441 §X and
  pinned with gap tags in tests/corpora/expected.tsv; roadmap P3.2.0-G + P-441v.

## Claims to re-pin
- rev: landed head after part 441 + P-441v (all gate legs green + board sweep recorded)
- timeout/threads unchanged (600/1)
- build/run: `./bean.exe` / `./mean.exe` (the harness clones INTO the checker dir; `bean/`/`mean/`
  directory collision killed round-2026-12 — PLAN 440 §B)
- `official declines bad-prelude/*` sentence (old bean.yaml text): REWORDED to the measured truth
  (§V(a)–(c)): official's manifest declines the class and the board records official as
  declined-without-running, while the pinned leanchecker on those bytes measures 20 accepts /
  6 rejects.
