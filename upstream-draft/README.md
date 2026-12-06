# Upstream submission drafts — NOT PUBLISHED

Draft Arena checker definitions for <https://github.com/leanprover/lean-kernel-arena>
(`checkers/*.yaml`). **Publishing anything upstream requires an explicit owner
sign-off** (PLAN.md owner-decision rule); nothing in this directory has been
pushed to the arena repo. Both drafts describe buildable, runnable programs as of
2026-12-06: `bean` builds with one bare `ocamlopt -O2` command and matches all 193
pinned verdicts, and `mean` builds with `dune build` and reproduces the same 193
verdicts with zero divergences (`scripts/mean-corpus-sweep.sh`, PLAN part 157) —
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
  Lean 4.36's own checker at 4 GB; they are tagged beyond-harness here and are left
  undeclared in the drafts — whether to declare them via the schema's `declines:`
  field is open owner question **Q4** (it would change how a good fixture's outcome is
  represented publicly, which is owner-only).
- The dev shell (`flake.nix`) provides `ocaml`, `opam` and `gmp`, so a bare
  `ocamlopt` build (bean) and an opam/dune build (mean) are both buildable there.

`bean.yaml` is the submittable draft (bean accepts every pinned good fixture in
its lane). `mean.yaml` is a real draft, not a stub: at main `8278fb85` mean builds
with `dune build`, reproduces all 193 pinned verdicts with zero divergences, and
`disable:` is deliberately NOT set (whether mean is submitted at all is a separate
owner decision, since its audited tier depends on the contracted TCB).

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

## Which corpus these claims are about (measured 2026-12-07)

Everything above that says "193 fixtures" or "193/193 reproduced" refers to the corpus this entrant **pins**: the
released `round-2026-09` tests tarball (`fixtures.lock`, sha256 `98a69742…bee0d`, 3,497,743 B, 193 files), which
`tests/corpora/arena/` matches byte for byte.

The arena's **live** test set is a different generation. From the published `results.json` (2026-12-06,
git_revision `99217941`) and the site's `lean-arena-tests.tar.gz` (238 `.ndjson` files, tests over 10 MB excluded):
all 193 pinned fixture *names* exist live, but only **13** are byte-identical — **180** were re-exported under
lean 4.36.0 / export 3.1.0 — and the live set carries **45** fixtures this entrant has never run (e.g.
`perf/grind-field-kernel-cancel`, `perf/loop-unfolded-once`, `bugs/nat-shift-huge`). A submission is run against the
live bytes, so the honest reading of every verdict claim here is "on the pinned release corpus". Closing that gap —
re-verifying on the live corpus, or re-pinning `fixtures.lock` — is an owner decision (PLAN STOP-AND-ASK Q10); the
first stage of it is already prepared as a scratch-only drift probe (`/tmp/opencode/corpus_drift.sh`).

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
