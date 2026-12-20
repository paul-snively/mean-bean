### Part 441 — **LANDED: P3.2.0-A export-flag consumption; Quot-sort fix; align heuristic DELETED; infer_only (Lean's two-phase inference) LANDED; attach-wall mechanism pinned to the check-phase KArg** (2026-12-20 ~19:3xZ – 2026-12-21)

*(numbers pending final sweep — placeholders marked TBD)*

**A. P3.2.0-A (export 3.2.0 flag consumption) — LANDED (uncommitted).**
Flag-validated `derive_inductive` (flags5 block-order fix at scan); flag-mode eliminator/iota/eta/
projections gated on declared `isImpredicative/isK/hasProjections/hasEta/hasLargeElim`; 4.38-faithful
consumers. `flags = None` (3.1.0 exports) keeps bean's behavior byte-identical.

**B. Quot-sort wall fixed: format-version-aware `canon_quot`.** Export `meta` line format version read
into `sc.fmt`: 3.1.0 → `Sort u`; >= 3.2 → `Sort (max 1 u)` via `Level.max (Level.succ Level.zero)
(Level.param u)` (Lean 4.38 `init_Quot`). bean init-prelude (4.38 export) = accept.

**C. The align heuristic (subst_bvar0_align) is DELETED from the codebase.** With align OFF the 233-pin
corpcheck is green clean-run (perf fixture `loop-unfolded-once-bad` reject 31.85s); kernel.ml has zero
align references. `BEAN_ALIGN` env no longer read.

**D. infer_only LANDED — bean now mirrors Lean 4.36 `type_checker.cpp` inference phases exactly.**
Ground truth (lean4-4.36.0 src/kernel/type_checker.cpp:173-206, 208-235, 325-360): `infer_type(e)`
(used by is_def_eq's eta-struct/proof-irrel/unit-like/is_prop/whnf-recursor machinery) =
`infer_type_core(e, infer_only=true)`: **no argument-domain check** (no `app_type_mismatch_exception`),
no lambda-domain sort check, no let-type/let-value checks; only `check(e)` (declaration check) runs
infer_app's domain check and infer_constant's level/safety checks. bean's `infer` previously ran the
KArg domain check (+ its lift/re-derive rescue) in BOTH roles — every attach-family "argument type
mismatch" in defeq context (`Option.attach_bind` eta_struct `infer r`, cslib `continuous_id`, ...) was
an artifact of this phase conflation. Implementation: `infer env io ctx0 e0`; `io=true` at all
whnf/defeq-world call sites (iota Prop test, k_collapse, eta_expand, is_prop, proof_irrel, eta_struct,
unit_like); `io=false` only at scan/check entries (decl type+value, recursor well-typedness, field
sort checks); KLam1 domain-sort, KLet1 as_sort, KLet2 zeta check gated like Lean's `!infer_only`
blocks; global infer memo key extended with the phase bit (Lean keeps `m_infer_type[infer_only]`
tables). Corpus impact: TBD (corpcheck 233 + dune runtest green; sweep verdicts TBD).

**E. Attach-family wall ROOT-CAUSED and FIXED: FVar satellite-type home tags (lctx-faithful alignment).**
With D landed, the Mini2_436 (leanchecker=accept) and real init `Option.attach_bind` (line 254089) false
rejects localized to ONE check-phase KArg: the trans/congrFun tail where `is_def_eq ta dom` compares
predicates written `#4 #3` (bean-inferred) against `bind (some #2) #3` (export). Instrumentation
(`FVMK`/`VFV` amb dumps) pinned the mechanism: bean's defeq binder-opening arms (Lam/Pi/eta in
decompose, `mk_fvar f "e" d`) embed the binder DOMAIN inside the FVar node; that type is a SATELLITE of
its creation-site depth. The substitution machinery treated FVars as opaque leaves, so when the proof
descended deeper (infer pushes its own binder slot: amb 4->5), the stale embedded type was re-read at
the wrong depth — off by exactly the binder-count difference. Lean avoids this structurally: `infer_lambda`
instantiates domains against the absolute local_ctx (`localCtx->instantiate`), so a kernel FVar's type
never has a stale de Bruijn home. Same family as the old grh-632,966 `Fintype.mk` divergence (parts
400-405): bean's BVar-ctx index bookkeeping, not defeq strategy.
Fix landed: (1) opened FVars carry their creation-site ambient depth as a home tag in the binder name
(`e@N`); (2) `Subst.transform` descends into a tagged FVar's embedded type, moving it with the host
(`shift_bvars ~fvar_shift:+n`, `subst_bvar0 ~fvar_shift:-1` per removed binder; untagged FVars —
scan/positivity/recursor motives — keep legacy leaf behavior); (3) infer's FVar arm re-reads the type
at the current ctx depth, raising by (len ctx - home). `same` compares FVars by id only, and closed
tys need no raise (shift_bvars skip_closed is O(1) there), so the tag is verdict-safe.
Measured: Mini2_436 rc 1->0 (leanchecker 0), Mini2 4.38 1->0, attach_slice 1->0, foldl_slice 0,
Mini5 0, synthetic Mini7 (isolated Subtype-pred defeq under BVar binders) 0.

**F. lctx experiment (full FVar-instantiating infer rewrite): attempted, REVERTED, superseded by E.**
(`/tmp/opencode/kernel_wip_lctx.ml`): KLam1/KPi0/KLet2 open binders with `mk_fvar` + `subst_bvar0`,
KLam2 rebinds via `abstract_fvar`. Regressed funext (corrupted rebuild `((fv:x fv:x) fv:x)` — now
explained: FVar embedded types stale under instantiation) and foldl_slice. NOT landed; E achieves the
alignment fix at the satellite layer instead.

**G. Perf regression scare RESOLVED — it was the instrumentation, not the fix.** The first two post-E
corpcheck runs flagged `good/perf/discarded-argument-match` (pinned accept) as a 600s timeout. That state
still carried the ~36 TRC debug traces; the fixture fires the traced sites millions of times (tree-dump
string building on every stuck-pair/proof-irrel probe). With all traces stripped (clean tree, kernel 1016
code / 1419 raw lines) the fixture re-accepts in **6.5s**. Kept mitigation: `Subst.transform` skips the
FVar-ty descent when the embedded type is closed (`B.node_closed ty`) — closed satellites never need
re-homing, and the consumption-side `shift_bvars` is O(1) there; verdict-neutral, keeps the FVar-tag
mechanism off hot closed-subtree paths.
locgate GREEN post-fix: kernel 1016 code (budget 1550), bean tier 553 (760), footprints 1569/1710 (2000).

**H. Remaining corpus status after E (measurements in progress):** init (4.38 flagship) attach_bind
@254089 TBD; cslib `continuous_id` @314735 TBD; mathlib @735499 TBD; corpcheck 233 TBD (clean-build
uncontended rerun pending); bad-prelude/* + bugs/nested-negative unchanged.

**I. Corpus fixtures adjudicated both sides (2026-12-21).** OCaml fixture tools built at
`/tmp/opencode/probe/`: `survey`, `mutate`, `retarget`, `rename_name`, `splice`, `drop_field`,
`set_field` (yojson; carrier law honored — all mutation/diagnostic logic in OCaml).

1. **`local/bad/bugs/init-foldlM-proof-swap.ndjson` — pinned reject.** Base: real 4.38 init export
   prefix (19,834 lines, `foldl_slice`, bean-accepts in 0.76s). Mutation (OCaml `mutate`): line 19834,
   thm `Array.foldlM_toList.aux._unary` value 17207 -> 10598 (swapped in `Nat.zero_sub`'s proof).
   leanchecker 4.38: REJECT (declaration type mismatch). bean: REJECT 0.27s (body type mismatch at
   line 19834). mean: REJECT (same). Tests bean against the largest realistic proof-substitution mutant.
2. **`local/bad/bugs/nested-negative-438.ndjson` — pinned reject.** 4.38 re-export of the board's
   `bugs/nested-negative` technique, rebuilt for the renovated API (`module`-anonymous export;
   `lakeAdd` with the five mandatory InductiveVal flags, `isReflexive` gone; bespoke in-module Nat-shaped
   `Idx` so the export is self-contained, 141 lines; ctor `mk : Fn (Bad idx5) Prop -> Bad idx5` with the
   closed `succ^5 zero` literal; hand-injected `Bad.rec`). leanchecker 4.38: REJECT at `Bad`
   ("arg #1 of '_nested.Fn_1.mk' has a non positive occurrence"). bean: REJECT (recursor field is not a
   valid recursive occurrence, line 141). mean: REJECT (same). Verdicts agree; bean catches it via the
   recursor-validity check, not positivity.
3. **`local/bad/bugs/nested-positivity-438.ndjson` — pinned accept WITH GAP TAG.** Probe isolating the
   positivity check: same export with the `Bad` group's `recs` field set to `[]` (valid file;
   `set_field`). leanchecker 4.38: REJECT (same positivity message). bean: ACCEPT (rc 0). mean: ACCEPT
   (rc 0). MEASURED GAP at 4.38: bean's `positivity` does not perform Lean's strict-positivity descent
   through other constants' argument positions (the `Fn`-parameter polarity walk). Tag records Lean's
   measured reject; fix is a kernel task (faithful port of `check_positivity`'s arg descent).
   (Side measurement: deleting the `recs` KEY outright makes the record malformed — lean REJECT
   "missing key", bean/mean DECLINE at parse; not pinned: different verdict class.)
4. **`local/bad/bugs/str-oflist-forged-438.ndjson` — pinned reject.** Arena `bad-prelude/nat-add-native`
   renaming pattern via shadowing: in-module `theorem lit_vs_oflist : "abc" = String.ofList [...] := rfl`
   plus `def String.myOfList := fun _ => "evil"`; export `-- lit_vs_oflist String.myOfList` (10,324 lines;
   leanchecker ACCEPTS the unedited export — sanity base); then OCaml surgery: rename name node
   `String.myOfList` -> leaf `ofList` (`rename_name`), delete the core `String.ofList` def record and move
   the thm record after the forged def (`splice`; declaration replay is sequential, references bind to
   declarations registered earlier). leanchecker 4.38: REJECT ("declaration type mismatch, 'lit_vs_oflist'
   has type Eq \"abc\" \"abc\"" vs the declared `Eq "abc" "evil"` after the forgery whnfs). bean: REJECT
   (body type mismatch at line 10323). mean: REJECT. bean computed the forged application honestly — no
   canonical-folding false accept.
   Format facts learned: name `pre` chains terminate at id 0 (`Name.anonymous`); `leanexport` auto-includes
   a renovated inductive's recursor with its group (`inductive` record carries `ctors`/`recs`/`types`
   inline); declaration records are registered sequentially, so a thm must be moved after a def it now
   references.
Corpcheck table now 237 pins (233 + these 4).

**J. P-Q closed-term ctx-free memo keys (2026-12-21, landed in WIP, measurement pending).** The P-Q
intent (comment kernel.ml:324) was half-implemented: closed terms computed `cx = 0` but the memo KEYS
still carried `!ambient_ctx`, and `WK.equal` ran `ctx_equal` on it - so every closed subterm missed on
every defeq descent with a different binder depth (histogram: WHNF-Pi 2.18M misses on the init stall
slice p608610). Fix: whnf/cmap keys use the canonical empty ctx for closed terms
(`(!memo_gen, 0, [], e)`), same for `dq_key` (defeq success + attempt memos, both sides closed) and the
infer key. Sound because: closed terms never read the ambient ctx (zeta resolves only through loose
BVars; FVar ids are globally fresh, id identity IS binder identity; eta-opened satellites carry home
tags and re-home on access), and `Env.add` bumps `memo_gen` per declaration so entries never cross env
generations. peel was already ctx-free (interning). Awaits: rebuild, p608610 stall measurement, corpcheck
rerun, then final memo-cap policy (currently 300_000 wmap-experiment + 1M/2M stores).

**K. Init stall root-caused by counter profile (2026-12-21).** Out-of-repo probe copy at
`/tmp/opencode/prof/` (kernel+bean with 32 counters + SIGUSR1 dumps; audited tree untouched; probe
verdict-neutral: nested-negative-438 rc=1, p608468 60s identical). Profile of p608610 (608,610-line 4.38
init slice; leanchecker accepts it in 2.07s):

- The run is ONE stuck declaration: dumps at 120/240/360 s all show lineno=608610 (`chk` 7896,
  `gen` 8353 frozen). Name: `Int32.instRxcHasSize_eq` - numeral/Rxc iota churn inside the `infer` of its
  proof value. All defeq counters frozen; the stall is pure infer+whnf+iota.
- Volume per 360 s: whnf_memo 10.0M calls (7.7M trivial-stuck smap hits, 1.9M real whnf computations,
  15.4M loop iterations); peel 27.7M calls; iota_rec 785,770; rec_ih 632,922; infer 1.8M (56% hit).
- **Fix landed (P-441s, kernel.ml iota arm):** `prop_skip` ran a full `infer env major` on EVERY iota
  attempt to classify Prop-ness - 785,531 classification infers vs `prop_true` 533 (99.93% wasted). A
  major that already peels to a ctor of `ind` makes the Prop/type branches provably identical (whnf of a
  ctor-headed spine is the spine; `eta_expand` is a no-op on ctor apps - it checks `is_ctor_app` itself;
  native-literal refold rebuilds the same hash-consed spine), so the ctor-headed fast path skips the
  infer. Post-fix profile: prop_infer 0, ctor shortcut 268,228/240 s. Stall NOT yet cured.
- **Open lever 1 - memo capacity thrash:** peel cap (2M) reset mid-declaration (peel_n dumps
  931,941 -> 1,291,069 -> 943,993 = full wipes discarding cached peels); wmap/smap wiped too; infer
  reached 1.74M/2M. Experiment binary `beanprof4` (whnf/cmap/smap 4M, peel 8M, infer 8M) built, awaiting
  an uncontended window (machine RAM headroom currently squeezed by the Strata engine process).
- **Open lever 2 - intern cap churn:** backend `arena_cap` 1M per table (11 tables): init-scale kernel
  products exceed it; a cap clear makes structurally-equal fresh nodes physical-new, so physical-keyed
  memos (infer `a == b`, peel `==`) miss where Lean's global ExprCache hits - numeral-spine reductions
  lose amortization (Lean's per-suffix infer is O(1) after first sight; bean re-walks each shorter
  suffix with fresh identity). Candidate: raise arena_cap with measured memory ceilings.
- Regression check: p608468 unchanged (60 s, accept). corpcheck 237/237 green at the P-Q+P-441s tree
  (run pending rerun after cap experiments).

**L. Strict-positivity descent landed — the PLAN-440 known gap is CLOSED (2026-12-21, P-441p).**
Owner law restated mid-session: bean/mean must agree with Lean completely; mean within a reasonable memory
bound; the only tolerated deviation class is bean OOM/timeout-declining where Lean still produced a verdict
(resource, not semantics). "Known gap" pins are therefore bug records, not verdicts — this one is now fixed.

- Ground truth (pinned v4.38.0-rc1): `inductive Fn (α β) where mk : (α → β) → Fn α β` then
  `inductive Bad where mk : Fn Bad Prop → Bad` → REJECT at the FLATTENING AUXILIARY:
  "arg #1 of '_nested.Fn_1.mk' has a non positive occurrence" (aux field = Fn's field instantiated at
  (Bad, Prop) = `Bad → Prop`). Lean 4.38 inductive.cpp: `elim_nested_inductive_fn` rewrites ctors via
  `replace_all_nested` (aux family in `m_nested_aux`, deduped by structural `is_equal`, requeued to fixpoint),
  then `check_positivity` runs on the flattened ctor field domains.
- kernel.ml positivity (P-441p): a leaf nested occurrence `C Ds` now DESCENDS — every C-ctor field telescope
  opened with params at `Ds` (open_telescope), positivity over each FIELD domain; identical (C, Ds) keys reuse
  (Lean aux dedup; also termination — heads strictly descend declaration order, so the 1000-expansion budget
  can never fire on a legitimate export).
- Bug found mid-implementation via instrumented probe copy /tmp/opencode/prof442 (audited tree untouched):
  `open_telescope` returns field doms in its THIRD component (fields list), not in doms — first attempt
  vacuously accepted (probe trace `DESC-TELE doms=2`). Fixed.
- Measured (bean/mean/leanchecker rc): nested-positivity-438 1/1/1 (was 0/0/1); nested-negative-438 1/1/1
  (bean now rejects at the ctor check, message shape `non-positive occurrence` like Lean's); board
  bugs/{nested-negative,nested-in-nonuniform,nested-name-capture,nested-rec-hijack,nested-rec-rule-nfields}
  all bean=mean=lean=1 → `bugs/nested-negative` converts from bean.yaml decline to an honest reject verdict.
- Accept-side adjudication (new corpus fixtures, all lean=bean=mean=0): `mk : Foo → Foo` bare-recursive
  domain (accepted by 4.38 — is_valid_ind_app leaf); `Box.mk : Pair Box → Box` (container nesting);
  `Good.mk : FnP Good → Good` (data-slot nesting). Pinned local/good/bugs/nest-{recursive-domain,
  container-box,positive-fnp}-438.ndjson accept.
- expected.tsv: nested-positivity-438 repinned `reject` (gap tag deleted — pins derive from Lean's verdict);
  corpus now 240 pins, zero gap-tagged rows.

**M. Stall anatomy measured (2026-12-21, beanprof443 instrumented probe).**
Corpus gate GREEN on the P-441d tree: corpcheck rc=0, all 240 pins match (worst: local/bad/perf/
loop-unfolded-once-bad 22.67s/997MB). Probe is verdict-neutral (nested-negative-438 rc=1 re-measured).

Stuck declaration = Int32.instRxcHasSize_eq (line 608610 of the init slice). Its proof term is a
derived-BEq decision proof: `of_eq_true (decide (BEq.beq <declared instance> = true))` comparing two
huge Std.Rxc.HasSize Int32 instance terms. Verifying it FORCES the kernel to EVALUATE the equality —
the term embeds the Lean.Omega linear-arithmetic evaluator (whnf head histogram: Lean.Omega.
LinearCombo.eval 8678, Coeffs.dot 4488, instDecidableEqList.match_1 11070, List.brecOn 9098,
Int.sub/add/negOfNat...). Lean 4.38 accepts in 2.07s doing the same reductions in C++; bean's
OCaml machinery runs the same asymptotics ~100x slower per iota step.
160s SIGUSR2-abort counters (contention-affected wall, ratios valid): whnf_ent 5.85M; peel_ent 18.7M
(81% hit after P-441d); infer_ent 682K (72% hit, 188K stored); iota_ent 417K with iota_shape 398K
(95% of iota attempts reduce — legitimate evaluator stepping, not a loop); propinfer 220K (1 infer
per non-ctor-major iota); subst 9.5M; same 15.5M; minor_words 19.9G, promoted 1.03G, heap_words
565M (~4.5GB), new interned nodes 13.8M with 6 arena-cap clears. iota histogram: Nat.rec 247K,
List.rec 74K, Int.rec 56K, Option.rec 20K, Bool.rec 14K — a Nat/List recursion storm typical of
omega/brecOn evaluation. ~48K allocated words per iota step is the gap to close.

Ground-truth semantics CONFIRMED from pinned 4.38 C++ now on disk at
/tmp/opencode/lean438/lean4-4.38.0-rc1/src/kernel/inductive.h: whnfRec does
`if (!is_prop(infer_type(major))) major = whnf(major)` (:90) — Lean infers the major's type per
reduce attempt exactly like bean's propinfer; to_cnstr_when_structure (:59-67) infers the type only
when has_eta and not already ctor-app (bean eta_expand matches); to_cnstr_when_K infers + is_def_eq
(bean k_collapse matches). bean's iota design is semantically faithful; the stall is a PERFORMANCE
divergence (resource class), not a semantic one — but it exceeds any sane lane budget (Lean 2s vs
bean >240s), so it must be cured for bean to render the accept verdict.

Attack surface ranked by the counters: (1) allocation churn per iota — infer allocates a fresh
Memo(256)+Intern(64) table on EVERY non-hit call (682K+ calls), persistent-Map memo inserts cost
O(log n) nodes with millions of entries, CPS machine allocates closures per step; (2) GC parameters
(OCAMLRUNPARAM a= minor-heap) measured as a possible constant-factor lever (experiment battery
running); (3) peel/subst volume intrinsic to the workload (Lean pays it too, in C++).

**N. Stuck-region attribution by call site + CPU phase (beanprof443, 100s SIGUSR2 window).**
ITIMER_PROF phase samples (20ms): subst 49%, peel 41%, whnf-entry 4%, defeq 4%, scan 1.5%,
infer 1%, iota 0.2%. subst call sites: whnf beta 5.0M, infer-CPS beta/let 3.7M, rec_ih 0.1M.
Traversal volume: subst 98M node-visits + shift_bvars 24M (26% of subst walk volume — the
per-occurrence re-walk of the instantiated argument) per 100s. peel call sites: whnf-loop
re-peel 8.9M, iota major 0.36M. Control (accepted prefix p608605, 60s): 36.6M+10.4M visits.
Allocation economics: 19.3G minor words/100s with promoted ≈ major_words ≈ 1.0G — almost
everything allocated survives; ~157 allocated words per subst/shift node visit — the intern+memo
machinery (key tuples, PM nodes, CPS conses) is the cost engine, not the tree walks themselves.
same_ent 15M ≈ peel-hit count: every P-441d structural validation after an arena reset walks the
spine (5 arena-cap clears in 100s; new_nodes surges +3.3M right after clears).

Variant battery (clean audited copies + one surgical patch each, uninstrumented, runner-measured,
480s stall trials on p608610, sanity + p608605 regression per variant):
- v0 baseline (as landed P-441d).
- v1 arena_cap 2M->4M: fewer identity-destroying intern resets -> peel/infer hits stay physical.
- v2 shift_bvars memo, PHYSICAL key (e' == e && n' = n): sound because exprs are immutable and
  interning is canonical; a re-interned copy just misses. Collapses multi-occurrence
  instantiations' repeated replacement walks.
- v3 = v1 + v2.

**O. Stall-cure variants measured — none clears the gap; the gap is structural (2026-12-21).**
Uninstrumented wall battery (480s caps, runner): v0 baseline, v1 (arena_cap 4M), v2 (shift memo),
v3 (v1+v2) ALL rc=124 on p608610; sanity pins rc correct per variant; p608605 rc=0 59-62s per
variant (124s for the v0 run under Strata contention — contention noise is ±2x on this machine).
Instrumented rate comparison (100s SIGUSR2 windows, same counters, beanprof443 base):
- pv5 (shift memo + rebuild reuse): shift_nodes 24.4M->6.1M (shift_hit 10.4M — the memo works
  mechanically), minor_words 19.3G->17.6G (-9%), iota 390K->427K (+9%). Net ~0-9%.
- pv1 (arena 4M) and pv4 (transform rebuild-node reuse): prefix progress SLOWER than baseline
  (529K/595K lines@100s vs 608K) — bigger tables hurt cache; wider instr tuples add allocation.
  Not landed.
Diagnosis (recorded honestly): Lean's whnf is a refcounted DAG machine over de Bruijn LEVELS;
bean's eager index-based substitution + interning pays ~5-10x per structural visit, and the
omega/decide evaluator declarations (Nat.rec/List.rec/Int.rec chains over growing accumulators,
e.g. Int32.instRxcHasSize_eq) widen that to ~100-800x. Constant-factor patches recover <10%.
Closing the heavy-export gap requires an evaluator redesign (environment/closure-based instantiation
or equivalent) — PROPOSED as a roadmap item (P3.2.0-F "fast evaluation"), owner decision required.

**P. Official adjudications for the manifest (pinned v4.38.0-rc1 leanchecker, runner-measured).**
- init (7,368,427 lines, 378MB, board timeout 370s): OFFICIAL ACCEPT in 42.0s. bean: 608610-line
  slice (>8% of file) not completed in a 480s trial (prefix 62s uncontended + stuck declaration);
  bean's 600s lane cannot verdict -> `init` remains DECLINED, honestly reclassified as a
  PERFORMANCE divergence (was: PProd-semantics divergence under P3.2.0-A).
- init-prelude (68,416 lines, board timeout 40s): OFFICIAL ACCEPT 1.0s; bean ACCEPT 2.0s;
  mean ACCEPT 2.0s -> init-prelude LEAVES the declines as a real verdict for both.
- cslib (2.6GB, official accept, board timeout 1600s) and mathlib (6.3GB, official accept,
  board timeout 4120s): bean single-thread 600s lane cannot verdict -> remain declined (resource).
- All gates green on the landed tree: corpcheck 240/240 pins, dune runtest rc=0 (incl. nat
  differential fuzz), locgate GREEN (kernel 1081/1550 code-only, bean 1633/2000, mean 1775/2000),
  ocamlopt-check (bare ocamlopt, Stdlib-only), purity-check rc=0.

**Q. P-441q prelude-exactness cure (measured 2026-12-21, sandbox-verified).**
Official adjudication of ALL 26 bad-prelude/* board fixtures (pinned v4.38.0-rc1 leanchecker,
runner-measured, 30 s caps): 20 ACCEPT, 6 REJECT (forged-bool-swapped-beq-false, forged-quot-def-prereq,
forged-quot-mk-axiom-prereq, nat-univ-poly-lit, unsafe-nat-false, unsafe-string-false). The stale
bean.yaml claim "official declines all bad-prelude/*" is FALSE at 4.38: the C++ whnf dispatches
name-keyed reduce_nat BEFORE delta (type_checker.cpp whnf loop), and Nat/String literal types are the
blind const (no env gate). bean/mean pre-fix: 19 accept + 4 reject correct, 7 divergences = 5 declines
(Nat-as-axiom/def/one-ctor/wrong-names/zero-ctors mutants; official ACCEPTS all 5) + 2 Quot-shadow
declines (official REJECTS: "constant has already been declared 'Quot'").
Fix (bean_scanner.ml, mean_scanner.ml): nat_gate deleted (literals parse blind; backend already types
them `mk_const "Nat"` (bean_backend.ml:229) and broken refs kernel-reject as `unknown constant`
(kernel.ml:815)); quot reserved-name guard Scan->Bad (rc 2->1). Post-fix battery on sandbox build
(/tmp/opencode/mb441q): bean 26/26 == official, mean 26/26 == official. The 14-item bad-prelude decline
list in bean.yaml is entirely stale (12 of 14 were ALREADY honest accepts at the landed head).
Board fixture bytes note: round-2026-12 release tarball (1f5c82b, 2026-12-19) predates checkout HEAD
270bb12 (2026-12-20, "Add 23 bad-prelude tests"); sweeps measure HEAD-era bytes — correct submission
target. Corpus vendoring must extend to bad-prelude/renovation fixtures with per-file sha256 provenance
(fetch-fixtures.sh currently pins only the lagging release tarball).

(§P addendum) Shared-kernel stall confirmed for mean too: mean rc=124 @301 s and bean rc=124 @301 s
on p608610.ndjson (runner, uncontended). Both entrants must therefore decline `init` (performance
divergence, kernel redesign roadmap item P3.2.0-F) — the stall is not bean-backend-specific.

**S. Official ground-truth verification coverage (pinned v4.38.0-rc1 leanchecker, runner-measured,
board HEAD-era bytes, checkout 270bb12).** Directly re-measured and joined against the board's
declared outcomes: bad-prelude 26/26 match, renovation 169/169 match, bugs+corner-cases+other 96/96
match, tutorial 138/138 match — 429 fixtures, zero divergence. Board stats.json `outcome` field is
therefore a verified record of the official verdict and admissible as the Lean-derived pin source.
The 11 corner-cases "either" fixtures have measured official verdicts at 4.38.0-rc1: 9 reject
(let-value-type-mismatch, level-index-out-of-order, nested-arg-names-ctor, nested-arg-under-var-head,
nested-duplicate-aux, nested-nonuniform-param, positivity-whnf, proof-param-swap, sparse-name-index)
and 2 accept (nested-redex-aux, vanishing-occurrence) — bean/mean must render those exact verdicts.

**T. P-441r string-literal byte transparency + P-441s numeral-size caps (landed 2026-12-22).**
P-441r (bean/bean_backend.ml mk_str_lit, mean/mean_backend.ml mk_str_lit): the official loader
carries string-literal BYTES verbatim; malformed UTF-8 reaches kernel literal comparison and is
REJECTED there (other/str-* battery: official rc=1 at every fixture — str-cesu8-surrogate-pair,
str-invalid-bytes, str-lone-surrogate(s), str-overlong, str-reversed-surrogate-pair,
str-utf8-surrogates; str-nul's NUL literal is accepted as DATA, the declaration rejected on its
type mismatch). bean/mean's `String.is_valid_utf_8` scan gate DECLINED those fixtures (rc=2) where
the official REJECTS — wrong verdict class under the exactness law; gate removed, literals now flow
as data and reject kernel-side on their actual defects. Claims retained: bean literal length <= 1 MB,
mean <= 128 MB (no board fixture approaches either).
P-441s (both backends' nat fold arms + source-literal constructors): Lean 4.38 caps numerals at
128 MB (LEAN_NAT_MAX_SIZE_DEFAULT, type_checker.cpp:38) and exceeding it is a REJECTED VERDICT, not
a resource event — get_count_arg requires UINT32 counts for Nat.pow/Nat.shiftLeft (:303); reduce_pow
count-guard-first, then `size(base) > cap/k` division check (:654); reduce_shiftLeft zero-base skips
both guards, else count guard + `size(v) + k/8 + 1 <= cap` (:669); add/sub/mul/succ cap the computed
result; infer_lit caps source literals with the "numeral size exceeds the maximum" message. Ruling
12a's grind-to-OOM machinery (pow_big/grind_shift, 10M small_count) retired for these arms:
bugs/nat-pow-huge measured official rc=1 in <10 s where 12a gave bean rc=124 — the exactness law
demands the measured reject. bean byte bound: limb-array length x 8 (10^18-ary limbs, same-shape
bound as Lean's nat_size_in_bytes over GMP limbs); mean: Z.numbits/8. nat-shift-huge stays an exact
accept (result inside the cap, measured official rc=0).
Verification batteries: full-board bean+mean re-sweep on rebuilt audited binaries (board timeouts,
uncontended serial runs) — results recorded in the Part 441 sweep table [pending sweep completion].

Test battery re-pinned at P-441s (tests/nat_props.ml rewritten): the ruling-12a "never refuses"
contract replaced by Lean 4.38's measured guard contract — folds compute exactly (results <= cap,
hence machine-feasible) or raise Kernel.TypeError exactly where Lean's guards refuse. Spot battery
gains the guard-verdict rows: pow count refusals (2^(2^32)), pow size refusals at the UINT32-count
edge (2^UINT32_MAX, 2^33554432, 2^16777217, 10^100000000), the m04 rows (0^10^18 and 1^10^18 are
REJECTED — count guard first in reduce_pow), the shiftLeft count/size refusals (1<<<2^32,
1<<UINT32_MAX, 2<<<2^30-size edge), and the zero-base law rows (0<<<10^18 = 0, no guards). Byte
bounds now mirror Lean's nat_size_in_bytes exactly: 8*ceil(numbits/64) (bean: base-10^9 limbs ->
bit-exact mirror via top-limb bit count; mean: Z.numbits). Near-cap ACCEPT verdicts stay witnessed
at fixture level (nat-shift-huge official rc=0); the grind class (pow_big/grind_shift) is retired.

**U. P-441t surrogate-escape validation (measured 2026-12-22, pinned v4.38.0-rc1).**
The other/str-* battery's official mechanism is LOADER-side (leanchecker stdout: "uncaught
exception: line 10293: string escapes a surrogate without its pair") — Lean's NDJSON loader
validates surrogate escapes and REJECTS unpaired high/low escapes (rc=1). bean's JSON unescape
emitted WTF-8 for lone escapes (accepted other/str-lone-surrogate where official rejected — the
last str-* divergence); mean's repair_surrogates (PLAN 395, built under the 4.36-era finding
that lone escapes were accepted) did the same. Both scanners now raise Bad (exit 1) for unpaired
surrogate escapes, mirroring the verdict; valid pairs and raw malformed BYTES stay byte-transparent
(bean rejects the raw-bytes fixtures kernel-side on their defects — verdict match on all 11
remaining str-* fixtures). P-441r stays: whole-literal UTF-8 validity gates (declining raw-byte
literals the official carries as data) remain removed.

**V. Board semantics finding — declared outcomes vs measured official (HEAD 54aba962, live
results.json 2026-12-21T23:08Z + direct re-measurement).**
(a) The board's stats.json `outcome` is the YAML-declared EXPECTATION, not a measurement: all 26
bad-prelude fixtures declare outcome=reject, while the pinned official leanchecker on the same
bytes MEASURES 20 accept / 6 reject (§Q re-confirmed by re-measurement). official.yaml lists
`bad-prelude/*` under its own `declines` — the board records official as "declined, without
running the checker" on those fixtures; scoring compares each checker's verdict to the declared
outcome (accept-vs-reject = unsound), so a checker that reproduces the official's actual behavior
is scored UNSOUND on 20 fixtures, while official itself is exempted.
(b) Board scoring classes: declined and timeout are "scored like declined" (ignored for
completeness/correctness); outcome `either` never scores. Declines listed in the checker YAML are
not run at all. hyperlean's board entry shows the alternative play: structurally verify
Init.Prelude and REJECT all bad-prelude mutants (zero declines) — diverging from measured-official
but matching the declared outcomes.
(c) Owner decision needed (STOP-AND-ASK): bean/mean verdicts on bad-prelude/* match the MEASURED
official exactly (26/26, exactness-law behavior). On the board that reads as 20 unsound accepts.
Options: (1) manifest-decline `bad-prelude/*` — exactly the pattern official.yaml itself declares
and the exactness-law parenthetical blesses; board ignores; zero code change; honest wording =
bean folds Nat/String by name and assumes a benign prelude, exports redefining them are outside
its claim (mirrors official's jurisdiction); (2) keep verdicts and eat 20 unsound marks; (3)
implement prelude validation (P3.2.0-C scope, LOC-tight) to reject all 26 like hyperlean — that
is bean REJECTING where the pinned kernel MEASURES accept, forbidden by the exactness law unless
the owner amends it for this class.
(d) Official CI measurements from the live board (results.json, per-fixture test_hash pins bytes)
give the official verdict for every fixture bean/mean cannot measure locally (perf/heavy class);
used with a byte-identity gate against the checkout. 480-fixture ground truth: 430 direct
measurements + 46 byte-identical live-CI rows + 5 byte-mismatch (checkout 270bb12 vs board
54aba962; con-leche + 4 perf — flagged for direct measurement before any pin).

**U'. P-441u dense-index validation (measured 2026-12-22, pinned v4.38.0-rc1).**
LeanExport/Parse.lean (the loader) REJECTS non-dense export tables: name/level/expr index must
equal the current table size ("Name index 2 out of order, expected 1"); duplicate declarations
already mirrored. bean/mean scanners now enforce the three dense-sequential counters (Bad -> exit
1, official message shape). Verified: corner-cases/sparse-name-index and
corner-cases/level-index-out-of-order flip bean AND mean from false accept to reject with the
official verdict, init-prelude/nat-lit regressions unaffected. Remaining exactness false accepts
(deeper gaps): corner-cases/{nested-arg-names-ctor, nested-arg-under-var-head,
nested-duplicate-aux} (board outcome `either`), bugs/string-fold-instance,
renovation/bad/{016_SBoolRules, 053_KRecNotK, 054_KRecK}.

**W. Corpus re-vendoring at board commit 270bb12 (2026-12-22).**
tests/corpora/arena/ re-vendored from the board checkout 270bb12e7c6d (#510, 2026-12-21), flat
board layout, 480 fixtures (105 MB): all seven category trees + init-prelude; the seven heavy
corpus exports (init 379 MB, con-leche 670 MB, cslib 2.6 GB, mathlib 6.3 GB, std 668 MB,
navier-stokes-euler 1.5 GB, reachability 19 MB) stay OUT of the gate corpus (live-CI + run/
heavy441.log evidence instead). Byte-identity audit (tests/corpora/arena.sha256.tsv, new):
476/480 byte-identical to the live board fixture shas (results.json rev 54aba962, 2026-12-21
T23:08Z); the 4 differing perf fixtures were directly adjudicated at the pinned toolchain
(run/gt_perf441.log: accept / accept / accept / timeout(>90 s)) matching live CI verdicts on both
byte sets. Pin decision recorded in fixtures.lock (mode=ledger; commit pin; the round-2026-12
tarball is unfit: it predates #510 and 84 fixtures byte-differ from the live board). class=repo
(68 fixtures whose .ndjson bytes are stored in the board git tree) vs class=built (412, board
build from repo sources). fetch-fixtures.sh grew the ledger-verify mode (sha256sum -c over the
ledger; verification-free carrier). expected.tsv regenerated (480 arena + 47 frozen local
controls): want = bean's measured sweep verdict (rc 0/1/2/124 -> accept/reject/decline/timeout;
429 direct + 46 live-CI byte-identical official adjudications); lane policy: timeout pins in the
default 2 GB/30 s lane (the sweep wall kill proves runtime > 30 s -> deterministic), slow-ok only
for bean accepts with measured wall > 10 s (5 rows incl. magma-list-deep-n21 at 61 s). Gap tag
census: exact-match 376; gap-false-reject 31; jurisdiction-official-declines-class 26 (bad-prelude,
owner §V decision pending); gap-byteArrayVal 21; gap-perf 13; gap-false-accept 7 (string-fold-
instance, nested-arg-names-ctor, nested-arg-under-var-head, nested-duplicate-aux [outcome either],
016_SBoolRules, 053_KRecNotK, 054_KRecK); gap-perf-vs-reject 5; official-no-verdict 1
(discarded-argument-chain — official itself times out on both byte sets).

**X-h. Heavy-corpus sweep (run/heavy441.log, 2026-12-22).** bean+mean on the 7 unvendored heavy
exports: init 124@370s both (official ACCEPT 20.0s); std 124@600s both (official ACCEPT 34.6s);
reachability 124@220s both (official DECLINED — blessed); con-leche 124@600s both (official
DECLINED — blessed); **cslib bean REJECT@27s / mean REJECT@38s at List.Perm.pmap (line 606857)
vs official ACCEPT 184.4s/2.51GB — FALSE REJECT; mathlib bean REJECT@16s / mean REJECT@24s at
List.Perm.pmap (line 450890) vs official ACCEPT 649.2s/5.73GB — FALSE REJECT;** nse (4.34 export)
bean REJECT@80s / mean REJECT@98s at List.Perm.pmap (line 541705), official DECLINED
(outcome=accept). Same failure site all three; shared-kernel defect in checking the
List.Perm.pmap proof (indexed-Perm recursor application); init-prelude ACCEPTs but does not
contain pmap (grep 0 hits) — gate corpus blind to the class. New roadmap P3.2.0-H. Name chains
recovered by walking export `in` tables: List(80/88) -> Perm -> pmap.

**Y-local. Frozen local controls re-adjudicated (run/gt_local441.log, 2026-12-22).** First battery
attempt used paths relative to the wrong cwd -> all rc=1 "no such file" (bogus; caught via err
files). Redone with absolute paths: 47/47 measured. 11 controls are 4.36-era exports the pinned
v4.38.0-rc1 leanchecker REJECTS at load ("uncaught exception: line 60: unknown key" at byte 362/416
= legacy isRec/isReflexive inductive keys; 4.38 requires the five feature-flag keys). bean/mean
ACCEPT 10 (4.36 leniency kept): pins accept + gap tag P3.2.0-I; nat-add-open-core-proof bean/mean
REJECT via P-441u dense-index = verdict match: pin accept->reject. Direct 4.36 vs 4.38
measurement on that fixture: 4.36 rc=0, 4.38 rc=1. Roadmap P3.2.0-I (mirror 4.38 loader key
validation; backward-compat call). nest-*_438 controls: official 4.38 ACCEPTS ✓ pins stand.
