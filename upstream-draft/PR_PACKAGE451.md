# lean-kernel-arena resubmission — PR package (Part 451 era)

**Owner gate lifted 2026-12-24 (owner "go"); submission authorized this session.** Context: bean and
mean were on the board via PR #468 (merged 2026-12-17) and were removed by the renovation merge
`69a62f6` (2026-12-19) with the note that checkers can come back once they support export format
3.2.0. They now do — fully, with the v4.38.0-rc1 kernel semantics the renovation shipped. This is a
re-registration, not a first submission.

## What is submitted

`checkers/bean.yaml` and `checkers/mean.yaml` (validated key-by-key against `schemas/checker.json`
from current `master`: `ocaml` in the `language` enum; only allowed keys; `additionalProperties:
false` satisfied; required `run`+`language` and the git-checker variant satisfied; `rev` is a 40-hex
hash). No `declines:` entries at all — an owner ruling (2026-12-22) is that both checkers run EVERY
fixture and recorded gaps score honestly.

The old manifests' `./bean` invocation is fixed: bean and mean now build to and run `./bean.exe` /
`./mean.exe`, so cloning the entrant repo into the checker work directory cannot collide with the
source directories `bean/` and `mean/` (the exit-126 failure mode that killed the first run).

## PR title

Re-add bean and mean: OCaml kernel verifiers with full 3.2.0 export support

## PR body

Two independent Lean 4 kernel verifiers in OCaml, neither built on Lean's own kernel — returning to
the board with full export-format 3.2.0 and v4.38.0-rc1 semantics after the renovation removed them
(they were board entrants via #468 until merge `69a62f6`).

**bean** — Stdlib-only: kernel+bean footprint **1,881 audited code-only lines** (1,269-line shared
kernel functor + 612-line backend, scanner and driver), built by a single bare `ocamlopt -O2`
command with **no library dependencies at all**, so bean adds no TCB.

**mean** — the same audited kernel functor over a library-backed tier (Zarith bignums, hash-consing,
streaming scanner, claim-scheduler wave engine with an opt-in Domainslib pool): mean footprint
**1,999 audited code-only lines**. Its dependency surface (`zarith`, `hc`, `yojson`, `domainslib`)
is disclosed in the manifest. This entry runs mean at its default single-core K=1.

**3.2.0 / 4.38 semantics (measured against pinned `leanprover/lean4:v4.38.0-rc1`).** Per-inductive
flags (`isImpredicative`, `isK`, `hasProjections`, `hasEta`, `hasLargeElim`) are taken as raw inputs
and validated against Lean's admissibility rules (bean also *checks* declared recursor rules against
re-derived ones where the 4.38 kernel does); canonical level comparison (4.38 `normalize`/`imax`
laws), the 4.38 defeq rules (`unitLike`/eta rules, `is_def_eq` proof-irrelevance doctrine), the 4.38
`Quot` rules, name/level/expr index laws, duplicate-declaration law, and surrogate-escape
validation are all implemented as measured. Nat numerals fold by name before delta like the pinned
kernel's `reduce_nat`; String literal folding mirrors `String.ofList`; **ByteArray literals**
(`byteArrayVal` lowercase-hex law, `ByteArray.size`/`ByteArray.getAsNat!` fold arms, literal-under-
projection to the canonical `Array.mk`/`cons`/`UInt8.ofNat` data chain, `String.0` → UTF-8-bytes
ByteArray) close the last unimplemented format class.

**Corpus.** Both checkers are pinned against this arena's own renovated corpus: 480 board fixtures
vendored byte-for-byte (sha256 ledger-verified, 480/480, `tests/corpora/arena/` fetched from the
published tarball pinned in `fixtures.lock`) plus 49 committed local controls = 529 pinned rows. At
the submission rev: bean **529/529** and mean **529/529** (mean's K=1 sweep, 0 divergences from
bean's pins; K=2/K=4 conformance ladders 528-identical stderr, one known envelope row), verified
locally and on CI hardware.

**bad-prelude/* (26 rows).** All 26 board tests declare `outcome=reject`; bean and mean REJECT all
26. The pinned leanchecker measures 20 accepts / 6 rejects on those bytes and its own manifest
declines the class un-run; the official-accept/bean-reject delta is a deliberate, recorded policy
(our prelude-canonicality guard rejects shadowed/contradicting prelude declarations at the built-in
fold site rather than delta-unfolding them).

**Honest gaps, stated not buried.** Heavy perf rows that no verifier finishes in-lane score as
timeouts — e.g. bean's slowest fixture-class accept (`magma-string-pair-n9`) measures 759 s / 3.8 GB
on a long lane, outside the 600 s ceiling; the grind/init/magma no-verdict class is pinned with gap
tags, walls, peak RSS and the pinned-toolchain ground truth in `tests/corpora/expected.tsv` +
`PLAN.md`. bean's intern-table recycle cap and memo caps are disclosed deliberate memory bounds;
judgment is content-based throughout.

**Exit codes.** `0` accept, `1` reject, `2` decline, anything else a checker bug; a wall kill is
recorded as `timeout`. Each `run:` guards the input path so a missing fixture exits 3 (error) rather
than being recorded as a semantic decline.

**Verification at the pinned rev** `23f8f4877a676063645f75fdf7464f7d4f07c78c`: repo CI green (the
529-fixture corpora gate, the bare-`ocamlopt` firewall, the LOC budget — all enforced on-runner by
audited binaries), 16 tests green, and a 21-family differential/crowbar battery green. Dress
rehearsal of both manifest `build:`/`run:` commands was executed on a clean checkout of the pinned
rev immediately before submission (bean.exe 3,589,800 bytes, byte-identical to the audited-firewall
build; representative ByteArray fixtures scored 0/1/1/1 exactly as the board pins them).

## Reviewer notes

- bean's `build:` is deliberately one bare `ocamlopt` command — that command *is* the claim.
- Both manifests point at the same `url`/`ref`/`rev`.
- Timeouts: we declare 600 s; where a test declares a smaller limit, that one wins.

## Mechanical steps (executed 2026-12-24)

1. Fork `paul-snively/lean-kernel-arena`; branch `re-register-bean-mean` created from arena `master`
   `933727a` ("Add 9 tests found by differential testing against the official checker", #578).
2. Both YAMLs added byte-identical to `upstream-draft/checkers/` (md5-paired `432c8b0e…` / `011e40f7…`).
3. Pushed to the fork; **PR #583 opened** against `leanprover/lean-kernel-arena` `master`
   (<https://github.com/leanprover/lean-kernel-arena/pull/583>), mergeable.
4. Board CI run 51690134760: `Build checker` GREEN for both bean and mean on board runners;
   `Run checker on tests` in flight for both (watch + job captures land in `records/452/captures/`).
