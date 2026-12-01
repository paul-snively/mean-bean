# mean-bean: a functorized Lean 4 kernel with two auditable frontends

Design source: the 16 documents in `gemini/` (canon.md … well-duh.md) — local
design notes, not committed to this repo.

## Goals

One shared, full-soundness CIC kernel (`Kernel.Make(B : BACKEND)`, pure
Stdlib — 956 lines measured at P1 completion) instantiated twice. The audit
promise, enforced by the LOC firewall, is two-tiered but bounded at the
same line: **≤ 2,200 auditable lines per verifier** — kernel + bean ≤ 2,200,
kernel + mean ≤ 2,200 — with composition caps that keep the number honest:
`kernel.ml` ≤ 1,550, bean's own files ≤ 760 (bumped 620 → 760 on
2026-11-29 for bean's verified Nat arithmetic — a recorded decision, and
bean's diet still contributes to the 2,000 ratchet), and semantic
core (whnf/infer/is_def_eq machines, ι/η/K, recursor synthesis + positivity,
level algebra) ≤ 1,200. The reading claim is **"auditable in a day"**: one
reviewer fluent in CIC and OCaml, working from the rule ledger (each kernel
rule names the Lean 4.36 source line it mirrors and has a pinned test),
reads the core machines at ~100–120 lines/hour and the periphery (JSON
ingest, env/plumbing, smart constructors) at ~400/hour with the bean⇄mean
differential and the 193-fixture corpus gate as evidence — roughly a
working day end to end; past ~2,400 lines we stop calling full Lean-kernel
work one-person-one-day, so 2,200 is *final as the audit ceiling*. The
footprint target is smaller than the ceiling (owner commitment
2026-11-28): once the acceptance claim is actually true — every good
fixture accepted, zero declines, corpora gate green — measured diet
commits ratchet both totals to **≤ 2,000 lines**; diet never precedes
features. The headline that claim supports: a full Lean 4 kernel verifier
under 2,000 lines, passing the entire Arena with no declines, auditable
in a day — ~5–8× smaller than the reference C++ implementation (official
kernel LOC to be measured before the number is printed). Renegotiation record, in the
open: 1,500 (at P1 completion 2026-11-27) → 1,600 (2026-11-28: the
acceptance claim is fixed — **every good Arena fixture accepted, zero
policy declines** ("otherwise, what exactly are we claiming?") — and
pricing the K-style (49 good fixtures), index-aware (8) and Quot recursor
families kernel-side did not fit 1,500) → 2,200 (2026-11-28, owner
decision: the measured C-lit footprint put kernel+bean's diet floor at
≈ 1,860–1,900 *before* the remaining roadmap, and the round's
`results.json` showed the corpus's real wall is **indexed recursors** —
where every sub-1,600 entrant (canonical-min 44/130, evmlean 102, mini
104) falls — not Quot, which 24/26 entrants accept cheaply). The wall
being honest means pressure falls on implementation density, never on
features. Every line of both verifiers is audited; they differ in trust
base, not in auditability:

- **bean** — *bedrock tier*: kernel + bean ≤ 2,200 total, bean's own files
  ≤ 760 (measured 744 at the verified-Nat increment 2026-11-29 — backend
  408 + hand-rolled Stdlib-only NDJSON scanner 302 + driver 34;
  history 300 → 450 at 2026-11-27 → 620 with the literal backend → 760
  2026-11-29 for the verified Nat module, each step a recorded decision,
  never a silent one),
  **zero external TCB** (Stdlib only). Every line of kernel + bean is
  the audited object — the one-day cold-read artifact. Zero OPAM deps,
  compiles with bare `ocamlopt`, passes the entire Lean Kernel Arena suite
  (positive + all exploit fixtures), stack-safe on deep terms, fails on
  Mathlib-scale dumps only via clean error or honest OOM.
- **mean** — *declared-TCB tier*: kernel + mean ≤ 2,200 total, every line of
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
3. LOC budget test: `wc -l` kernel + bean files ≤ 2,200; kernel + mean files
   ≤ 2,200 (the audit line); `kernel.ml` ≤ 1,550; bean's own files ≤ 760
   (renegotiated; see the bean tier note above). `tests/` is exempt from
   all budgets.

Whitebox access without breaking bean's audit story: tests instantiate
`Kernel.Make` with the bean backend (and mean backend) directly; bean
stays one auditable unit (backend + scanner + driver, ≤ 760 lines).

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

## kernel.ml — the shared functor (hard cap: 1,550; measured kernel+bean ≤ 2,200 binds first once bean's tier budget passes 650 — bean's cap is 760 since 2026-11-29)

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

- **Snapshot (2026-12-01, increments 8–10 landed).** Gap tags: **zero**
  (pair-n21/deep-n36 stay `beyond-harness` by owner ruling — bean rides their
  full 600 s lane without crashing). Footprint after the diet ratchet: kernel
  1,208 (cap 1,550), bean tier 574 (cap 760), kernel+bean **1,782** and
  kernel+mean **1,423** — the committed ≤ 2,000 ratchet is MET. All 193 pins
  match on 5.4 (slow lane 4 GB / 600 s), CI green through `cffaad7f`.
  Remaining for "done": P5 torture, upstream YAML sign-off.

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

### Increment C-lit — landed, commit held (2026-11-28, measured)

Nat/String literals are kernel-driven **positions**, backends supply the
meaning: `nat_arity` / `nat_fold` / `offset` / `ctor_form` / `mk_nat_lit` /
`mk_str_lit` / `other_show`. bean verifies with a Stdlib decimal-limb Nat
module (add / sub-trunc / mul / cmp / pred, 10 000-digit cap); mean mirrors it
in Zarith. `tests/differential.ml` polices bean's arithmetic against GMP on
decimal anchors (add/sub/mul/succ/beq/ble across 9-digit, 2⁶⁴±1 and 10²⁰
cases) and pins the claim gap: bean *declines* literal `pow`/`div`/`mod`/
`land`/`lor`/`xor`/shifts, mean computes them — never an unfold, never an
accept. Lean 4.36 semantics pinned from source: `reduce_nat` fires between
whnf_core and unfold_definition and **whnfs the `succ` argument** before
folding (tc436.cpp:668), so a succ-of-recursion chain collapses into one Lit
(both legs agree; the old P1-era "whnf stops at `Nat.succ`" test expectations
were wrong and are fixed); `is_def_eq_offset` (tc.cpp:1021 `is_nat_zero` /
`is_nat_succ`) bottoms out asymmetrically, so `lit 3` vs `succ⁴ zero` stays
non-defeq; literal→ctor conversion skips structure-eta (`Direct` peels without
re-whnf, `Whnf` for the String chain). bean folds a 1 000 000-deep succ chain
to `lit 1000000` in 0.83 s without growing the call stack.

Corpus measured (bean under `ulimit -v 2 GB` + 30 s, all 193 fixtures): **104
of 122 good accepted, 0 bad accepts** (56 bad reject, 15 bad decline), 7 good
declines (6 Quot + fueled-chain), **10 good rejects + 1 timeout — all of them
literal-unrelated**: `init-prelude`, `grind-ring-5`,
`magma-list-{deep-n21,deep-n36,pair-n7,pair-n21}` all fail on the *same*
theorem `Nat.succ_le_succ`, whose proof runs through `Nat.le.brecOn` /
`Nat.le.below` (brecOn over the **indexed** family `Nat.le`); `076_sortElimPropRec`,
`123_accRecType`, `124_accRecReduction` fail with "recursor type mismatch" (same
indexed-recursor family); `091_projProp3` with the Prop-projection guard;
`shared-subterm` exceeds 120 s at 625 MB (Lean caches whnf/infer per
invocation; our memo is ambient-ctx-restricted). Official leanchecker accepts
all of these except `magma-list-deep-n36` (OOM at 4 GB) and
`magma-list-pair-n21` (bad_alloc). Literals were never their blocker: the
blocker is **index-aware recursors**, so this increment's commit is held until
that increment flips them (owner decision 2026-11-28: a good fixture must not
be pinned as a wrong `reject`).

Parked finding: Lean's `infer_proj` applies the Prop-field check only when the
remaining ctor telescope has loose bvars (tc.cpp:251). Implementing that
faithfully (a `has_loose 1 cod` guard, skipping the field instantiation too)
*regressed* `098_projRed` accept→reject, so our ctor-telescope representation
disagrees with Lean's somewhere; HEAD's conservative guard is restored (it
rejects `091_projProp3`, which stays a tagged gap) and the representation
question is open.

Diet landed: the BEAN_DEBUG scaffolding (the `dbg` flag, the `dp`/`dvl` term
printers, and all 9 print sites) left the audited kernel — triage now lives in
`tests/` scratch harnesses, which the firewall exempts. kernel.ml 1442→1402,
zero behaviour change (all suites green, corpus verdicts identical).

### Increment 1 landed (2026-11-28): honest declines + shared-subterm perf

**Decline shim.** The three known-unsound-ish wall hits now raise
`Kernel.Declined` with ledger tags instead of `TypeError`: (1) applications of
opaquely-exported derived recursors of INDEXED families (`below`/`brecAt`/
`brecOn` name suffix on Theorem/Opaque constants) decline with
`index-aware-recursors-(open)`; verified def-exported non-indexed variants
(`Nat.below`, `N.brecOn`, corpus-certified) are untouched; (2) recursor-export
type mismatch declines with `recursor-synthesis-(open)` (bean cannot yet say
which side is wrong); (3) the conservative Prop-projection guard declines with
`infer-proj-prop-guard-(open)` (Lean's loose-bvars condition regressed
`098_projRed`, see parked finding above).

**Perf (shared-subterm gap CLOSED).** The kernel now owns whnf/is_def_eq memo
tables for CLOSED terms (the `memo_whnf`/`memo_def_eq` BACKEND hooks are gone):
keys carry an env-generation counter bumped at every `Env.add` — a name
redefinition can never serve a stale whnf — and equality is an iterative
`same` with hash-prune (equal ⇒ equal `expr_hash`, so a hash mismatch rejects
a bucket collision in O(1)). bean's backend hash-conses every smart
constructor (canonical instance per structure: structural equality is
physical, identity is an int id, memo keys O(1)); without it Lean's shared
arena DAGs re-expand exponentially — `shared-subterm` ran >300 s on plain ADT
and verifies in **1.21 s** now, matching the field (all 23 entrants <1 s).
Retention caps: memo tables full-clear past 300 k entries (caches, not truth),
and bean's intern arena stops canonicalizing past 1 M nodes per table —
interning is a perf device, not semantics (the kernel falls back to full
structural checks), so evaluation spill stays GC-able. This fixed
`beta-ladder`, which a growing arena pushed over the 2 GB sandbox (peak Vm
2.06 GB → stable accepts under the cap).

**Str-scanner diet (margin purchase, owner-approved slot).** The NDJSON parser
was densified (token-level `items`/`hex`/escape arms, `pick`-based line
dispatch): scanner 308→295; this also fixed a latent parser bug — the
`\uXXXX` arm advanced 3, double-consuming the last hex digit (unreachable in
the corpus: no fixture carries a `\u` escape).

Corpus measured after this increment (all 193 fixtures, `ulimit -v 2 GB` +
30 s): **105/122 good accepted, 0 bad accepts, zero timeouts**; 17 honest
good declines = 6 `index-aware-recursors` + 3 `recursor-synthesis` + 1
`infer-proj-prop-guard` + 7 `quotients-(P2)`; 71 bad = 43 reject + 28 decline.
`expected.tsv` is re-pinned to measured verdicts with exactly those tags.

### Budget arithmetic (measured 2026-11-28, against the 1,600 wall)

kernel.ml 1402 · bean's own files 608 (backend 266 + scanner 308 + driver 34) ·
kernel+bean **2010** · kernel+mean **1607**. (At the increment-1 landing the
same measurements read kernel 1480, bean 619 = 290 + 295 + 34, kernel+bean
**2099**, kernel+mean **1680** — all under the 2,200 wall and the 1,550/620
composition caps.) So: mean is 7 lines over (closable
by diet), bean's tier is 158 over its 450 cap, kernel+bean is 410 over the
wall — while the remaining acceptance roadmap is *additive*: `synth_recursor`
(98 lines today) must grow to cover index-aware recursors (the 10 rejecting
fixtures) and `brecOn`-style motives, plus Quot for the 7 declines.
Quot repriced the same day from the round's `results.json` + fixture
structure (my earlier +100–200 priced Lean's full quotient machinery, which
NO corpus fixture demands): the `quot` export records are four plain
Pi-typed constants (Quot/mk/lift/ind), `Quot.sound` exports as an ordinary
axiom, 126–129 only *type-check* them, and 130/131 need only quot *iota*
(`lift f h (mk a) → f a`, `ind (mk a)`). Corpus-complete Quot ≈ **+30–60**
(opaque ingest + two iota arms + decline plumbing at stuck quot defeq);
Lean's `is_def_eq_quot` congruence/lazy-quotient machinery is deferred as
corpus-irrelevant, leaving bean's defeq *strictly weaker than Lean's* —
safe direction. Ingest poison to defuse: bean's decline-on-sight `quot`
gate also fires inside `init-prelude` (line 14522), `grind-ring-5` (15554)
and `fueled-chain` (4210 — its true blocker; the old K-style tag was wrong),
so without the opaque-ingest change the index-aware increment would still
leave those files declining. Arena scoring context: exit 2 is ignored for
completeness/correctness upstream (declines are legal — `con-leche` declines
13), but 24/26 entrants accept every Quot fixture and 14 have full 130/130
coverage; the whole small-checker cohort (`canonical-min` 44/130, `evmlean`
102, `mini` 104) falls exactly where we do — on **indexed recursors**, not
Quot. Quot is not the lever that reaches 1,600; indexed recursors are.
Shrinking the kernel by 410 is not on the table: only ~140 of kernel.ml is
comments + blanks, and the whnf/infer/defeq machine alone is 483 lines
(`synth_recursor` 98, `check_decl` 93, the Level functor ~130). Honest diet
floors: kernel ≈ 1,330–1,360 (debug scaffolding is already gone; remaining fat
is densification plus a Str-token JSON parser, −25…−35 in the scanner, which
also needs the ocamlopt gate amended for the stdlib `str` archives) and bean
≈ 520–560, i.e. **kernel+bean ≈ 1,860–1,900 before** index-aware recursors or
Quot land. 1,600 is therefore not compatible with "every good Arena fixture
accepted" unless scope is cut. Options for the owner, with these numbers:
(a) move the wall and restate the claim; (b) cut features from bean's
audited path; (c) gap-tag declines on the indexed-recursor and Quot
fixtures — which the acceptance claim forbids. **Resolved 2026-11-28 by
owner decision: (a), at 2,200 per verifier with the claim restated as
"auditable in a day"** — composition caps `kernel.ml` ≤ 1,550 and bean ≤ 620
(diet target 560) keep the number honest, and the acceptance claim stands
unchanged. The held C1+C-lit commit landed 2026-11-28 as increment 1 with the
decline shim, the closed-term memo/hcons perf fix and the Str-scanner margin
diet; the corpus is re-pinned to measured honest declines (no RED rows), and
each tagged gap flips to accept when its closing increment lands.

**Diet-to-2,000 ratchet (owner commitment 2026-11-28).** Sequence: finish
the roadmap under the 2,200 ceiling; when `corpora-check` is green with
zero good-fixture declines and zero gap tags, land the diet commits and
ratchet kernel+bean and kernel+mean to **≤ 2,000** (the kernel cap follows
in step, to ~1,400). Diet never precedes features; verdict-neutral margin
diets (e.g. the Str-token scanner swap) may slot mid-roadmap when a cap
demands it — those are headroom purchases, not the ratchet. Two tight
spots, flagged with numbers before landing either: (1) kernel headroom is
148 against a roadmap priced +130–180 — single-path synthesis density is a
binding craft requirement during the feature phase; (2) bean's own files
have 12 lines of headroom (608/620) and the quot defusal lands partly in
the scanner (+10–25 est.) — so either the Str-scanner diet (−~50) slots
immediately before the quot increment, or bean's cap takes an explicit
bump to ~650.

Next milestone actions: increment C landed, and the wall moved to 1,600
and then 2,200 the same day, so the *remaining* roadmap spends against the
real cap: `kernel.ml` ≤ 1,550 (2,200 − the bean tier's 620-line budget),
i.e. ~148 kernel lines against kernel today (1402 measured) — the
index-aware variant (+80±40; the C-lit finding: the six big fixtures fail
on `Nat.le.brecOn`, not literals), corpus Quot (+30–60; opaque ingest +
quot iota, Lean's congruence machinery deferred as corpus-irrelevant), the
091 ctor-telescope fix and eta/proof-irrelevance hardening that the eta
fixtures (108–116) then expose (+20–40). Lean prices these as ONE synthesis
path with rules/indices as data, not several features; the diet (kernel
floor ≈ 1,330–1,360) is the margin. Anything the corpus gate prices above
that goes back to the owner with numbers, in an explicit commit —
good-fixture declines are not a release valve. Property
laws for proof irrelevance and a broader eta suite land with the P1-hardening
backlog (index-aware recursors, eta-struct/fun-eta family 108–116) as the
Arena good-fixture gate demands.

Corpus gate landed: `scripts/corpora-check.sh` runs bean (ulimit+timeout)
against all 193 pinned fixtures and enforces the committed verdict table
`tests/corpora/expected.tsv`; a bad fixture may only exit 0 with an explicit
gap tag, so new unsound accepts and good-fixture regressions fail CI unless
committed as tagged known gaps.

**Increment 2 landed 2026-11-29 — quot defusal + Lean-faithful zeta.** The
scanner accepts `quot` export records as the kernel's `Decl.Quot` kind,
pinning the four reserved names (`Quot`, `Quot.mk`, `Quot.lift`,
`Quot.ind` — a reserved-name guard refuses any ordinary decl claiming
them) and re-type-checking each record's type; the kernel re-derives iota
via `quot_reduce`, mirroring Lean 4.36 `quot.h` (`lift`/`ind` reduce only
over a 3-arg `Quot.mk` at the quotient position). Lets now behave exactly
as Lean's `infer_let` + `whnf_fvar`: a let-bound variable stays in the
local context as a local DEF carrying its value (a `#zeta ty value` ctx
sentinel) and whnf zeta-expands it — the correctness fix that carried
fueled-chain through its 4387-line funext check. Unit coverage: a
quot fixture environment self-validated through `add_checked` (carrier in
Type, so proof irrelevance cannot mask stuck quotients) and a zeta spot
suite. **Owner resource policy 2026-11-29:** bean stays auditable in an
afternoon; slow or OOM at the limit is tolerated. All increment-2 perf
experiments are therefore reverted — the lookup-shift cache, speculative
congruence (measured regression: discarded-argument-match timed out with
it), and open-context memo caching (OOM at 2 GB); the committed increment-1
closed-term memo and per-call substitution sharing stay. fueled-chain was
measured under unlimited RAM: still killed at 25 minutes — its final
theorem is exponential reduction, not memory — so it is pinned honestly
as a `timeout` row, tag `unbounded-reduction-(open);slow-ok`; its
acceptance path is Lean-style lazy delta + open-context caching, priced
as a future increment before landing. Corpus re-pinned: 193/193 match,
quot tutorials 126–131 now accept; kernel 1534/1,550, bean 619/620,
kernel+bean 2,153/2,200.

**Margin diet 1 landed 2026-11-29 (headroom purchase, not the endgame
ratchet).** kernel.ml underwent a whole-file semantics-preserving densification:
pure continuation-line joins (OCaml layout equivalence — same syntactic
phrases, no logic or comment text touched). The first pass (−450, to 1,084)
was reworked on owner objection to readability: arms-folded lines jumped 29
→ 117 and mid-line `end`s 0 → 35, flattening the vertical structure an audit
reads by. Final landed form joins only harmless continuations (RHS/argument/
closer lines) and keeps `|` arms, `end`/`else`/`with` vertical: 1,534 →
**1,246** (−288) with a readability profile identical to pre-diet (29/0).
Certified verdict-neutral: all suites green (7 + 21 + 20 tests) and the
corpus measures **193/193 identical verdicts**; bare-ocamlopt gate green.
Kernel budget headroom is now 304 (1,246/1,550) — the index-aware-recursor
increment (+80±40) fits with room to spare. Footprints: kernel+bean **1,865**,
kernel+mean **1,446**. Composition caps stay at the 2,200 wall until the
gap-tag-gated ratchet; the 2,000 ratchet is numerically pre-satisfied on
footprint, but its sequence commitment (features → zero gap tags → ratchet)
stands unchanged.

**Increment 3 landed 2026-11-29 — eliminator fix + verified Nat literals.**
Two gap clusters closed, one kernel bug found and fixed. (1) The eliminator
bug: `eliminator` compared ctor field types from the *caller's* telescope
against a return application built from a *second, fresh* `ind_telescope`
call — `same_var` is FVar-id identity, so the occurrence check always
failed and Lean's universe rule was applied backwards (Acc's motive wrongly
Prop-restricted, dropping its result level param). Fix: one consistent
`open_telescope` inside `eliminator`; verified rule-for-rule against Lean
4.36 (`init_elim_level`/`elim_only_at_universe_zero` + probe files, e.g.
Acc's accessibility field canonicalizes into Prop via `imax(u,0)`). Tutorials
**076_sortElimPropRec, 123_accRecType, 124_accRecReduction now accept** —
Acc.rec iota reduction works kernel-side. The early decline gate on
index-aware derived recursor exports (`below`/`brecAt`/`brecOn`) was removed:
those exports now re-check as opaque theorems, soundly. (2) bean's Nat module
grows verified arithmetic: long division (digit-by-digit binary search),
gcd, binary-exponentiation pow, land/lor/xor and shifts through little-endian
26-bit windows — the full `reduce_nat` name list, bean's own Stdlib limbs,
guards mirroring tc436 (pow/shiftLeft counts ≤ 10,000,000; `Nat.div x 0 =
Nat.mod x 0 = x`). Ground truth correction while landing: **shiftRight is
unguarded in Lean 4.36** (`tc436:696` folds it with raw GMP; only pow and
shiftLeft go through `get_count_arg`) — bean and mean now fold any literal
count exactly (count ≥ a's bit-length → 0, O(1)), verified against the
4.36 binary (`Nat.shiftRight 5 4136898559` = 0 instantly, 2^64 count = 0).
bean's own feasibility guards (result width ≤ `dec_cap`) decline instead of
grinding. Certification: new `tests/nat_props.ml` — bean ⇄ mean ⇄ zarith
oracle differential over all fourteen primitives (random multi-limb decimals
+ spot battery on window edges, zero-divisor and 10,000,000 guard
boundaries); the differential's `arith-anchor` re-pinned from a pinned
decline to a pinned agreement on `Nat.div`. Corpus re-pinned: 076/123/124
decline→**accept** (recursor-synthesis gap closed); six bad fixtures
(projection-of-Prop ×2, rec-missing-ih, rec-of-subst-prop, 101_ruleKAcc,
125_accRecNoEta) decline→**reject** — bean now actively refutes them, zero
bad-fixture accepts; the four magma fixtures decline→**timeout** tagged
`bean-arith-slow-(open);slow-ok`: their fold path is unblocked and bean
grinds time-bound at 123–337 MB (decimal-limb arithmetic vs GMP; owner
slow-ok policy — acceptance is a perf increment, not semantics). All 193
fixtures match their pinned rows; four suites green (nat_props adds 15
tests); bare-ocamlopt gate green. **Budget (owner decision 2026-11-29):**
bean's tier cap bumps 620 → **760** (measured 744) with these numbers, the
explicit recorded step in the open; the 2,200 footprint wall and the
diet-to-2,000 commitment are unchanged — the footprint (1,984) is now the
binding kernel constraint. The stale "day-audit caps at ~2,400" phrasing is
retired: 2,200 is the audit ceiling, full stop.

**Increment 5 landed 2026-11-29/30 — defeq/memo performance (sound keys, real
hashing).** Design: (1) bean's `expr` carries a per-node content `hash`, exact
past the intern cap; kernel identity/requeue uses it through `same` — no
`B.expr_eq` use remains in the kernel. (2) Universal whnf / pair-verdict /
inferType caches keyed (env-generation, ctx-content, terms), ctx entries
compared by `ctx_equal`: FVar ids are globally fresh, so id identity IS binder
identity. `Obj.magic`-address ctx keys were measured UNSOUND (freed cons cells
get reallocated — 33M "hits" were false) and are banned; address-based hashing
is allowed only for bucket distribution, never for equality. (3) Lean
m_success/m_failure pair verdicts (both signs, complete runs only), peel memo,
whnf self-memo, global infer cache; caps full-clear — caches, never truth. The
lazy-delta decomposition experiment was built, measured and FULLY REVERTED: it
turned whnf-internal iota loops into decompose-external unfold/re-queue cycles
(dqstep 4.1× iota) and timed out seven fast fixtures.

Proof irrelevance follows Lean's rule but stays the LAST RESORT of `decpose`'s
fallback (structure-eta → unit-like → PI). Running it at the decompose entry, as
Lean does, was measured and reverted: with relative BVars its descent into
binder types re-relativizes into a `dq→infer→dq` loop (init-prelude
`instTransEq_1`, line 41336: >400k frames, 2 GB). The guards stay and are
verdict-neutral — open-PI-frame re-entry detection (content-keyed), a descent
cap of 2, and Lean's `scope_rec_depth` analog (>12k frames → honest Declined):
PI is an oracle-only shortcut, and two distinct ctx variables are genuinely not
defeq.

CI caught the perf bug that local 5.2 had masked (CI runs OCaml 5.4.0):
`shared-subterm` 1.22 s → 26.7 s. Counting `same`-walk steps localized it —
bean's `view_hash` combined child hashes by multiplication only (`17*f + a`),
which clusters in Hashtbl buckets (low bits decide), so whnf-memo probes walked
4.2M collision comparisons and 3.7B structural steps. An avalanche mixer
(`hmix`) in `view_hash` plus xor-mixed memo keys restored 1.36 s. Side effect:
grind-ring-5's `WellFounded.fixF`/`Acc` motive pair — which rejected, then
declined — is now closed by proof irrelevance in the fallback, so bean verifies
the whole 199k-line grind in 25 s / 0.9 GB on 5.2; on 5.4 it exceeds the 30 s
gate, so the pin is the honest **timeout**, retagged
`defeq-depth-slow-(open);slow-ok`: the semantics landed, only the time budget
is open.

Measured after landing: init-prelude accept 0.87 s / 97 MB; shared-subterm
accept 1.36 s / 26 MB; beta-ladder 6.2 s; grind-ring-5 timeout at the gate
(25 s / 0.9 GB on 5.2, 1.33 GB at 30 s on 5.4); fueled-chain timeout (510 MB at
the 300 s wall, no OOM). Gate run on OCaml 5.4.0 — the CI compiler — before
pushing: 4 suites (7+15+20+21), 193/193 pinned fixtures, bare-ocamlopt, LOC all
green. Compiler discipline recorded: CI runs 5.4.0, a local 5.4.0 switch now
exists, and verdict pins must hold there.
Footprint: kernel 1,442 (cap 1,550), bean tier 758 (cap 760), kernel+bean 2,200
(wall 2,200 — headroom 0), kernel+mean 1,644. Remaining gap tags:
`infer-proj-prop-guard-(open)` (091 decline), `unbounded-reduction-(open);slow-ok`
(fueled-chain), `defeq-depth-slow-(open);slow-ok` (grind-ring-5),
`bean-arith-slow-(open);slow-ok` (magma ×4) — the diet-to-2,000 ratchet stays
gated on zeroing these.

**Scope + deep-n21 ruling (owner, 2026-11-30, measured).** "Done" now includes
P5 torture and Upstream (draft Arena checker YAMLs; publishing upstream needs
explicit owner sign-off). The deep-n21 question was decided by re-running the
bundled leanchecker (official sweep envelope ulimit -v 4000000): `magma-list-
deep-n21` **accepts in 2.49 s / 580 MB** — Lean does not time out, so deep-n21
IS an in-scope bean gap and bean-arith capability work on it is the one
sanctioned perf carve-out (bean must verify it inside its 4 GB / 300 s lane,
Stdlib-only). `magma-list-pair-n21` and `magma-list-deep-n36` both end in
`std::bad_alloc` (exit 134) under the same 4 GB envelope — leanchecker itself
cannot verify them, so their `beyond-harness` tags are confirmed and they stay
outside the acceptance promise. (A ulimit-free probe showed pair-n21 at 23.3 s /
3.75 GB RSS but >4 GB virtual: the bad_alloc is envelope-accurate, not a
capability claim about leanchecker unconstrained.) The slow-lane re-pinning and
the `/usr/bin/time %x` signal-death measurement bug are recorded in the
increment-6 errata below.

**Owner decisions (2026-12-01, measured).** (1) The slow lane's wall is raised
300 s → 600 s (4 GB ceiling unchanged): fueled-chain accepts in 158–172 s locally
but exceeded 300 s on CI's 2-vCPU runner — a wall raise is an owner call, and
`scripts/corpora-check.sh` now prints each slow-lane fixture's measured wall and
peak inside the gate output, so a pin's basis is visible in CI. (2) Ground-truth
protocol erratum: leanchecker must be invoked as `leanchecker --from-export
FILE`; runs without the flag are invalid, and under `ulimit -v 4000000` some
fixtures end `failed to create thread: Resource temporarily unavailable` (also
exit 134) — an envelope artifact distinguishable from a true `std::bad_alloc`
only by the message text. Re-confirmed with the correct invocation: pair-n7
**accepts in 420 MB**, pair-n21 `std::bad_alloc`, deep-n36 `INTERNAL PANIC: out
of memory` (rc 1) — pair-n21/deep-n36 `beyond-harness` tags stand, pair-n7 does
not belong in that family. (3) `magma-list-deep-n21` re-pinned **accept**
(bean 70 s / 1.43 GB in lane; see increment 8) and its `bean-arith-slow-(open)`
gap tag is CLOSED there. (4) `magma-list-pair-n7` is the one remaining bean gap
(leanchecker accepts 420 MB / ~6 s; bean allocation-crashes at 3.74 GB / 56 s);
a bean memory-capability increment is sanctioned for it: diagnose allocations
first, Stdlib-only, verdict-neutral, kernel LOC paid. (5) After increment 9's
measurements: `magma-list-pair-n7` re-pinned **accept** (bean 68.0 s / 1.40 GB
in lane) and its `bean-arith-slow-(open)` tag CLOSED — gap tags are now zero;
`magma-list-pair-n21` and `magma-list-deep-n36` confirmed to stay exactly
as-pinned (`timeout` + `beyond-harness`): under the clear-on-overflow fix they
no longer crash but ride their full 600 s lane (2.22 / 1.76 GB), and leanchecker
still cannot verify them at 4 GB. The diet-to-2,000 ratchet is unlocked.

**Owner decision (2026-12-01, mean performance mandate).** Performance engineering
on **mean** is sanctioned up to whatever its library choices (zarith, hc, domainslib,
yojson, Bigarray, …) can accomplish **within the 2,000-line kernel+mean budget** —
mean is meant to be the small, fast, industrial-strength verifier, ideally in the
top percentile of the Arena. bean deliberately got far more performance engineering
than intended (shared kernel; the Arena stresses as much as it validates); staying
inside the budget with bean's 1,782-line footprint vindicates de Bruijn's "audit in
a day" claim, and that is the standard mean is held to. bean's own walls
(Stdlib-only, bare `ocamlopt`, 1,550 / 760 / 2,000) are untouched by this ruling.

**Errata (2026-11-30, honest re-measurement on 5.4).** Today's "verifies with
room" numbers (grind 25 s / 0.9 GB, grind 94.8 s / 2.7 GB, fueled 156 s /
3.2 GB, magma pair-n7 61.7 s / 2.7 GB) were contaminated reads: those runs hit
their ulimit and died by SIGABRT while `/usr/bin/time -f %x` reported 0.
Re-measured with process exit codes only (300 s wall): fueled-chain ACCEPTS
in 259 s (peak 4.39 GB — outside the 4 GB envelope, so it remains a tagged
timeout at the gate); grind-ring-5 **REJECTS in 174 s / 3.36 GB — "argument
type mismatch" at fixture line 153225, the `fixF_eq` theorem
(WellFounded.fixF / Acc.intro / Acc.inv motive pair) that leanchecker accepts
(exit 0, re-measured)**: a false REJECT on a good fixture, previously masked
because bean aborted below the memory wall before ever reaching it. magma
pair-n7 TIMEOUT (300 s, 6.9 GB); pair-n21 timeout at 10.1 GB (lean bad_alloc
✓ beyond-harness); deep-n21 timeout (300 s, 758 MB — purely time-bound).
Consequence: grind is moved back to the fast lane (pinned `timeout`, retagged
`defeq-motive-reject-(open)` — the gap is now a defeq-completeness gap, not a
speed gap), and fixing the 153225 motive pair is the correctness item; no
good fixture may sit pinned as a wrong reject.

**Increment 10 landed 2026-12-01 — diet-to-2,000 ratchet: continuation-line fold, verdict-neutral, target met with 218 lines to spare.**

Unlocked by increment 9 zeroing the gap tags (sequence commitment honored: features → zero gaps → ratchet). The fold is a mechanical, semantics-preserving reflow: a quote/comment-aware pass merges a line into its continuation only when both lines lie fully outside comments and string literals, the earlier line ends a known continuation construct (` in`, `->`, `then`, `else`, `and`, `,`, `)`, `]`, `end`), and the merged line stays ≤ 124 columns — the longest line the codebase already contained. Zero comment lines removed (all 132 kernel-only comment lines with their `type_checker.cpp`/`whnf_core` citations intact), zero blank lines removed, zero strings touched; OCaml ignores line breaks, and the compiler + full corpus prove each pass. A first attempt at 130 columns was rejected and reset from `main` (147 new >100-col lines vs 39 pre-existing — density beyond the audit style); the landed pass holds the 124-column ceiling, ending at 163 >100-col lines (7% of files), max 124.

Measured (full 5.4 gate on the folded tree): **kernel 1,497 → 1,208 (cap 1,550), bean tier 703 → 574 (cap 760), kernel+bean 2,200 → 1,782 (ratchet target ≤ 2,000 MET), kernel+mean 1,712 → 1,423 (≤ 2,000 MET)**. Verdict-neutrality proven by the corpus gate: **193/193 pins match**; heavy fixtures unchanged-to-better (deep-n21 accept 46.3 s / 812 MB, pair-n7 accept 72.2 s / 1.40 GB, grind 16.9 s / 889 MB, fueled 113.1 s / 2.56 GB); 21 tests green, bare-`ocamlopt` firewall green. Gap tags remain zero.

**Increment 11 landed 2026-12-01 — P4 mean driver: streaming mean_scanner + hash-consed mean_backend; mean reproduces all 193 bean pins; first grh contact found a real divergence.**

`mean/mean_scanner.ml` (295 lines): lean4export 3.1.0 ingest for the mean leg — same derive-don't-trust grammar as bean_scanner (Unicode-escape decline identical to bean), but **growable dense id-indexed tables with sentinel dummies**, because grh-compact carries ~93M expr fragments with dense, topologically-ordered ids. `mean/mean.ml` (32 lines): streaming driver, Arena exit-code convention (OOM ⇒ crash-class 3). `mean/mean_backend.ml` (231 lines): the decisive change — bean's node machinery ported verbatim (id-keyed `hc` tables, clear-on-overflow at the 1M intern cap, avalanche content hash, cached `closed`/`fvars` flags), keeping Zarith literal semantics. Without hash-consing mean v0 failed **every** perf fixture (church-numerals: 9.8 KB, bean 0.08 s accept, mean 30 s timeout at 12 MB peak — an arena DAG re-expands without canonical sharing); with it mean is par with bean.

Measured (5.4): **mean corpus sweep 193/193, zero divergences** from bean pins in the exact gate lanes (deep-n21 47.5 s, grind 17.3 s, fueled 121 s / 2.57 GB, pair-n7 70.6 s, all reject/decline codes identical). Bean gate unchanged green: 193/193, 21 tests, bare ocamlopt; **kernel+mean 1,766 ≤ 2,000 ratchet** (bean footprint 1,782). First mean contact with `grh-compact` (4 GB/600 s): **rc=1 reject "argument type mismatch" at line 84,681** — mean's kernel rejects a declaration (`List.getElem?_eq_some_iff._f`, a Mathlib abbrev) that Lean 4.35's leanchecker accepted in the full-export run (2101 s / 7.3 GB). A genuine semantic divergence, not a resource outcome — under investigation as the first grh torture finding; also measured: leanchecker 4.36 itself OOMs on grh-compact inside the 4 GB envelope (rc=1 "INTERNAL PANIC: out of memory" at 50 s), so the whole 4.5–5.2 GB export class sits beyond the official sweep envelope for Lean's checker as well.

**P5 progress 2026-12-01 — crowbar campaign clean at 10 M cases; Sernau `grh` torture exports acquired and hash-verified.**

`tests/fuzz_campaign.ml` (executable, not a test stanza — `dune runtest` and corpus timings untouched; tests/ is LOC-exempt): 10 crowbar tests — kernel laws on bean (whnf-idempotent; defeq refl/sym/trans/whnf-invariance; infer-whnf-sort), the bean⇄mean **differential** on generated terms (canonical `view`-based rendering, literals anchored on their decimal `other_show` strings; whnf equality, defeq verdict equality, and NatLit `Nat.rec` iota towers bean-whnf ≡ lit n), and a pipeline test (Wrap-like `Fz` inductive → `add_checked` → ctor `infer` ≡ telescope → `infer_proj` Prop-guard verdict). Generators keep the Const-headed-app discipline (no self-application, no Ω). Measured: calibration `-r 2000` 72 s / 927 MB; **campaign `-r 1000000` (10 M cases): 10/10 PASS, exit 0, 233 s, peak 3.9 GB — zero findings**. The smoke round earned its keep: the fuzzer rejected a wrong *test* invariant (a ctor constant is not defeq to its telescope — the telescope is the ctor's *inferred type*), corrected to `infer(Fz.mk) ≡ telescope`.

Torture corpora acquired: Sutherland's published solution exports for `lsernau/grh-lean` @ `72fead10` (Lean 4.35.0 / Mathlib `56a00585`) at `math.mit.edu/~drew/shortgrh/`, stored compressed in `/tmp/opencode/grh/` and streaming-sha256-verified against the published hashes: `compact-solution` 664 MB zst → 5,172,274,528 B ✓ `ab7b42…115b`; `readable-solution` 574 MB → 4,485,867,644 B ✓ `baf221…6fc1`; `challenge` 47 MB → 354,827,875 B ✓ `20eb99…1694`. Ground truth from the same page: Lean 4.35's own kernel checks these full exports in 29–33 min (nanoda/con-leche/con-ron all accept; lean4lean needs 332 GB on the readable edition). mean-on-grh measurement is gated on the P4 mean driver (`mean.ml` is still the stub; 577 lines of headroom under the kernel+mean 2,000 wall).

**Increment 9 landed 2026-12-01 — clear-on-overflow interning: the interning tables were their own GC roots; pair-n7 verifies, gap tags reach zero.**

Where the memory actually went (measured — the queue's `bean-arith` label was again wrong). pair-n7's counters read Nat-cold (`max_limbs=2`, ~57k beta steps — same whnf grind as deep-n21, smaller), and the kernel's memo tables never overflowed (`clears=0`), yet bean crossed 3.74 GB. The bean-side `hc` counters showed the pathology: 119M hash-cons **hits** vs 31M creations, but `ap_t`/`lm_t`/`pi_t` each pinned at exactly `arena_cap` = 1,000,000 — past the cap the constructor **permanently stopped interning**, so 28,005,533 node creations came out non-canonical: hash-cons sharing collapsed, every rebuild re-expanded the DAG, and the tables themselves held every node they ever interned — a permanent GC root set no collection could clear. Lean's arena is a GC'd pool; bean's cap policy had built an uncollectable one.

Ruled out by measurement first: raising `arena_cap` 1M→4M (variant A) *still* crashed at 3.73 GB / 227 s — a bigger root set does not help. Landed (variant B): at the cap, **reset the table** (`Hashtbl.clear`) and keep interning. Released nodes are either garbage (collected at once) or re-interned fresh; structurally-equal stale/new twins now differ by id, which only weakens identity fast paths — sound by the project's perf-not-semantics contract (the kernel re-checks structurally), and the whole corpus + 21 tests + differential suites re-verify it. One line of code, one reworded comment: `hc`'s cap branch became `(if length >= cap then clear); add`; comment now reads "at the cap the table resets — released nodes are garbage, stale ids only weaken identity paths (kernel rechecks)". Sweep of instrumented runs pre-landing showed no regressions (deep-n21/grind/fueled accept, pair rows stop crashing, bad-fixture spot checks still reject).

Measured (OCaml 5.4.0, bare bean, corpora lane 4 GB / 600 s): **magma-list-pair-n7 ACCEPT 68.0 s / 1.40 GB** (leanchecker control: accept, 420 MB — increment 8's corrected `--from-export` protocol), previously crash-timeout at 3.74 GB / 56 s. The fix sped and lightened everything else: deep-n21 accept 46.2 s / **814 MB** (was 59 s / 1.43 GB), grind-ring-5 17.0 s / 888 MB (was 23 s / 1.65 GB), fueled-chain 114.3 s / 2.58 GB (was 134–208 s / 2.73 GB). pair-n21 and deep-n36 improved qualitatively — no more crashes, honest full-lane timeouts at 2.22 / 1.76 GB (pins unchanged, `beyond-harness` stands per owner ruling). 193/193 pins match; 21 tests green; bare ocamlopt green.

Footprint: kernel 1,497 (cap 1,550), bean tier 703 (cap 760), kernel+bean **2,200** (unchanged — swap is one line, comment reworded in place), kernel+mean 1,712. **Gap tags: zero.** The diet-to-2,000 ratchet (kernel+bean and kernel+mean ≤ 2,000) is now unblocked and is the next committed work.

**Increment 8 landed 2026-12-01 — cached node flags + skip-closed substitution: the sanctioned perf gap (deep-n21) closes.**

Where the time actually went (measured, then confirmed — the queue's premise was wrong). The planned fix for `magma-list-deep-n21` was big-int arithmetic; the first instrumented probe disproved that. bean ingests the fixture's 21,627 prefix lines in 0.25 s; the whole budget is the FINAL definition (a countermodel proof built from `intro`/`And.left`/`congrArg` over `GetElem?.getElem!` chains, DAG 1,111 nodes / depth 443, max Nat literal 2^32). Nat counters after 60 s read add=293 mul=43 cmp=11,994 with **max_limbs=3** — there is no big-integer arithmetic at all. Head-attribution counters (scratch kernel: a ring stack of started whnf evaluations with their head const + spine length, step counts split by phase, growth-rate ladder at 30/60/90 s) put ~429,000 beta steps, 99.8% of them inside the **defeq phase**, rooted at full-δ `whnf` on `GetElem?.getElem!/8`, `Fin.val/2`, `HAdd.hAdd/6`, `Nat.rec/7` — bean type-checking a proof whose `Bool.true`-reflection pairs must be fully reduced. Lean runs the SAME full reduction (tc.cpp: `(!has_fvar t || eager_reduce) && s = Bool.true` → `whnf(t)`) and finishes the fixture in 2.49 s: the gap was bean's constant factors, not its algorithm.

The two constant factors, both fixed. (1) `Subst.transform` descended into EVERY compound node even when a subtree contained no BVar at all, and `shift_bvars` re-copied whole closed argument trees at every beta occurrence — so each beta step paid O(subtree). Lean skips exactly this with cached per-node flags (`hasLooseBVars` in the kernel expr header). (2) `bool_refl` guarded with `has_loose_bvars` where Lean guards `!has_fvar`: bean fully reduced pairs Lean never reduces.

Landed. bean's hash-consed expr nodes carry two cached flags computed in the constructor: `closed` = contains no BVar node (conservative — a `Lam` over its own BVar still counts open, so a bvar-targeted walker may always skip the subtree; sound because the bvar-targeted visitors never descend into `FVar` type fields) and `fvars` = contains an FVar node (exact). `Subst.transform` gained `?(skip_closed = false)`, enabled for the three bvar-targeted walkers (`shift_bvars`, `subst_bvar0`, `has_loose_bvars`); the kernel's `has_fvar` is now the O(1) flag; `bool_refl`'s guard became Lean's: `!has_loose_bvars && !has_fvar`. `mean_backend` grows the two accessors (recomputed on demand until P4's arena gives it cached headers). No semantics changed beyond the `bool_refl` guard — and that guard only removes reductions Lean also refuses.

Measured (OCaml 5.4.0, bare bean, exit codes from shell/timeout, corpora-check slow lane 4 GB / 600 s): **magma-list-deep-n21 ACCEPT in 70.1 s / 1,427 MB** (previously: no verdict in 600 s; leanchecker control re-confirmed accept, 588 MB). The fix also sped the other heavy fixtures: grind-ring-5 accept 23.3 s / 1,644 MB (was 43.5 s / 1,999 MB), fueled-chain accept 158.2 s / 2,720 MB (was 172 s / 2,746 MB). pair-n7/pair-n21 unchanged (both allocation-crash at ~3.74 GB — pair-n21 is beyond-harness; pair-n7 is the sanctioned next increment). 193/193 pins match; 21 tests green; bare ocamlopt green.

Owner rulings in this increment (full text in the owner-decisions paragraph above): slow lane 300 → 600 s; deep-n21 re-pinned accept with its `bean-arith-slow-(open)` tag CLOSED; pair-n7 memory increment sanctioned; pair-n21 / deep-n36 `beyond-harness` re-confirmed with corrected `--from-export` ground truth.

Also landed: OOM can no longer masquerade as a verdict. Near the 4 GB wall the pair fixtures were a lottery: either SIGABRT (exit 134, gate-classified `timeout` — the pinned truth) or OCaml raising `Out_of_memory` uncaught → exit 2, which both the gate and the Arena convention read as **declined** — a false verdict claim. bean's driver now catches `Out_of_memory`, reports `bean: out of memory (crash class, not a verdict)` and exits 3; the crash paths classify as `timeout`/`error` in both harnesses, never as `decline`. (Measured pair rows after the change: `rc=134` — crash class, pins hold.)

Footprint: kernel 1,497 (cap 1,550), bean tier 703 (cap 760), kernel+bean **2,200** (wall exact: +19 fix lines paid by 19 lines of verdict-neutral comment compression in the kernel, incl. fixing stale `def_eq.cpp` citations to `type_checker.cpp`), kernel+mean 1,712. Remaining gap tags: `bean-arith-slow-(open)` on `magma-list-pair-n7` only. The diet-to-2,000 ratchet stays gated on it.

**Increment 7 landed 2026-11-30 — Lean-faithful lazy-δ defeq: the grind-ring-5 false
reject is fixed, two gap tags closed.**

Ground truth first. Lean 4's defeq lives in `src/kernel/type_checker.cpp` (there is
no `def_eq.cpp`; that shorthand in earlier notes was a mis-citation), and
`is_def_eq_core` runs in this order: `quick_is_def_eq` (structural, plus the
`succeeded_before` cache) → Bool.true reflection → **`whnf_core` (δ-free)** on both
sides → proof irrelevance → `lazy_delta_reduction` → bare same-Const / same-FVar →
proj-pair → re-whnf with projection reduction → congruence → eta-expansion /
eta-struct → string-lit → unit-like. bean had been whnf'ing every defeq pair with
full δ; that is not Lean's algorithm, and it is why the `fixF_eq` motive pair at
grind-ring-5 line 153225 was unreachable (the errata above: bean REJECTed a good
fixture).

Landed kernel changes. (1) `whnf_core` = δ-free whnf — a `delta_on` flag with
`with_delta`, and its own memo table `cmap` so δ-on/δ-off results never mix — while
`whnf` keeps δ. (2) The defeq loop normalizes with `whnf_core` and unfolds only
through `lazy_delta`: one-sided unfold when a spine head has a value
(def/opaque/**theorem**; ties unfold left, Lean's `>=`), same name + equal spine
length → compare the spine args first and unfold *both* on failure (Lean's undo),
neither side → `decompose`. (3) Lean's `m_failure` attempt-memo
(`failed_before`/`cache_failure` over `fmap`): an args-first attempt that already
failed for this exact stuck pair is never retried. Lean added exactly this for
"expensive_term =?= instFoo.1 a" style pairs; without it bean re-ran the args-first
search 21,100 times across only 25 distinct pairs on `discarded-argument-match` and
timed out at 300 s with an 18 MB footprint. `memo_def_eq` now caches *successes
only* at the entry, as Lean does (`m_success`): bean's earlier top-level caching of
`false` was Lean-unfaithful and did not fix the blowup (measured variant). (4)
`decompose` no longer compares **lambda** binder domains — Lean's `is_def_eq_binding`
pushes a domain pair only for Pi, a lambda annotation is not part of the term's
value. (5) `rec_ih` (iota recursive-argument construction) shifts loose BVars when
it wraps the recursor's live elims under a ctor field's own spine lambdas
(`abstract_fvar (shift_bvars acc 1)`); without the lift every outer reference landed
two slots low and the zipped `Acc.rec` arguments compared `b5` against `b3`. (4)+(5)
are the binder skew that produced the 153225 reject.

Found with the scratch probe kit (`/tmp/opencode/probe_build`): an isolated harness
running `is_def_eq` on the exact argument pair from the export's own value node
(~6 s per run), a head/spine decision log (`LD-*`, `LP`, `PRE`), raw push-time pair
dumps, and whnf step markers (`STEP-{BETA,ZETA,DELTA,IOTA,CTOR}`).

Measured on OCaml 5.4.0 (CI compiler), process exit codes only, `ulimit -v 4000000`
with a 300 s wall: **grind-ring-5 accepts in 43.5 s / 1,997 MB** (leanchecker ground
truth 4.80 s / 270 MB); **fueled-chain accepts in 174.7 s / 2.77 GB**;
discarded-argument-match accept 5.8 s / 31 MB — that fixture had become a >300 s
timeout the moment lazy-δ landed *without* the `m_failure` memo, which is exactly
what the corpus gate caught before shipping. 193/193 pins match, 4 suites green,
bare-ocamlopt green; no good fixture's honest verdict got worse anywhere.

Owner rulings closing this increment (2026-11-30): `grind-ring-5` and
`fueled-chain` are re-pinned **accept** in the slow lane (`slow-ok` — grind needs
44 s against the 30 s default lane, peak 1.997 GB) and their gap tags
`defeq-motive-reject-(open)` and `unbounded-reduction-(open)` are CLOSED. Bean
still cannot finish grind inside the default 30 s lane: the pin records the lane,
not the semantics. Remaining bean gap tags: `bean-arith-slow-(open);slow-ok`
(magma-list-deep-n21, magma-list-pair-n7); `magma-list-pair-n21` /
`magma-list-deep-n36` stay `beyond-harness` (leanchecker itself bad_allocs at 4 GB).

Footprint: kernel 1,504 (cap 1,550; +62 for V7), bean tier 692 (cap 760; −66 of
verdict-neutral diet in bean_backend/bean_scanner — formatting-only compaction of
the Nat limb module, the hash-cons table declarations, the NDJSON parser and the
inductive-block mapping, re-verified against all 193 pins and the four suites),
kernel+bean 2,196 (wall 2,200), kernel+mean 1,706. The diet-to-2,000 ratchet stays
gated on the remaining gap tags.

**Increment 6 landed 2026-11-30 — `infer_proj` Prop-field guard: gap tag closed.**
The parked representation question resolved cleanly. Lean gates the skipped-field
check on `has_loose_bvars(binding_body(r))` (tc.cpp:251), and in Lean's kernel
*every* local reference is a de Bruijn index — telescope binders AND local-context
variables. bean splits those into relative BVars (telescope) and absolute FVars
(context), so the faithful bean predicate is `has_loose_bvars cod || has_fvar cod`.
The earlier parked faithful attempt tested only loose BVars — that was the entire
`098_projRed` regression: after param instantiation its field types reference
context variables, which bean carries as FVars. With the faithful guard the
conservative `Declined` is gone and the arm raises Lean's `invalid_proj` (`TypeError`)
only when Lean does: `091_projProp3` **accepts**; `089/098` unchanged; the tutorial
counterexamples `092/093/094_projProp` — previously honest `decline`s — are now
actively **reject**ed (re-pinned, stronger and matching leanchecker). All eight proj-Prop
fixtures (089–094, proj-of-imax/stuck/subst-prop, proj-of-prop) agree with Lean.
Verified on OCaml 5.4 (CI compiler): kernel 1,442 (guard paid for by comment
compression — net zero), bean tier 758, kernel+bean 2,200 (headroom 0),
kernel+mean 1,644; 4 suites, 193/193 pinned fixtures, bare-ocamlopt. Remaining bean
gap tags: **3 tags / 4 rows** — `unbounded-reduction-(open);slow-ok` (fueled-chain,
needs ~5.2x), `defeq-depth-slow-(open);slow-ok` (grind-ring-5, ~3.2x),
`bean-arith-slow-(open);slow-ok` (magma deep-n21, pair-n7 ~2.1x).

**Gate policy decision (owner, 2026-11-30, measured).** The corpora gate stays
2 GB / 30 s. Fixtures that Lean 4.36's own `leanchecker` cannot verify at 4 GB
are outside the acceptance promise: `magma-list-deep-n36` (OOM at 4 GB) and
`magma-list-pair-n21` (bad_alloc) — measured earlier and recorded in this file —
are retagged `beyond-harness-(…)` and no longer count as bean gap tags, while
their pinned verdict stays the honest measured one (`timeout`). Measured with
room on OCaml 5.4 (3–3.5 GB, longer walls), which is why these are budget gaps
and not capability gaps: grind-ring-5 **accepts in 94.8 s / 2.7 GB**,
fueled-chain **156 s / 3.2 GB**, magma-list-pair-n7 **61.7 s / 2.7 GB**, while
magma-list-deep-n21 is still unfinished at 400 s / 1.3 GB and 091_projProp3
declines in 0.00 s (a guard, not time). Remaining bean gap tags: 4 tags / 5
rows — `infer-proj-prop-guard-(open)` (091), `unbounded-reduction-(open);slow-ok`
(fueled-chain), `defeq-depth-slow-(open);slow-ok` (grind-ring-5),
`bean-arith-slow-(open);slow-ok` (magma deep-n21, pair-n7). Closing them under
the unchanged gate means real speed factors: grind ≈ 3.2×, fueled-chain ≈ 5.2×,
magma pair-n7 ≈ 2.1×, plus the 091 guard, whose faithful form is *not* a quick
patch (see the parked `infer_proj` loose-bvar finding: Lean's guard shape
regressed `098_projRed`, so bean's ctor-telescope representation disagrees with
Lean's somewhere and must be reconciled, not bolted on).

**Increment 4 landed 2026-11-29 — nested (flat) recursors.** The kernel now
handles Lean 4.36's flattened multi-motive recursors for nested inductives
(`Lean.Syntax.rec/rec_1/rec_2` over the Syntax/Array/List block). Design:
bean ingests each rule the export ships (major ctor, field count, closed
RHS term) and the kernel *verifies* them exactly in the shape of Lean's
post-add `check_recursors`: (1) the recursor type is well typed and its
level-parameter list equals the derived eliminator list; (2) every
computation rule is type-preserving — bean builds the unreduced application
and the reduct (rule RHS instantiated at the recursor levels, applied to the
telescope and the ctor's field vars; the ctor telescope opened at the levels
the major domain shows) and requires defeq of their types. Iota reduction
replicates `inductive_reduce_rec`: rule chosen by the major's ctor name, RHS
applied to params+motives+minors then the ctor fields; mutual aux recursors
are checked against the whole installed block (env1), mirroring
add-then-check. A flat shape over an indexed main inductive stays a tagged
decline. The rules are never trusted as data: bean's re-verification is
strictly stronger than what the 4.36 binary itself performs.
Certification note: while landing, a ground-truth scan caught four bad
tutorial exports (054/057 non-positive, 117/118 reflexive-occurrence) that
bean had been *declining* — bean now rejects them with Lean's own
occurrence errors, and the derived-positivity guards match. Corpus
re-pinned, all honest: `init-prelude` decline→**accept** (the 21.5k-line
prelude verifies end-to-end in 0.75 s; the `ctorElim`/`ctorIdx` chain that
needed flat iota now checks); `grind-ring-5` decline→**timeout** tagged
`index-aware-recursors-(open);slow-ok` (semantics landed — bean grinds the
ring grind time-bound; acceptance is a lazy-delta pricing perf increment);
seven bad fixtures decline→**reject** (nested-unused-param,
proj-of-imax-prop, extra-rec, 054, 057, 117, 118 — bean actively refutes
each). All 193 fixtures match their pinned rows; four suites green
(7+15+21+20); bare-ocamlopt gate green. Footprint after landing: kernel
1,362 (cap 1,550), bean tier 760 (cap 760), kernel+bean 2,122 (wall 2,200,
headroom 78), kernel+mean 1,564. Remaining gap tags:
`infer-proj-prop-guard-(open)` (091 decline), `unbounded-reduction-(open);slow-ok`
(fueled-chain), `index-aware-recursors-(open);slow-ok`
(grind-ring-5), `bean-arith-slow-(open);slow-ok` (magma ×4) — the
diet-to-2,000 ratchet stays gated on zeroing these.

## Known risks / watch-outs

- The BACKEND hooks (`expand_other`, `def_eq_other`, `other_type`) are the
  *only* place where mean can make semantic judgments — that is how
  literal-aware iota and gated Nat primops will land in P4. Each hook has a
  bean-side desugared counterpart; hook equivalence is certified by
  differential laws + golden fixtures, not by reading mean. Keep the hook set
  minimal: every hook is a crack in the "performance engineering only" wall,
  and new hooks need an explicit differential law the day they're added
  (`reduce_nat_prim` was removed as kernel-dead; P4 re-adds it with its law).
- Budget discipline has exactly one binding number: the kernel+bean
  footprint. With bean's tier at 760 (2026-11-29), the 2,200 wall caps
  kernel at 2,200 − bean_measured — **0 lines of headroom today**
  (kernel 1,442, bean 758, post increment 5) — tighter than kernel's own
  1,550 sub-cap — against a remaining roadmap priced +100–160
  (fueled-chain lazy-delta, 091/eta hardening; nested recursors landed). The margin is
  thin *by design* — it is what keeps "auditable in a day" honest. The
  gap closes on craft, not features: Lean-style single-path recursor
  synthesis (rules and indices as data, not separate code paths), the
  remaining kernel diet (~65 down to its ~1,175 floor), and mean's
  scanner being cheap (yojson ingest ≪ bean's hand-rolled parser).
  Renegotiating *features* is off the table by owner decision (all good
  fixtures accepted, no declines); the wall moved 1,600 → 2,200 on
  2026-11-28 in the open and is final, with the post-gap ratchet to
  2,000 committed; if the corpus gate shows the families overshooting
  anyway, the measured numbers go back to the owner rather than a family
  quietly being dropped.
- mean's `Z.t` literals mean Nat iota (`Nat.rec` on a literal major premise)
  and all Nat arithmetic must live inside `reduce_nat_prim`; the functor must
  stay literal-blind. Differential parity + dedicated Nat-lit properties are
  the certification mechanism.
- `hc` intern tables across domains: reader-thread interning + per-domain tag
  ranges (mean-but-tiny.md) rather than a shared weak table.
- Memo caches are content-keyed, both signs, full-clear on overflow: the
  sound key is (env-gen, ctx-content, terms) — FVar ids are globally fresh,
  so ctx entries compare by `ctx_equal`; `Obj.magic`-derived address keys are
  UNSOUND (measured: freed cons cells get reallocated and served false hits)
  and must never return.
- Arena contract: `Init.Prelude` decls, when present, come from official
  releases — bean must resolve `Nat/Char/List/String/Eq` dynamically from the
  stream, never hardcode indices.
- Transparency (amended 2026-11-30 against Lean 4.36.0 ground truth): theorem
  bodies are unfoldable during checking — `has_value()` counted `is_theorem()`
  until lean4#14896 (merged 2026-11-23) — so bean's δ covers def/opaque/theorem
  alike (bean has kernel-checked every body it unfolds). Defeq does it *lazily*:
  `whnf_core` (δ-free) at every pair, δ only at stuck pairs. The previous line,
  "Lean 4 theorems are opaque during checking", was simply wrong for 4.36.0.
