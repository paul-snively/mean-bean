# Part 444 trace — P3.2.0-G legs 1+2: the four board-scored unsound accepts, closed by measurement

## 1. Mandate

Close the soundness side of P3.2.0-G: the four fixtures where bean (and mean) ACCEPT while the
pinned official REJECTS — `arena/bugs/string-fold-instance`, `arena/renovation/bad/{016_SBoolRules,
053_KRecNotK, 054_KRecK}` (the board-scored UNSOUND rows of the Part 441 §Q join; PLAN-441 pins
`accept gap-false-accept(PLAN-441)`). Per the exactness law the pins were DERIVED from pinned-
toolchain measurements, not chosen: each official verdict was re-measured on this part's final
binary state before pinning. Records: `records/444/` (`trace444.md`, `census444.md`, carrier
confs, `tools/canon443.ml`, `captures/`).

## 2. Ground truth (official, pinned toolchain)

Carrier battery `batt_gt444.conf` + `records/441/batt_run.sh` (carrier only: launch, timeout,
raw rc): `elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export <fixture>.ndjson`
(timeout 120 s each). Log `captures/official444.log`; messages `captures/official_<name>.out`:

- 016_SBoolRules rc=1 — `Invalid recursor SBoolRules.rec`
- 053_KRecNotK rc=1 — `Invalid recursor KRecNotK.rec`
- 054_KRecK rc=1 — `Invalid recursor KRecK.rec`
- string-fold-instance rc=1 — `while replaying declaration 'bad': (kernel) declaration type
  mismatch, 'bad' has type Eq (String.ofList (List.cons (Char.ofNat 65) List.nil)) …`

All four bean/mean runs (pre-fix, recorded Part 441 §Q): ACCEPT — genuine false accepts.

## 3. Forensics (`tools/canon443.ml`, the Part 443 analyzer extended with recursor summaries)

**Where `Invalid recursor` lives in 4.38.** The string is NOT in the C++ kernel: `grep -rl
'Invalid recursor' ~/.elan/toolchains/leanprover--lean4---v4.38.0-rc1/lib` hits
`Lean/Replay.olean.private` / `libleanshared.so`; the source is `src/Lean/Replay.lean` (fetched
at tag v4.38.0-rc1): when replaying an export the loader REGENERATES each recursor from the
validated inductive and compares — `if ! (info == info') then throw <| IO.userError
s!"Invalid recursor {ctor}"` (line 192), where `info'` is built with the kernel-derived fields,
and the stored recursor's `k` flag is taken from the export (line ~130 `isK := val.isK`). The
admissible-export law bean must mirror: the exported recursor must EQUAL the generated one —
in particular its `k` flag equals the covered inductives' `isK`, and computation `rules` exist
only where the inductive's `hasLargeElim` licenses them (the regeneration carries rules only for
large-elim inductives).

**Export facts (canon443 dumps).**
- `016_SBoolRules`: type `SBool` declares `isK:false, hasLargeElim:false` (all five flags
  declared, export 3.2.0), but `SBoolRules.rec` carries `numMinors=2` and `rules=[{ctor:c0,
  nfields:0, rhs}, {ctor:c1, nfields:0, rhs}]` with `k:false` — reduction rules the validated
  inductive cannot license → official reject.
- `053_KRecNotK`: `rec k:true` vs type `isK:false` → mismatch.
- `054_KRecK`: `rec k:false` vs type `isK:true` → mismatch (opposite direction; 053's export
  literally spells the recursor `k` field inverted, 054 inverts the type flag relative to a
  legitimate K recursor shape).
- `string-fold-instance`: `seven : OfNat Nat (lit 65) := OfNat.mk Nat 65 (OfNat.ofNat Nat 7 …)`;
  `bad := Eq.refl (String.ofList (cons (Char.ofNat (OfNat.ofNat Nat 65 seven)) nil))` declared
  `Eq String (that) (String.ofList (cons (Char.ofNat (OfNat.ofNat Nat 65 (instOfNatNat 65))) nil))`.
  Lean whnf resolves the instance: `OfNat.ofNat Nat n inst` δ-reduces to `inst.ofNat`, so the LHS
  char is `seven.ofNat` = 7 ("\a") and the RHS is 65 ("A") → kernel type mismatch. bean's
  `String.ofList` fold read the OfNat INDEX (65) and folded both sides to "A" → accept.

## 4. The fix (legs in both scanners and the shared kernel)

**Leg 1 — recursor flag admissibility (bean_scanner.ml + mean_scanner.ml, identical laws).**
`handle_ind` builds `tflags` (declared five-flag group per type name id) and, per recursor:
declared `k` must equal every covered type's declared `isK` (else `Bad "Invalid recursor <name>:
the k flag differs from the inductive's declared isK"`); non-empty `rules` require every covered
type's `hasLargeElim` (else `Bad "Invalid recursor <name>: computation rules require
hasLargeElim"`). Vacuous exactly where 4.38 is vacuous for 3.1.0 exports: no flags group
(`flags5 = None`) and no recursor `k` key → 4.36-derived semantics unchanged (init-prelude and
every 3.1.0 corpus row re-verified accept). Kernel-side `derive_inductive` continues to validate
each declared flag against Lean's admissibility rules before use (Part 442 law).

**Leg 2 — OfNat-instance gate at the str fold (shared kernel/kernel.ml).** New `and`-member
`oflist_chars_canonical env e` gates the `String.ofList` whnf fold (fold site in `loop`): the
fold may run only if the argument is a canonical cons/nil spine and every element is either a
bare Nat literal under `Char.ofNat`, or `Char.ofNat (OfNat.ofNat Nat lit inst)` whose INSTANCE
resolves, under the export's own env, to the SAME literal `lit` (whnf of the whole OfNat app is
compared with `B.def_eq_other` against the index literal). A contradicting element loses the
shortcut and the export's own bodies decide — which is exactly what official does, and the
fixture then rejects kernel-side (`body type mismatch at line 10324`, bean AND mean, rc=1).
The index-reading fold is NOT removed: it is load-bearing for resolvable-instance exports (§5).

## 5. Design iteration (corpcheck-era regression caught and fixed before landing)

The first gate draft used the existing kernel helper `const_is` for the spine/element heads, and
`local/good/bugs/str-lit-utf8` (an official-ACCEPT fixture whose `Eq String "é€😀" (ofList of
instOfNatNat-resolvable chain)` proof `rfl` needs the fold) flipped to REJECT. OCaml-side
diagnostics (temporary `Printf.eprintf` probes in the gate, removed before landing) localized the
failure to `spine`: `const_is` requires a `Const (m, [])` — EMPTY level args — true for Nat/ctor
heads in Part 443's checks but FALSE for `List.cons`/`Char.ofNat`/`OfNat.ofNat`, which all carry
level params and appear with `us:[0]` in the export. Fixed by a local name-only `cname` helper
inside the gate; `const_is` untouched. Re-measured: `str-lit-utf8` bean/mean rc=0, `init-prelude`
rc=0. Law recorded: prelude-shape gates must match heads by NAME and treat levels separately.

## 6. Pins

Four rows in `tests/corpora/expected.tsv` flipped `accept gap-false-accept(PLAN-441)` → `reject`
with closure tags (full text in `census444.md`): `ofnat-instance-resolves-before-literal-fold(P-444;
official-measured-reject-2026-12-22)`, `recursor-rules-require-hasLargeElim(P-444;…)`,
`recursor-k-flag-must-match-declared-isK(P-444;…)` ×2. Remaining `gap-false-accept` ledger: the
3 corner-case rows (not board-scored; outcome `either`) — P3.2.0-G soundness side CLOSED for the
board-scored class.

## 7. Verdicts, sweeps, gates

- bean AND mean on the four fixtures: rc=1 (battery `batt444.conf`, log `captures/beanmean444.log`,
  messages in `captures/bm444/*.err`; mean mirrors bean exactly, same line numbers).
- Corpcheck run 1: **all 529 pinned fixtures match** (`captures/corpcheck444_run1.log`, rc=0) — no
  collateral flips anywhere on the corpus, including all 127 recursor-bearing 3.2.0 blocks and the
  whole str-lit battery.
- mean sweep (`scripts/mean-corpus-sweep.sh`): **529 fixtures, 0 divergences from bean pins**
  (`captures/mean444_sweep.log`).
- `dune runtest --force` rc=0 (4 groups, 65 tests; `captures/runtest444.log`).
- locgate GREEN: kernel 1151/1550 code-only (gate cost +22), bean footprint 1730/2000, mean
  footprint 1862/2000. purity GREEN (307 audited occurrences, rc=0). ocamlopt GREEN (bean
  bare-ocamlopt, 3 532 664 B).

## 8. Perf attribution (solo, sequential, final binary; walls vs Part 443 solo baselines)

`grind-ring-5` 32.98 s / 1 554 004 kB @accept (443: 33.38/33.32 s @1.554 GB); `beta-ladder` 7.19 s
(7.15); `magma-string-n4` 10.97 s @reject (10.55; gap-perf row, verdict unchanged);
`magma-string-pair-n9` 11.22 s @reject (10.79); cslib prefix (`/tmp/opencode/probe442/
cslib_trunc442b.ndjson`) bean 33.58 s / 2 361 500 kB rc=0 (443: 33.61 / 2 343 400), mean 47.10 s /
1 804 908 kB rc=0 (47.10 / 1 809 264). The str-fold gate costs at most noise; no perf lane moved.

## 9. Census delta and landing

On the Part 441 §Q join (480 board fixtures; bean OK 401 / DIVERGE 79, mean OK 400) this part
closes four exactness divergences: bean **405/480 exact**, mean **404/480**; divergence classes
now: 31 false rejects, **3** false accepts (corner-cases, unboarded), 21 byte-array declines,
18 perf no-verdicts, + the blessed/no-verdict rows unchanged. Board-scoring join: UNSOUND 4 → **0**
(OK 394 → 398 of 480 board-scored rows). Live-corpus wrong verdicts 35 → **31** (all false
rejects). Arena resubmission remains owner-gated; the acceptance-expectation gap is now the
false-reject class plus the unboarded corner-cases.

**Landed:** `main` = `2c0a4fe0a8dc99f8f6d7c413679dac59ed3ba65b` (jj `ywptvtvt`), parent
`7f13ceb26241` (Part 443 record fixup); landing-record fixup (PLAN Landed line + this section)
`e5e8822b7fafab24f55ba24b6f92f4908c7ff856`; both pushed to origin 2026-12-22.
