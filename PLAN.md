# mean-bean: a functorized Lean 4 kernel with two auditable frontends

Design source: the 16 documents in `gemini/` (canon.md … well-duh.md) — local
design notes, not committed to this repo.

## Goals

One shared, full-soundness CIC kernel (`Kernel.Make(B : BACKEND)`, pure
Stdlib — 956 lines measured at P1 completion) instantiated twice. The audit
promise, enforced by the LOC firewall, is two-tiered but bounded at the same
line: **≤ 1,600 auditable lines per verifier** — kernel + bean ≤ 1,600,
kernel + mean ≤ 1,600. Renegotiated 2026-11-28, in the open, and *final*:
the acceptance claim is fixed — **every good Arena fixture accepted, zero
policy declines** ("otherwise, what exactly are we claiming?") — and pricing
the K-style (49 good fixtures), index-aware (8) and Quot recursor families
kernel-side could not fit a 1,500 wall. 1,600 is the last ceiling still
compatible with "auditable in one sitting"; the wall itself is now hard and
fast, so any remaining pressure falls on implementation density, never on
features. Every line of both verifiers is audited; they differ in trust
base, not in auditability:

- **bean** — *bedrock tier*: kernel + bean ≤ 1,600 total, bean's own files
  ≤ 450 (budget renegotiated 2026-11-27, in the open: the hand-rolled
  Stdlib-only NDJSON scanner — JSON parser, id tables, decline policy —
  plus backend and driver could not fit 300 without cutting audit clarity;
  the then-1,500-line wall held and the kernel trimmed to pay for it),
  **zero external TCB** (Stdlib only). Every line of kernel + bean is
  the audited object — the one-sitting cold-read artifact. Zero OPAM deps,
  compiles with bare `ocamlopt`, passes the entire Lean Kernel Arena suite
  (positive + all exploit fixtures), stack-safe on deep terms, fails on
  Mathlib-scale dumps only via clean error or honest OOM.
- **mean** — *declared-TCB tier*: kernel + mean ≤ 1,600 total, every line of
  kernel + mean audited, but pinned hc/zarith/yojson/domainslib are **assumed
  working as part of the declared trust base**. mean implements no kernel
  logic of its own — its code moves the shared kernel's checks around in time
  (interning, memo tables, arenas, DAG scheduling, parsing), so the four
  libraries carry the machinery and mean needs only ~400–450 lines. The
  bean⇄mean differential turns any library-induced semantic divergence into a
  test failure: the TCB assumption is trust, not immunity. Verifies Sernau's
  grh-lean exports (~4.5–5.2 GB unpacked) in ~1–2 GB RAM on a laptop;
  Sutherland's 61.6 GB original is the stretch goal.

Full de Bruijn honesty: every `ax / def / thm / op / quot / ind / ctor / rec`
is verified from CIC first principles. Recursor and `Quot.*` types are
*synthesized* from the inductive / `Eq` definitions and checked via
`is_def_eq` — never trusted from the export.

Core principles (well-duh.md, the-right-thing-is-the-easy-thing.md):
normalize unconditionally (levels canonical in smart constructors; whnf before
any structural match); immutable locally-nameless data; derive rather than
trust; strip `MData` and handle `Lit` entirely in backends at parse time so
the kernel is literal-blind.

## Repo layout

    mean-bean/
      dune-project
      kernel/   kernel.ml        ~610  library, (libraries: —)          Stdlib only
      bean/     bean.ml          ~185  exe, (libraries: kernel)          Stdlib only
      mean/     mean.ml          ~740  exe, (libraries: kernel hc zarith yojson domainslib)
      tests/                          unbounded LOC, test-only deps
        gen/          QCheck generators (type-directed terms; export mutation ops)
        kernel_props  (kernel qcheck alcotest)     laws + whitebox differential
        backend_props (kernel qcheck alcotest)     bean⇄mean functor instances in-process
        differential  (alcotest)                   bean/mean as subprocesses, corpora
        fuzz.crowbar  (kernel qcheck crowbar)      continuous fuzzing targets
        corpora/
          arena/      gitignored; materialized by scripts/fetch-fixtures.sh
                      from the pinned Arena round release (see fixtures.lock)
          vendor/     curated static Arena fixtures committed here (Apache-2.0,
                      attribution noted) for hermetic offline core test runs
        regress/      laundered QCheck/crowbar counterexamples (golden NDJSON fixtures)
      fixtures.lock   pinned upstream sources: arena round tag, asset URL, sha256
      tcb.lock        mean's declared TCB: pinned hc/zarith/yojson/domainslib
                      versions (assumed working; policed by the differential)
      scripts/  fetch-fixtures.sh, ocamlopt-check.sh, loc-check.sh
      .github/workflows/ci.yml   build + tests + firewall checks; CI badge source
      PLAN.md   this plan, at repo root
      README.md GitHub front page

## Dependency firewall (mechanical, not aspirational)

bean stays Stdlib-only via three independent CI locks:

1. `ocamlopt -O2 kernel.ml bean.ml -o bean` with **no `-I`/findlib flags** —
   proves zero external deps regardless of switch contents.
2. dune test asserting the `kernel` and `bean` stanzas have empty
   `(libraries)` (or only each other). Test stanzas are the only places
   qcheck/alcotest/crowbar (and mean's four libs) may appear.
3. LOC budget test: `wc -l` kernel + bean files ≤ 1,600; kernel + mean files
   ≤ 1,600 (the audit line); bean's own files ≤ 450 (renegotiated; see the
   bean tier note above). `tests/` is exempt from all budgets.

Whitebox access without breaking bean's audit story: tests instantiate
`Kernel.Make` with the bean backend (and mean backend) directly; bean.ml
stays one 446-line auditable unit (backend + scanner + driver).

## Fixtures and upstream data (no git submodules)

Deliberately **not** git submodules:

- The repo is managed with Jujutsu (jj 0.46); jj has no git-submodule
  support — submodules are invisible in the working copy, not fetched or
  moved with commits, and must be hand-managed via the git CLI.
- Most Arena tests are YAML *specs* whose `.ndjson` data is materialized by
  the arena toolchain (`lka.py` + elan/lean/cargo/python). A submodule would
  import that generator machinery (which we excluded) and still not provide
  consumable fixtures.
- Arena's closed rounds are GitHub releases (`round-YYYY-MM`) shipping
  `lean-arena-round-<round>-tests.tar.gz` + `results.json`, with a Zenodo
  DOI — frozen, hash-pinnable, citable artifacts. This is strictly better
  than a submodule pin for test data.

Mechanism:

- `fixtures.lock` (committed): upstream repo, arena round tag, asset URL,
  sha256, extraction path. Bumping fixtures = a normal one-line commit.
- `scripts/fetch-fixtures.sh` (idempotent): download, verify sha256, extract
  into gitignored `tests/corpora/arena/`. CI caches it keyed on the lock hash.
- Curated Arena static in-tree fixtures (`tests/bugs/…`, Apache-2.0 with
  attribution) are vendored into `tests/corpora/vendor/` so the core
  soundness suite runs hermetically offline; the fetched round suite runs in
  CI and nightly jobs.
- `tests/regress/` (our own laundered counterexamples) stays committed.

Arena checker exit-code convention adopted by both bean and mean:
**0 accept, 1 reject, 2 declined, anything else = checker bug** — which also
sets up the endgame milestone of submitting bean and mean as Arena checkers
upstream (`checkers/*.yaml`).

## kernel.ml — the shared functor (hard cap: 1,150 = 1,600 − the bean tier's 450)

Estimated ~610 at scaffold; measured 956 at P1 completion (the explicit
machines + faithful `infer_proj`/`check_decl` were under-modeled). Component
line counts below are the original sketch.

| Component | Lines | Notes |
|---|---|---|
| `BACKEND` signature | ~45 | abstract `name/level/expr/env/decl`; smart constructors incl. `mk_nat`; `expr_eq`/`expr_hash`; `memo_whnf`/`memo_def_eq` hooks; `reduce_nat_prim` hook; `lookup_decl` |
| Universe levels | ~75 | `mk_succ/mk_max/mk_imax` always canonical → `Level.eq` is `(=)`, `leq` ≈ 12-line match |
| Defunctionalized zipper | ~65 | one tail-recursive `transform_expr` frame stack → `instantiate`, `abstract`, `subst_levels`, `has_fvar`; no stack growth on billion-node spines |
| Tail-recursive whnf | ~135 | iterative `(head, arg_stack)` machine: β ζ δ ι + Proj + `Quot.lift` + K-like subsingleton elimination + `B.reduce_nat_prim` |
| Worklist is_def_eq | ~115 | explicit `(e1,e2)` pair queue; proof irrelevance; binder η; structure η; positive-only closed-term caching |
| Bidirectional infer | ~85 | telescope-peeling loops; Pi → `IMax`; Sort/Const/Proj rules |
| Inductive/rec/quot verifier | ~90 | strict positivity over the whole mutual `I_set`; rec/Quot synthesis + `is_def_eq` compare |

Representation: locally nameless — `BVar of int`, `FVar {id; name; ty}`;
`instantiate` opens binders with fresh FVars (no shifting). Single
transparency mode: defs/abbrevs unfold; theorems/opaque never.

### Edge-case ledger (soundness by construction)

- **#14613 / #14807** — `is_prop` = `whnf (infer e)` is `Sort l` with
  `Level.norm l = Zero`; never syntactic `Sort 0` matching.
- **#14616** — no `_nested` name privileges; auxiliary mutual types verified
  as ordinary members of the mutual block.
- **#14576** — `Proj(S, i, e)`: head `Const` name must match S exactly, S a
  1-ctor non-recursive 0-index structure, params length = S.num_params,
  Prop→Type guard (field in Prop or subsingleton elimination).
- **#14806** — one transparency mode; cache only *positive* closed-term
  `is_def_eq` hits (order-independent equivalence relation).
- **rec-k-lie** — K-like reduction only for inductives flagged at declaration
  time: `is_prop && ≤1 ctor && all ctor args Prop-or-index`, and only when
  indices are `is_def_eq` to the recursor's index args.
- **Nat spoofing** — bean desugars literals only after verifying genuine
  `Nat/Char/List/String` constructor shapes in env; mean gates every Zarith
  fast-path on a cached genuine-Nat verification.

## bean.ml (~185 lines)

- `Bean_backend`: plain variants; `(=)` / `Hashtbl.hash`; identity memo hooks
  (`let memo_whnf f x = f x`); `reduce_nat_prim = fun _ _ -> None`; unary
  `Nat.zero/Nat.succ` chains for literals; `String.mk (List Char)` desugar;
  `Map`/`Hashtbl` env.
- ~85-line specialized NDJSON scanner over `In_channel` for lean4export
  3.0/3.1 keys (`in il ie ax def thm op quot ind ctor rec`), stripping mdata
  and desugaring lits on the fly; clean errors on malformed input.
- ~30-line sequential driver, Arena/comparator exit-code conventions.

## mean.ml (~400–450 lines — the libraries carry the rest)

Reader test (the mean positioning claim): a competent reader should finish
mean and conclude *"this is entirely performance engineering — nothing
pertinent to see here."* Every mean line must pass that sniff test. If a
line makes a **semantic judgment about the type theory** — when iota fires,
how defeq decides, what counts as a genuine Nat, whether a decl is well-
formed — it is a *kernel* line in disguise and must move to kernel.ml, where
the cold audit can see it. mean's permitted vocabulary is only: memoization,
hash-consing, arenas, parsing, in-degree scheduling, discarding data
*after* the kernel has already verified it, and stats. A mean line that
could change a verdict is a design defect regardless of LOC.

Budget note (revised 2026-11-27): the earlier ~740-line sketch predated
library leverage. Under the declared-TCB contract (hc/zarith/yojson/domainslib
assumed working, pinned in `dune`), mean implements only time-management of
the shared kernel's checks, and each component shrinks to what is genuinely
mean's own code:

- `Mean_backend` (~150): `Hc.MakeWeak` hash-consed expr/level (tag-based
  `expr_eq`/`expr_hash`); Zarith `Z.t` literals + the 8 kernel Nat primitives
  (`add mul pow div mod sub beq ble`) gated by genuine-Nat check; Nat iota on
  literal major premises lives here too — the functor stays literal-blind;
  domain-local `Hashtbl` memo caches keyed by tag; DAG-preserving substitution
  cache; concurrent env that drops opaque `thm` proof bodies post-verification.
- Segmented expression arena (~25): 64k-entry paged `array array` for ~1B
  dense `ie` IDs; no giant contiguous reallocs (canon.md streaming trick).
- Streaming ingest + DAG builder (~90): `zstd -dc --long=30 … | mean -` via
  `Yojson.Basic.seq_from_channel`; intern on reader thread; per-declaration
  dependency extraction; `Atomic.t` in-degree counters.
- Domainslib pool (~110): dispatch on in-degree 0; per-domain disjoint tag
  ranges so cons-tables never contend; clean error aggregation, `--fail-fast`.
- CLI (~40): `--jobs N`, `--compare` (challenge vs solution statement
  matching), peak-RSS + timing stats.

## Test framework (property-based; test-only deps)

Stack: **qcheck 0.91 + qcheck-alcotest + alcotest + crowbar** (all in the
opam repo). Test code is exempt from LOC budgets. No Lean toolchain: positive
corpora come from Arena fixtures (exported by real Lean upstream) plus
hand-written exports with known verdicts.

Differential is **two-legged**: bean ⇄ mean, applied at both granularities:
- *whitebox (in-process)*: `Kernel.Make(Bean_backend)` vs
  `Kernel.Make(Mean_backend)` on generated terms — whnf/is_def_eq/infer must
  agree term-for-term.
- *blackbox (subprocess)*: identical accept/reject verdicts + exit codes on
  every corpus, generated, and mutated file.
Kernel internals are policed by algebraic laws instead of a naive oracle.

Generators:
- **Type-directed term generator** (generate a type, then an inhabitant) for
  positive props; unconstrained random splicing for rejection/robustness;
  adversarial shapes: 100k-deep `Nat.succ` chains, 50k-deep app spines, long
  Let towers, `Max/IMax` level soup, `_nested`-lookalike constants, fake
  `Nat`/`Eq` redefinitions.
- **Export mutators** over the golden corpus (no from-scratch export
  synthesis): reindex `ie` refs, swap ctor indices / rec minor premises, bump
  levels past `leq`, drop params, rename `Nat`/`Eq`, splice Arena-bug
  patterns. Expected verdict: reject, unless a classifier proves the mutation
  semantics-preserving; any *accepted* mutation is quarantined for triage and
  becomes a new fixture either way.

Property catalog:

- **Levels** — norm idempotence; `leq` reflexive/transitive/antisymmetric up
  to norm-equality; canonical identities (`IMax u 0`, `IMax u (S v)`,
  `Max (S a) (S b)`); norm preserves leq-equivalence.
- **Zipper/subst** — `abstract ∘ instantiate = id`; no free `BVar 0` after
  instantiation; renaming invariance (verdicts independent of fresh-FVar id
  choice); agrees across bean/mean functor instances on deep spines.
- **whnf** — idempotence; subject reduction on type-directed terms; K-like
  reduction fires exactly when its side conditions hold (and the violated
  mutation is rejected); bean/mean agreement.
- **is_def_eq** — equivalence laws on closed terms (reflexive/symmetric/
  transitive — stresses the #14806 positive-cache design); congruence; η-
  invariance; proof irrelevance on generated Props; order-independence and
  cache-on vs cache-off parity.
- **infer** — inferred types whnf to `Sort`; type-directed terms infer
  successfully; garbage inference fails *consistently* across backends.
- **Inductive verifier** — positivity verdicts match an independent reference
  classifier in the test lib on generated inductive blocks (good and bad);
  synthesized rec/Quot types pass `is_def_eq` against golden exports; every
  rec mutation rejected unless provably benign.
- **bean/mean blackbox** — verdict parity; metamorphic accept-preservation
  (insert `MData`, swap Prop proofs for other proofs of the same type,
  η-expand def bodies, `let` indirections, rename universe params, add
  redundant `Max 0 l`); determinism (`--jobs 1 == --jobs 4` over many seeds;
  stdin pipe == file); robustness (malformed NDJSON → clean error, never
  segfault/uncaught exception); stack safety (deep-spine fixtures pass bean
  with default `ulimit -s`).

Continuous fuzzing + counterexample laundering:
- `.crowbar` targets for functor internals and the export pipeline; overnight
  coverage-guided runs during P5.
- Every shrunk counterexample is serialized (qcheck example-store) into
  `tests/regress/` as a golden NDJSON fixture + expected verdict: property
  failures become permanent arena-style regression tests.

## Phases & acceptance gates

- **P0 Toolchain & scaffold** — opam switch OCaml 5.x + dune; install `hc
  zarith yojson domainslib` (mean) + `qcheck qcheck-alcotest alcotest crowbar`
  (tests only); dune workspace with the dependency firewall; `fixtures.lock` +
  `fetch-fixtures.sh`; choose license (Apache-2.0, matching Arena/Lean
  ecosystem) + LICENSE; commit `PLAN.md`, `README.md`, and
  `.github/workflows/ci.yml` (setup-ocaml, `dune build && dune runtest`,
  ocamlopt/LOC firewall checks, corpus cache) so the CI badge resolves.
- **P1 Kernel core, test-first** — BACKEND sig, levels, zipper, whnf,
  is_def_eq, infer; each component lands with its law suite + bean/mean
  in-process differential running on generated terms.
- **P2 Inductive/rec/quot verifier** — positivity over mutual `I_set`,
  rec/Quot synthesis, inductive generator + reference classifier; all Arena
  exploit fixtures green (`#14576 #14613 #14616 #14806 #14807 rec-k-lie
  constlevels`).
- **P3 bean** — backend + NDJSON scanner + driver; full Arena suite green;
  LOC + bare-ocamlopt gates pass; stack-stress and robustness properties green.
- **P4 mean** — hc backend → Zarith fast-paths (gated) → arena + streaming
  ingest → Domainslib DAG; blackbox differential, determinism, and streaming
  parity properties green.
- **P5 Torture** — mean on Sernau `grh-compact`/`grh` (~4.5–5.2 GB unpacked)
  within ~1–2 GB RAM; overnight crowbar campaigns; Sutherland 61.6 GB
  `solution.ndjson.zst` stretch attempt via `zstd -dc --long=30 | mean`.
- **Upstream** — submit bean and mean as Arena checkers (`checkers/*.yaml`
  PRs to lean-kernel-arena) so the community runs the differential for us.

## Status (live)

- **P0 — done.** Toolchain (opam 5.2 switch, dune, hc/zarith/yojson/domainslib,
  qcheck/alcotest/crowbar), dune workspace, fixtures.lock (Arena round-2026-09,
  193 ndjson fixtures), CI, README/LICENSE, firewalls active and green.
- **P1 — DONE** (increments 1–3). Kernel core complete and gated: BACKEND sig;
  canonical Level functor; defunctionalized Subst walker; whnf machine (peel/
  rebuild, beta/zeta/delta/iota, Lean-faithful `Proj(sn,i)`, `reduce_proj_core`,
  recursor iota with whnf'd major, `expand_other` hidden-node transparency);
  worklist `is_def_eq` (retry-after-whnf, Lam/Pi binding + eta, elim zipping);
  instruction-stack `infer` (imax Pi folding, faithful `infer_proj` with Prop
  guards, `check_level` scoping); `check_decl`/`add_checked` as the only Env
  entry point. **In-process bean⇄mean differential runs** (P1 gate): the bean
  backend is now the library `bean/bean_backend.ml` (tests instantiate the
  real bean instance), `mean/mean_backend.ml` is a real Zarith backend whose
  Nat literals are hidden `Other` nodes (kernel stays literal-blind; whnf
  unfolds them via `expand_other`), and `tests/differential.ml` proves
  defeq/whnf/infer agreement across the two functor instantiations (4 laws +
  literal spots incl. iota-on-literal-major and a 20k-deep literal). 45 tests
  green (20 + 19 + 6): 13 level laws, 3 subst laws, 10 reduction/typing laws
  (whnf idempotence, defeq refl/sym/trans/cong, beta, zeta, renaming
  invariance, infer-whnf-sort, subject reduction on type-directed terms),
  iota/eta/alpha spots, infer accept/reject + decl-reject batteries, deep
  stack tests (50k delta chain, 200k spine/iota). Laws caught: un-peeled whnf
  re-entry, missing Pi-vs-Pi defeq rule, a generator wrapping Prop-typed
  recursor results as Nat. Fixture upgraded to the Lean-faithful
  universe-polymorphic `Nat.rec` (levels [u]). **Lean-semantics backlog
  (needed for Arena *good* fixtures at P3):** proof irrelevance, eta-struct,
  unit-like, Nat-lit offset acceleration (replaces mean v0 literal expansion),
  lazy-delta hints, index-aware recursors,
  eta_expand_iota_reduce_recursor (#12520).
- **P2 — not started.** Arena fixtures fetched but unexercised until P3's
  scanner exists.
- **P3 — in progress.** bean driver + hand-rolled NDJSON scanner exist
  (`bean/bean.ml`, `bean/bean_scanner.ml`), streaming pinned Arena fixtures
  with the 0/1/2 verdict convention; corpus status: **65/122 good accepted,
  0 rejections**, 57 honest declines (K-style/multi-motive/index-aware
  recursor families — P2), **0 bad-fixture accepts**: P2 increment B gates
  (duplicate level parameters, inductive arity + sort-valued final result,
  duplicate constructor names) reject all five formerly gap-tagged fixtures
  and the `gap:P2-decl-gates` tags are retired. Kernel proof irrelevance
  (Lean `is_def_eq_proof_irrel`) and faithful projection field re-anchoring
  landed. Kernel diets (dead `collect_apps`/`reduce_nat_prim`, machine-arm
  compression, then a unified polymorphic-variant visitor `f : B.view * int ->
  [`Keep | `Repl]` for all six traversals) cut the kernel 1054→910. Diet
  guardrail: collapsing `add_checked` into `add_block` looked free until the
  corpus gate caught 014_selfProof — ordinary decls MUST check in an Env
  without themselves; only inductives/recursors insert first (Lean's rule,
  now pinned by comment). Backend diet landed too: bean/mean declare the
  canonical view variants ONCE (self-referential `view`/`level_view`; `expr`
  and `level` alias them — OCaml only accepts the alias in the
  manifest-type direction, probed empirically), and the scanner gained a
  polymorphically recursive `items` parser combinator plus an ordered
  `pick`/Option.map key dispatch. Firewalls green:
  bare ocamlopt compiles
  kernel+bean_backend+bean_scanner+bean; LOC bean-only 409/450, bean
  footprint 1319/1600, mean footprint 1016/1600 (the wall moved 1,500→1,600
  the same day, in the open — see Goals); CI enforces the pinned corpus
  verdict gate (see below).
- **P4 — backend core landed early.** `Mean_backend` v0 (Zarith literals,
  expand_other transparency) is exercised by the differential suite; memo
  tables, hc interning, arena, streaming ingest, Domainslib DAG pending.
- **P5 — not started.** crowbar installed; no campaigns yet.

Next milestone actions: P2 increment C — positivity over mutual `I_set` and
recursor synthesis (kernel-built motive/params/minors/major telescope, defeq-
checked against every exported recursor type). The diet landed first and the
wall moved to 1,600, so increment C spends against the real cap: `kernel.ml`
≤ 1,150 (1,600 − the bean tier's 450-line budget), i.e. 240 kernel lines for
the *whole* good-fixture roadmap — C (100–150), the K-rule variant of the
same synthesis, the index-aware variant (8 fixtures), Quot synthesis, and the
eta/proof-irrelevance hardening that the eta fixtures (108–116) then expose.
Lean prices this as ONE synthesis path with rules/indices as data, not four
features; anything the corpus gate prices above that goes back to the owner
with numbers, in an explicit commit — good-fixture declines are not a
release valve. Property
laws for proof irrelevance and a broader eta suite land with the P1-hardening
backlog (index-aware recursors, eta-struct/fun-eta family 108–116) as the
Arena good-fixture gate demands.

Corpus gate landed: `scripts/corpora-check.sh` runs bean (ulimit+timeout)
against all 193 pinned fixtures and enforces the committed verdict table
`tests/corpora/expected.tsv`; a bad fixture may only exit 0 with an explicit
gap tag, so new unsound accepts and good-fixture regressions fail CI unless
committed as tagged known gaps.

## Known risks / watch-outs

- The BACKEND hooks (`expand_other`, `def_eq_other`, `other_type`) are the
  *only* place where mean can make semantic judgments — that is how
  literal-aware iota and gated Nat primops will land in P4. Each hook has a
  bean-side desugared counterpart; hook equivalence is certified by
  differential laws + golden fixtures, not by reading mean. Keep the hook set
  minimal: every hook is a crack in the "performance engineering only" wall,
  and new hooks need an explicit differential law the day they're added
  (`reduce_nat_prim` was removed as kernel-dead; P4 re-adds it with its law).
- Budget discipline has exactly one binding number: the kernel. The 1,600
  wall minus either tier's 400–450-line backend budget caps `kernel.ml` at
  1,150 (910 today: 240 lines to spend). The full good-fixture roadmap —
  one synthesis path covering no-K, K-rule and index-aware recursor variants
  (~180–260), Quot synthesis (~50–90), eta-struct/fun-eta/proof-irrelevance
  hardening (~40–80) — prices at 270–430 against those 240. The gap closes on
  craft, not features: Lean-style single-path `synthesizeRecursor` (rules and
  indices as data, not separate code paths), the remaining ~30–50 diet lines,
  and mean's scanner being cheap (yojson ingest ≪ bean's hand-rolled parser).
  Renegotiating *features* is off the table by owner decision (all good
  fixtures accepted, no declines; the wall itself is final); if the corpus
  gate shows the families overshooting anyway, the measured numbers go back
  to the owner rather than a family quietly being dropped or the wall moving
  again.
- mean's `Z.t` literals mean Nat iota (`Nat.rec` on a literal major premise)
  and all Nat arithmetic must live inside `reduce_nat_prim`; the functor must
  stay literal-blind. Differential parity + dedicated Nat-lit properties are
  the certification mechanism.
- `hc` intern tables across domains: reader-thread interning + per-domain tag
  ranges (mean-but-tiny.md) rather than a shared weak table.
- Positive-only `is_def_eq` caching keyed on closed terms only; anything with
  FVars must key alongside the FVar context or skip the cache.
- Arena contract: `Init.Prelude` decls, when present, come from official
  releases — bean must resolve `Nat/Char/List/String/Eq` dynamically from the
  stream, never hardcode indices.
- Lean 4 theorems are opaque during checking: δ-unfolding restricted to
  defs/abbrevs in the single transparency mode.
