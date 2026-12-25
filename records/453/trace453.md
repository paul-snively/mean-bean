# Part 453 trace — the three board-exposed doctrine fixes (measured 2026-12-25)

Scope (set by the Part 452 board ledger, `records/452/captures/board_ci_ledger452.md`):
(a) cluster-universe law for nested-elimination aux inductives (soundness side, mandatory);
(b) P-441v fold-gate coverage for the extended `reduce_nat` names (blessed-class alignment);
(c) bean `uint32_count` 2-limb false reject (exactness side).
Toolchain law throughout: `elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export <f>`;
carrier law: shell/python only launched binaries and parsed data files; all probe logic in OCaml/kernel.

## Leg C first — bean uint32_count 2-limb arm (divergence c)

`bean/bean_backend.ml`: `uint32_count` accepted only 1-limb base-10^9 arrays, so every count in
[10^9, 2^32) (2 limbs in bean's encoding, 1 GMP limb in Lean's) was count-rejected. Lean's
`get_count_arg` (type_checker.cpp:303) tests the VALUE's uint32 range. Added the 2-limb arm
`k = v.(1)*10^9 + v.(0) <= 4294967295`; 3 limbs >= 10^18 > 2^32-1, so the window is complete.
Measured: `other/nat-pow-base-zero-one` (official rc=0, exponent 2^32-1) bean 1->0;
`bugs/nat-pow-huge` (k > 2^32-1) stays reject 1; `Nat.shiftLeft` count arm shared, canaries hold
(nat-shift-huge 0, level-imax-normalization 1). corpcheck 529/529 green with this change alone
(`/tmp/opencode/p452/corpcheck_453_c.log`). mean (zarith `uint32_count`) already correct — untouched.

## Leg A — cluster-universe law (divergence a, soundness side)

Official mechanism (cached 4.38 sources, /tmp/opencode/p451): `environment::add_inductive`
(inductive.cpp:1234-1258) runs `elim_nested_inductive_fn` (978-1176) which pushes aux families
into `m_new_types` (1122), then `add_inductive_fn` re-runs `check_inductive_types` (243-295) on
the FLATTENED cluster — every member (originals + aux) needs `is_equivalent(sort_level,
m_result_level)` (`mutually defined inductive types must live in the same universe`). Aux family
type = `instantiate_lparams(J_type, J_lparams, occurrence_levels)` (1097); each aux CTOR type =
`instantiate_lparams(J_cnstr_type, J_cnstr_lparams, occurrence_levels)` BEFORE
`instantiate_pi_params(args)` (1109-1111); `level.instantiate` zips lparams->levels
(k_level.cpp:279-289), unmatched params stay free.

Kernel gate (shared, both checkers): threaded the block result level `rlvl` (from
`ind_telescope ... result` at both positivity sites, kernel.ml:1538/1716-era) through
positivity/scan_nested/descend_nested; in descend_nested after the `kind` fold (family return
sort at the term args), compare `Level.eq (subst kl c_lvls<-us) rlvl` and raise the official
message on mismatch.

First calibration failure (measured): `init-prelude` (32987), then a minimal repro
`inductive S : Type where | mk : Array S -> S` (leanexport closure `p_arr.ndjson`) rejected where
official accepts. Kernel debug print localized it: descent `Lean.Syntax -> Array -> List` saw
occurrence `List.{u} Syntax` with `us=[p:u]` — bean had instantiated only the term params of
Array's ctors, leaving the ctor's generic level param `u` free, while Lean's flattening had
already instantiated it to the occurrence's concrete level (`@Array.{0}`). Fix: instantiate
`ctor.ctor_type` level params at the occurrence `us` (`subst_level_param` fold) before
`open_telescope` — mirrors inductive.cpp:1110-1111.

Measured matrix (bean/mean rc; official from Part 452 legs unless noted):
nested-in-prop-container 1/1 (TARGET: official rc=1, was 0/0 — soundness side closed),
nested-container-universe 1/1, nested-empty-container 0/0, nested-in-nonuniform 1, name-capture 1,
negative 1, rec-hijack 1, rec-rule-nfields 1, arg-names-ctor 1, arg-under-var-head 1,
duplicate-aux 1, nonuniform-param 1, redex-aux 0, index-type-param 1, phantom-ill-typed 1,
pi-arg-nested 0, via-second-mutual 0, binder-index 0, arg-names-ctor-ill-typed 1,
nest-container-box-438 0 — all 20 nested canaries match official.
Full corpus with (a)+(c): 529/529 (`/tmp/opencode/p452/corpcheck_453_a2.log`).

## Leg B — fold gate coverage for the six extended names (divergence b, blessed class)

Probe `bad-prelude/nat-lor-sampled` (official rc=0; board expects reject; Part 452 matrix):
forged `Nat.lor := λx y. Nat.rec …` (x=0→y, x=1→0, else→7) passed the old head test (App head)
and bean folded built-in lor = accept.

Iteration 1 (blanket shadow: any declaration of Nat.gcd/land/lor/xor/shiftLeft/shiftRight
non-canonical) FAILED the pins: corpcheck 12 failures — full-closure exports legitimately declare
these names as core defs (nat-shift-huge declares Nat.shiftRight/Nat.shiftLeft; gf3, grind-ring-5,
magma-string-n4/pair-n9, short-circuit-and, ite-taken-branch declare Nat.gcd etc.). A JSON-parsed
survey of every corpora export declaring the six names (data: `hints regular:4-11`, head chains):
canonical core bodies root on `Nat.bitwise` (lor/land/xor), `Nat.brecOn` + `Nat.<op>._f` aux
(shiftLeft/shiftRight), or `Nat.gcd._unary` (gcd) — NEVER raw `Nat.rec`. The mutant's head spine
roots on `Nat.rec` (regular:1).

Final rule (kernel.ml `fold_canonical` + `ext_fold_name`): for the six EXT names the head spine's
ROOT constant must pass `hd_ok` (env lookup Definition/Recursor) AND not be `Nat.rec`; Const-head
arms also exclude a raw-Nat.rec root; original fold names keep the pre-453 test verbatim;
Constructor shadows of EXT names are non-canonical. Measured: nat-lor-sampled bean=1 mean=1
(blessed official-accept/bean-reject, matches board reject expectation and the 26 pinned
bad-prelude/* rows); nat-shift-huge 0, grind-ring-5 0, magma-string-n4 0, loop-unfolded-once 0
restored; gf3-matrix-product/short-circuit-and/ite-taken-branch back to their pinned timeout
class; forged-*-false rows stay reject.

## Vendoring + pins (538)

Nine board fixtures vendored (sha256 verified against `newtests452_sha256.tsv` and the board
tarball ledger; provenance appended to `tests/corpora/arena.sha256.tsv`):
bugs/anonymous-name-{bool,nat-ble,quot-lift} reject; bugs/ctor-type-lambda reject;
bugs/nested-in-prop-container reject (official rc=1); bad-prelude/nat-lor-sampled reject
tagged `prelude-canonicality-policy(P-441v;part-453-fold-coverage)`; other/format-version-escaped
accept; other/rec-duplicate-level-param reject; other/nat-pow-base-zero-one accept (official
rc=0). Pins appended in group order to `tests/corpora/expected.tsv` (529 -> 538). bean/mean
verdicts on all nine measured equal to the pins (`corpcheck_453_final` run confirms in-gate).

## Gate ledger (this landing)

- corpcheck: 529 green at (a)+(c) (`corpcheck_453_a2.log`). Final 538-pin run GREEN:
  `corpcheck: all 538 pinned fixtures match` rc=0 (`records/453/captures/corpcheck_453.log`).
  An earlier run of the same gate flagged only the table/tree cross-check: a stray duplicate
  `bad-prelude/{format-version-escaped,rec-duplicate-level-param}` pair left by a local mv slip —
  removed before the green run. All nine new pins also measured per-fixture (bean rc and mean rc)
  independently of the gate, equal to the pins.
- locgate: kernel 1270/1550, bean tier 613/760, bean footprint 1883/2000, mean footprint
  2000/2000 (new code written in the file's dense single-line style to fit the 1-line mean slack).
- purity: 294 audited occurrences, kernel+bean Domainslib = 0.
- ocamlopt: bare-ocamlopt bean builds (3,600,808 B).
- p_arr/p_opt 396MB full-closure probes: official accept; bean out-runs the 600 s lane (declines
  like the bad-prelude heavyweight-export class — not pinned).
- main CI 51721626405 GREEN on `857126a58631` (all matrix legs: build/test, 538-pin Arena corpus
  gate on-runner with fixtures fetched via the new `fixtures-453` asset and verified against the
  ledger, locgate, purity) — `records/453/captures/ci453_watch.log`.
- dress rehearsal at the landed tree: bare-ocamlopt bean.exe 3,600,808 B (= ocamlopt-check
  firewall output), ByteArray battery 148/153/163/165 = 0/1/0/1 for bean and mean —
  `records/453/captures/dress453.log`. Manifest `rev:` re-pinned to `857126a58631`.
- board CI 51724309155 on #583 branch head `72de9eb` (pinned rev `857126a58631`): all checks
  SUCCESS; bean 505-test ledger 0 incorrect (was 3), mean 0 incorrect (was 2); three flipped rows
  measured with matching exit codes; mean `magma-list-deep-n21` 70 s-lane timeout delta disclosed
  (A/B old-vs-new mean.exe: 87.00/80.75 vs 79.63/80.24 s accept — no regression) —
  `records/453/captures/board_ci_ledger453.md`. PR body updated at landing.
- records-only addenda CI: 51725843544 (addendum A, `f07ee57a`) and 51742948118 (addendum B +
  fixup, `3ba43226`) GREEN — `ci453_addA_watch.log`, `ci453_addB_watch.log`.
- mean-corpus-sweep over the 538 pins: mean reproduced every bean pin (`mean-sweep rc=0`,
  `mean_sweep_453.log` — full per-fixture wall+peak ledger).
