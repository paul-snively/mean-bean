# trace449 — mean concurrency conformance: Domainslib Pool waves + opt-in `-K` (PART-449)

Status: COMPLETE — all legs measured green on the final binary (sha256 `bec986eb7011e33b…`:
pool1 `max 1 (k-1)` + P9d `space_overhead=25`, i.e. the shipped tree; the rejected
`space_overhead=100` probe build `edae5586…` is superseded).

## Design (owner push shape, pre-registered "change 3", PLAN 16126-16137)

Replaces the part-125/126 `mean_shared.ml` Mutex/Condition claim scheduler (and the
`Domain.spawn`/`Domain.join` driver) with:

- `mean/mean_sched.ml` — scheduler DATA plane touched by the MAIN domain only: registration
  (ordinals in scan order; sole registrant — the V3 first-arrival barrier disappears), dep edges,
  ready queues, min-line error pinning, the published decl log, stall bookkeeping. No locks, no
  condition variables, no state shared with worker tasks.
- `mean/mean.ml` — wave engine: `Domainslib.Task.setup_pool ~num_domains:(k-1)`; each wave is one
  `Task.run` (the join) whose task async-dispatches contiguous chunk pairs to backend instances
  B1..B(k-1) while main runs chunk 0 on B0. Results merge into an ordinal-keyed `Map` and are
  recorded in BATCH order — the serial log order at every K. k=1 sets up an EMPTY pool: every
  wave runs on the main domain (measured main-thread precedent: PART 182/177).
- `mean/mean_scanner.ml` — main instance parses + registers; workers never parse: each wave hands
  instances a frozen `(array, count)` SNAPSHOT of the append-only tables + the log prefix; workers
  replay the log into their own env (Obj.repr/Obj.obj handoff class, as V3) and fold their chunk.
- `-K 1|2|4` opt-in (default 1, argv `mean -K N FILE`).

Fidelity rules carried over (all measured against the Part 447-era binary):
1. Per-line drain at k=1 (threshold 1) reproduces the original `drain_gen` order exactly.
2. Dangling forward-reference pins against a still-Pending referent are SCHEDULED, and the driver
   runs a catch-up wave (queued ready work) before applying them — the serial baseline always
   checked a claimable referent before a later registration could pin its line. Same-line ties keep
   the earlier record (first-wins), exactly like the mutex-serialized V3 log.
3. `own_dep` edge (PART-449 addition): a duplicate OWN name depends on its first declarator, so
   the reject lands on the SECOND declaration at every K (the V3 scheduler only ordered such pairs
   through the serial claim queue).
4. Claim guard `line <= best_line`, faithful stop at `best_line <= lineno`, `Scan "scheduler
   stalled"` at n_reg+1 when EOF+quiescence leaves pendings stuck with no error — all verbatim.
5. Crash classes: OOM/Stack_overflow at the join still exit 3 with the same messages.
6. natlit assist: drive waves until the Nat ordinal resolves, or until no batch exists — a stuck
   Nat can no longer hang the run (the k=1 `Condition.wait` deadlock of the old scheduler is
   removed; Q8 FOR-case (e) precedent).

## K-ladder doctrine (lanes)

K>1 runs on scaled envelopes (2 GB x K default, 6 GB x K slow-ok; PLAN part 355 verdict-ladder
doctrine: each worker instance carries its own env replay). `-K` is opt-in; the default corpus
path (k=1) keeps the exact Part 447 lanes.

## Legs (fill in)

- build: GREEN (single pass; compiler warnings caught a log-growth data-loss bug pre-landing).
- micro-fixtures (own-name duplicate; dangling flush + unknown-constant): byte-identical verdict
  message AND line at k=1/2/4, vs Part 447-era mean AND bean (all rc=1, "duplicate declaration a
  (at line 5)" / "unknown constant b (at line 5)").
- reference sweep (`mean447_ref.exe` on this tree/lanes): **529 fixtures, 0 divergences**,
  19 pinned no-verdict timeouts (`captures`-bound; log `/tmp/opencode/p449/meansweep_ref.log`).
- stddiff ref-vs-new k=1 (first run, pre-fast-path binary): 525/529 byte-identical; 4 diffs
  (gf3-matrix-product, loop-unfolded-once-bad, magma-string-n4, magma-string-pair-n9) — all
  30 s-lane knife-edge: solo re-measure at 120 s ceiling: ref 2.50/9.75/14.24/14.56 s vs new
  2.71/10.90/15.24/15.66 s (+7–12%), identical verdicts AND stderr messages/lines; gf3 is the
  known 1.6 GB-class ulimit crash (rc=3, "out of memory (crash class, not a verdict)" both).
  Fast-path added (k=1 direct call, no Task.run) — wall unchanged (delta is allocation churn,
  not pool machinery); k=1 sweep re-run in progress with final binary.
- sweep k=1 (final binary, full log): **529 fixtures, 0 divergences** from pins; 19 no-verdict
  timeouts (same 19 as the reference sweep). Log `captures/meansweep_k1.log`.
- stddiff ref-vs-new k=1 (final binary): **528/529 byte-identical**, 1 diff =
  `perf/gf3-matrix-product` (crash-class OOM under the 2 GB ulimit): in the sweep the ref binary
  escaped as a raw `Fatal error: allocation failure during minor GC` while in the 120 s solo
  re-measure it printed the classified `mean: out of memory (crash class, not a verdict)` — the
  ref's crash-class surface on this fixture is run-dependent (where the heap wall is hit varies);
  the new binary was classified in both runs (the wave join's `Fun.protect`-adjacent guard keeps
  the catch on the OOM path). Both sides rc=3 envelope class; the new stderr is the CONFORMING
  crash-class message (exit 3, never a verdict). All 528 verdict fixtures line-exact.
- sweep k=2 (4 GB default lanes / 12 GB slow lanes): **529 fixtures, 1 divergence from pins** —
  `perf/gf3-matrix-product` want=timeout got=**accept** (wall 4.71 s, peak 3,509,332 kB): with a
  2-domain pool the work fits the scaled lane and mean delivers the verdict Lean delivers (official
  arena run: accept, 70 s wall — PLAN 6450/6738). An exactness IMPROVEMENT (k=1 crash-class
  no-verdict -> verdict matching the official measurement), not a regression; the pin stays at the
  default-lane measurement. Timeout set at k=2 ⊂ k=1 timeout set (no new timeouts).
- stddiff k1-vs-k2: **528/529 byte-identical**; the only diff is gf3 (crash message vs empty).
- sweep k=4 (8 GB lanes): 1 divergence — same gf3 row (accept 10.56 s, 3.52 GB); timeout set
  k4 == k2 (no new timeouts); stddiff vs k1: **528/529 byte-identical**.
- **Pool physics (the k=1 perf story — instrumented probes, temporary in-tree, reverted)**: parse
  time identical across binaries (0.02–1.13 s); the gap is check-side WALL. V3 ran its heavy work
  on a spawned domain beside an idle main (two GC participants); the k=1 EMPTY pool (0 domains)
  serializes GC work on one domain. Solo, 6 GB lane, P9d `space_overhead=25`:
  k=1 pool0: beta 13.05 / grind 44.9 (+21%/+4.5% vs ref on same tree: 10.47–10.84 / 42.94–42.97;
  Part 447 baselines 10.59 / 43.18). **Adopted: `setup_pool ~num_domains:(max 1 (k-1))`** — at
  k=1 one pool domain exists but NEVER runs a task and carries no product state: beta **10.37** /
  grind **42.74**, peaks 1,042/1,021 MB (identical to V3): beats ref and baselines. A
  `space_overhead=100` probe measured 8.59/36.5 (pool0) and 7.53/36.2 (pool1) — faster but peaks
  +25% and gf3's crash surface degrades to raw-fatal mode: REJECTED, P9d 25 stands. Threshold
  probe: k=1 thresh 1 vs 4096 measures the same (13.08 vs 13.04) — per-wave overhead is NOT a
  cost factor. gf3 knife-edge at the 2 GB lane, final binary: rc=3 classified 2/3 runs (2.43 s,
  1.58 GB), rc=134 SIGABRT 1/3 (5.86 s) — both >=3 crash class, sweep-bucketed timeout, pin holds.
- perf ladder (final binary, solo): grind k1 42.74 / k2 42.49 / k4 **32.98** (1.30x at K=4);
  beta k1 10.37 / k2 10.44 / k4 10.55 (serial dependency chain — flat by the part-355 doctrine);
  magma-string rows in-sweep 15.2/15.7 (k1) -> 14.0/14.3 (k2) -> 10.3/10.6 (k4), verdicts unchanged.
- gates chain (rc=0 each): runtest 65/65; corpcheck **all 529 pinned fixtures match**; ocamlopt;
  purity 54/105/131=**290** (308 -> 290: the Mutex/Condition/Domain.spawn/join sites are gone)
  + visibility leg `Domainslib. uses: mean=5 kernel+bean=0`; locgate GREEN **1998/2000**
  (mean tier 710 = backend 205 + mean 87 + scanner 320 + sched 98; `captures/loc449.txt`).
- FINAL-binary sweeps (pool1; pools k>=2 identical by construction): k=1 **529 fixtures, 0
  divergences** (gf3 got=timeout, classified crash, peak 1.58 GB — pin holds); k=2 **1 divergence**
  (gf3 accept 4.67 s / 3.51 GB — the recorded improvement); k=4 **1 divergence** (same row).
  stddiff trio: k1-vs-ref **528/529** byte-identical (only gf3: ref raw-Fatal vs new classified —
  conforming), k2-vs-k1 **528/529**, k4-vs-k1 **528/529**. Logs + comparator outputs in
  `captures/` (pool0-era runs preserved with a `_pool0` suffix).
- PURE_CONTRACT clause 4 rewritten (Pool shape, join as the only sync, k=1 direct-call fast path,
  idle-domain disclosure); Class C entry mean Shared -> mean Sched; Obj-relay note added.
  tcb.lock: domainslib **0.5.0 stays** (installed = pinned = the version measured here; the
  planned 0.5.2 bump is unnecessary — CI resolves the same pin).
