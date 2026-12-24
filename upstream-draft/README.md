# Upstream submission drafts — SUBMITTED: #468 merged, renovation-removed, resubmitted as #583 (2026-12-24)

> **STATUS 2026-12-24 — read first.** Owner lifted the gate ("go", at the Part-451 close-out):
> **resubmission opened as [lean-kernel-arena PR #583](https://github.com/leanprover/lean-kernel-arena/pull/583)**
> — branch `re-register-bean-mean` from arena `master` `933727a`, `checkers/bean.yaml` +
> `checkers/mean.yaml` byte-identical to this directory (md5 `432c8b0e…` / `011e40f7…`), pinned to
> mean-bean `23f8f4877a676063645f75fdf7464f7d4f07c78c` (Part-451 CI-green head; code `ce04a10fffeb`).
> Manifests now build/invoke `./bean.exe` / `./mean.exe` (fixing the exit-126 `./bean: Is a
> directory` collision from the first manifests). Dress rehearsal of both `build:`/`run:` legs ran
> on a clean checkout of the pinned rev before submission (`records/452/captures/`); PR-package text
> in `PR_PACKAGE451.md`. History: first submission #468 MERGED 2026-12-17; removed by the renovation
> merge `69a62f6` (2026-12-19, 3.2.0 requirement); bean/mean now read 3.2.0 fully (ByteArray
> literals closed with Part 451). Board CI on #583: in flight (`records/452/captures/`).

> **STATUS 2026-12-15 08:0xZ — read first.** The owner answered **"Not yet — hold"** at 01:0xZ; nothing is
> forked or PR'd. P9e re-measured the grh battery at the pinned rev `5943ac4d7540` and the re-measurement
> **opened two STOP-AND-ASK items (PLAN parts 424/425)**: bean's `compact_slice632966` 4 GB accept claim
> (bean.yaml ~line 174) and mean's 632966 4 GB accept claim (mean.yaml ~line 143) no longer hold at this rev —
> both flips are **measured and attributed** (bean's +527 MB pinned to the P9f cure landing itself, the sole
> commit between an accepting build and main). Those two grh paragraphs therefore **stay untouched, claims and
> all**, until the owner rules; every other claim in both drafts was re-verified at this rev this session
> (purity 40/97/141, pins 227/227, crowbar 10 M and 20 M/family both rc=0 10/10 PASS). Ledgers:
> `/tmp/opencode/p9e/rows{,2,3}.tsv` + `notes.md`, `/tmp/opencode/crowbar/rows.tsv`.

> **Refresh 2026-12-14c (post-cure)**: both checker YAMLs re-pinned to the landed cure head `5943ac4d7540` > (P9f cure, PLAN part 422; CI 49423912719 GREEN, 0 failed steps; locgate 537/939/1476/1618 code-only; > bare-ocamlopt bean binary 3,487,400 B; purity ledger kernel 40 / bean 97 / mean 141, total 278). > bean.yaml's crowbar paragraph now records the cure: the 10,000,000-runs-per-family campaign is **rc=0, > 10/10 PASS** at this rev, `whnf-idempotent` included; both descriptions carry the owner-ruled (C) > disclosure "Known limitation (representation identity)" (bean recycles its intern tables at 1,000,000 > entries; judgment is content-based; no verdict depends on node identity). Prior refresh 2026-12-14b: > re-pinned to `5b2751cdd6ff` (P9c: divergence #3 cured, PLAN part 419; CI 49274098373 GREEN; locgate > 537/938/1475/1617; bean binary 3,483,128 B), where the same campaign had found the `whnf-idempotent` > counterexample that part 422 now cures. Prior refresh: 2026-12-12 — both checker YAMLs re-dated and re-pinned to the landed chain — P8b
> table-granular memo caps `609413da47bb` (CI 48952679364 GREEN) → P6a mean scanner purity `fc11620378ff`
> (CI 48969837100 GREEN) → P-5d bean Nat tail-purity `ae27ea119fe8` (CI 48978920272 GREEN; corpcheck 227/227 +
> locgate GREEN on-runner). bean.yaml and mean.yaml `rev:` both pinned to `ae27ea119fe8`; purity ledger at this
> head: kernel 32 bridge occurrences, bean 95, mean 140; footprints 1,449 (kernel+bean) and 1,561 (kernel+mean)
> code-only, bean tier 527, locgate GREEN. P5 torture evidence now measured at this head: crowbar 10 M campaign
> 10/10 PASS in 150.16 s (part 341) and the grh battery + reps (part 343, with the P8b memo-memory trade
> disclosed). Sutherland leg and the publication ask are the remaining items. The submission HOLD stands: the
> owner declined publication on 2026-12-10 (part 291); the ask happens only with explicit owner sign-off.
> Historical paragraphs below keep their rev-labelled provenance.

Draft Arena checker definitions for <https://github.com/leanprover/lean-kernel-arena>
(`checkers/*.yaml`). **Publishing anything upstream requires an explicit owner
sign-off** (PLAN.md owner-decision rule); nothing in this directory has been
pushed to the arena repo. **OWNER GATE 2026-12-10 (PLAN part 291): the owner declined submission this
session and ruled that the purity conversions land before any Arena publication; these YAMLs stay local
drafts.** Both drafts describe buildable, runnable programs, refreshed 2026-12-10 at `main`'s
landed head `96d7cf5a8ed6` — the chain install landing `9ba2de1d` (CI 48452630443) → mean Nat guard `1b486091`
(CI 48470661516) → divergence-#8 cure `2f0087db` (CI 48501788894, PLAN parts 276-287) → locgate retirement
`beec5332` (CI 48588824749, PLAN part 293) → P-1..P-3 purity increment `96d7cf5a` (PLAN part 298; five-leg gate
green incl. all 227 pins, kernel purity hits 78 -> 23; CI 48639405085 GREEN 32m52s): `bean` builds with one bare
`ocamlopt -O2` command and matches all 227 pinned verdicts (`corpora-check` rc=0), and `mean` builds with
`dune build` and reproduces every one of them with zero divergences in both gate lanes (462-row differential at
the guard head, PLAN parts 274-275/282; re-verified at this head by the landing gate and the 1,736-row exposure
sweep, parts 287-288) —
`mean`'s eligibility as a *separate entrant* is its own owner decision, since its
audited tier depends on the contracted TCB (hc, yojson, zarith, domainslib).

Verified against the arena sources on 2026-12-01 and re-fetched from `master` on
2026-12-06 (the repo has no `main`):

- `schemas/checker.json`: required fields are `run` and `language`; a git-based
  checker also needs `url` (plus optional `ref`/`rev`, which render as
  `ref (rev7)`). `additionalProperties: false`, so only
  `version|language|description|url|ref|rev|dir|build|run|timeout|disable|declines|threads`
  may appear. **`ocaml` is already in the `language` enum** — no upstream schema
  change is needed; bean and mean would be the arena's first OCaml entrant
  (existing languages: rust ×12, lean ×7, cpp ×2, haskell ×2, and one each of
  aver, cobol, csharp, fortran, java, python, solidity, tex, vow, x86).
- `lka.py` maps the checker's exit code exactly the way bean already reports:
  `0 → accepted`, `1 → rejected`, `2 → declined`, anything else → `error`, and a
  wall-clock kill is recorded as `timeout`, which the schema describes as
  "treated like an error, i.e. as declined". So bean needs no wrapper
  shim; a crash (`exit ≥ 3`, "checker bug" in bean's convention) surfaces as
  `error`, which is the honest mapping.
- The run command receives the export path in `$IN`.
- Timeouts: prefer the checker's own `timeout:` field — the arena kills the whole
  process group then; wrapping `run` in `timeout` is explicitly discouraged. The
  schema also notes "where the test sets a time limit too, the smaller one
  applies", so a checker's own generous limit cannot override a stricter test.
- **Our corpus IS the arena's corpus**: `fixtures.lock` pins
  `leanprover/lean-kernel-arena` release `round-2026-09`
  (`lean-arena-round-2026-09-tests.tar.gz`, sha256 `98a69742…bee0d`) into
  `tests/corpora/arena`, so the 193-fixture differential this repo runs is the same
  material the arena would run bean against. That is what the drafts' `timeout: 600`
  is measured on: at main `8278fb85` in the 4 GB lane, fueled-chain 141.4 s / 129.0 s,
  magma-list-pair-n7 82.9 s / 74.6 s, magma-list-deep-n21 51.0 s, grind-ring-5 19.1 s
  (bean), and 149.8 / 82.0 / 68.1 / 23.2 s (mean). Two corpus fixtures
  (`magma-list-pair-n21`, `magma-list-deep-n36`) exceed even 600 s for bean **and** for
  Lean 4.36's own checker at 4 GB; they are tagged beyond-harness here. **Owner ruling 2026-12-08 (Q4, now
  answered): declare both via the schema's `declines:` field**, and both drafts do —
  `declines: [perf/magma-list-deep-n36, perf/magma-list-pair-n21]`. The name shape was verified against the
  arena's own code rather than assumed: `lka.py` derives a test's name from its `tests/**/*.yaml` path and
  filters `declines` against `test["name"]`, so these entries match, and the fixture is recorded `declined`
  without being run. Leaving them undeclared would instead have the arena score a wall as `timeout`/`error`.
- The dev shell (`flake.nix`) provides `ocaml`, `opam` and `gmp`, so a bare
  `ocamlopt` build (bean) and an opam/dune build (mean) are both buildable there.

`bean.yaml` is the submittable draft (bean accepts every pinned good fixture in its lane). `mean.yaml` is a real
draft, not a stub: it builds with `dune build`, reproduces every pinned verdict with zero divergences, and
`disable:` is deliberately NOT set. **Owner ruling 2026-12-08 (Q11 answered): submit `mean` too**, as a second
entrant, with its contracted TCB (hc, yojson, zarith, domainslib) disclosed in the draft rather than hidden —
which publishing still requires your explicit sign-off for, per the rule above.

Measured ceiling, for honesty (2026-12-06, PLAN part 175; outside the arena corpus —
this is the largest export we hold): the Sutherland-original export (61,570,595,788 B
decompressed, Lean 4.33.1) is **declined by bean and by mean at the identical shared-kernel
recursion guard** (`rec_depth > 12000`, at export line 585,136; bean 71.3 s / mean 106.1 s in
a 4 GB envelope, ~2.06 GB peak), while Lean 4.36's own checker OOM-panics on it — at a 4 GB
ulimit in 44.2 s / 1.66 GB and at an **8 GB ulimit in 179.2 s / 5.62 GB**, both with
`INTERNAL PANIC: out of memory`. Neither outcome is a statement about the export's kernel
validity: one is a declared checker limit, the other is a crash class. Any public write-up of
our results should say this, not imply that a decline on that export is a disagreement with
Lean.

## Which corpus these claims are about (updated 2026-12-08: re-pin authorized, stage 1 measured)

Everything above that says "193 fixtures" or "193/193 reproduced" refers to the corpus this entrant **pins
today**: the released `round-2026-09` tests tarball (`fixtures.lock`, sha256 `98a69742…bee0d`, 3,497,743 B, 193
files), which `tests/corpora/arena/` matches byte for byte, plus 9 in-repo controls (202 pinned rows).

The arena's **live** test set is a different generation, and **owner ruling 2026-12-08 (Q10, now answered) is to
re-pin `fixtures.lock` to it**. The live corpus has been verified rather than assumed
(`/tmp/opencode/repin_live_corpus.sh stage1`, green; PLAN part 245):

- `lean-arena-tests.tar.gz`, 8,788,614 B, sha256 `c097054b…25fd`: **238 exports**, laid out `good/` ×140 and
  `bad/` ×98;
- **all 238 files are sha256-identical to their published `results.json` rows** (ok=238, mismatch=0), and in this
  corpus the directory *is* the published verdict: `good/` → `accept` ×140, `bad/` → `reject` ×98, no exceptions;
- the published metadata lists **278** tests; **40** have no export in the corpus tarball — exactly the **30**
  tests published as `outcome: either` (all `corner-cases/*`) plus **8** large separately hosted exports (`cedar`
  904 MB, `con-leche` 702 MB, `mathlib`, `navier-stokes-euler`, `cslib`, `reachability`, `std`, `init`);
- against our pinned set: all **193** pinned names exist live, **13** byte-identical, **180** re-exported under
  lean 4.36.0 / export 3.1.0, **45** live fixtures outside our pin table (`bugs` 23, `perf` 21, `other` 1; 18
  `good/`, 27 `bad/`) — now **measured** with the landed binaries beside a `leanchecker` reference column for all
  238, default and 6 GB / 600 s slow lanes (PLAN parts 274-280; the slow-lane re-derivation of the 17 `perf`-family
  names is **complete**, ledger in part 280) — and **0** pinned fixtures absent from the live set. **Install status
  2026-12-10: the authorized install (PLAN part 276) has LANDED, CI 48452630443 GREEN: 30 of the 45 are
  repo-committed `local/` fixtures** (25 copied from the live tarball with sha256 provenance in
  `tests/corpora/INSTALL-LIVE.tsv`, plus 5 live fixtures that were already byte-identical pinned controls); the
  pin table is 227 rows, `corpora-check` green on all of them; 20 live fixtures remain uninstalled.

A submission is run against the live bytes, so until the re-pin lands the honest reading of every verdict claim
here is "on the pinned release corpus". The re-pin's later stages: tree diff and duplicate audit (prepared, not
run); bean *and* mean measurement of the whole live set — **done in the default lane at the landed head**
(476 rows, part 274 §5), outstanding in the 6 GB / 600 s lane for the 17 `perf`-family names without a
default-lane verdict (part 275 §2); and the install itself (owner-gated). Any row where bean's honest verdict
disagrees with the published row becomes a STOP-AND-ASK, not a pin.

## Exit-code contract, and the one thing it cannot express (measured 2026-12-07)

Both checkers speak the arena's exit-code contract: `0` accepted, `1` rejected, `2` declined, anything else an error.
What the contract cannot express is *why* a run exited 2. In bean, `exit 2` is emitted for a genuine semantic decline
(`bean/bean.ml:24,27`, printing `bean: declined: <reason> (at line N)`) **and** for an input that could not be opened
(`bean/bean.ml:15-16`, printing `bean: <path>: No such file or directory`) **and** for a wrong argument count
(`bean/bean.ml:11-13`, printing `usage: ...`). Measured on the landed binary: all three exit 2. An arena run would
record the last two as "declined", i.e. as an honest verdict about the export rather than as a harness fault.

So the drafts carry an obligation the exit codes alone cannot satisfy: **the harness must verify that the fixture
path each checker receives exists** before its verdict is reported. Our own scratch tooling was caught by exactly
this — a path typo produced "24/24 fixtures survived the arena wall" when every row was a 0.00 s, 3.6 MB failure to
open the file — and both scratch runners now classify that pattern as VOID instead of a verdict. bean's stdout/stderr
does distinguish them (`declined:` vs `No such file or directory` vs `usage:`), so the check is mechanical.

## What "the reference" means, and what our wall numbers mean (owner rulings Q13, plus a measured caveat)

**Q13, answered 2026-12-08:** "the reference" is the arena's **published rows**, not a checker we run ourselves.
Where a draft quotes Lean's behaviour on material that is *not* an arena test — the grh-lean torture exports, the
Sutherland export — the oracle is our own `leanchecker` 4.36.0 at `ulimit -v 4000000` / 600 s, and the draft says
so in the same breath as the number. A claim measured inside our envelope is labelled as measured inside our
envelope; it is not presented as an arena measurement.

**The caveat a submission must carry (measured 2026-12-08, PLAN parts 244-245).** Every wall in these drafts was
measured on one laptop, and that laptop's single-thread clock is not stable: `scaling_cur_freq` was observed
between 0.8 GHz and 4.9 GHz across its 20 cores *inside a single sampling window* while `x86_pkg_temp` sat at
85-96 °C and a 46 GB background process (`strata-host`, 550 % CPU) held half the machine. The consequence is
direct and reproduced: the same bean binary on the same bytes in the same 2 GB / 30 s lane measured **9.75-29.31 s
(spread 3.01×) when the scheduler chose the core and 8.88-9.15 s (spread 1.03×) when pinned** — and the 29.31 s
run is 0.69 s from the wall that would have made it a `timeout`. Peak RSS, by contrast, is stable to well under
1 % across campaigns (pair-n7 1,653,888 vs 1,658,876 kB; deep-n21 993,744 vs 1,001,428 kB), and one fixture
(`magma-list-deep-n21`) reproduced to 0.3 % across three campaigns six hours apart.

So: **peaks are quotable, walls are quotable only with their commit, envelope and date, and a `timeout` verdict on
a hash-heavy fixture is not by itself evidence.** That is why the drafts quote per-fixture walls as
"measured at <commit>, 4 GB / 600 s lane, 2026-12-08", why the two beyond-harness fixtures are declared through
`declines:` instead of being summarised as timeouts, and why this repo's landing rule is "a green full gate on a
quiet box, with the machine state stamped around the sweep leg" rather than a single lucky run.
