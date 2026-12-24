# PURE_CONTRACT — the mutation contract of kernel / bean / mean

Owner ruling 2026-12-11 (PLAN.md "OWNER RULING"): auditability is by **invariant**. Mutation is
permitted only in the two shapes below, each stated at its sites; the purity ledger
(`purity_scan` output, every occurrence with file:line) is a **bounded audit**, not a zero wall.
Reader expectation: everything else in this codebase is pure — functions of their arguments over
immutable values.

## The four-line contract

1. **Pure semantics.** Every function returning a value is a pure function of its arguments.
   Scratch mutation exists only inside a single `let … in` body and never escapes it.
2. **Caches never decide truth.** Every memo/table hit is validated (physical `(==)`, or `equal`
   on the stored key) before its payload is returned. Deleting any cache line-for-line changes
   performance, never a verdict.
3. **Interning tables merge only structurally identical things.** Keys are exact structural views
   — hash shortcuts are banned for the bean arenas because merged ids are canonical labels.
4. **Concurrency lives only in the mean tier**, through the contracted-TCB Domainslib task pool only
   (PART-449): exactly one wave-dispatch site (`mean.ml dispatch`) whose `Task.run` async-dispatches
   worker chunks and joins them — the wave join is the only synchronization point (at k=1 the dispatch
   takes a direct-call fast path: no `Task.run`, no task ever runs on a pool domain). There is no `Mutex`,
   no `Condition`, and no raw `Domain.spawn` anywhere in the mean tier (counts: zero), and no scheduler
   state is ever shared with a worker task: what crosses domains is the read-only dispatch payload
   (frozen table snapshots + the published-declaration log prefix, over the same `Obj.repr`/`Obj.obj`
   handoff class as published decls) and each wave's functional result vector, merged by ordinal.
   The pool is `setup_pool ~num_domains:(max 1 (k-1))`: at k=1 it holds exactly one domain that NEVER
   executes a task — measured GC physics (Part 449 trace): the k=1 empty-pool variant runs single-domain
   and pays +4.5%/+21% wall on the heavy-check fixtures under the P9d `space_overhead=25` setting, while
   the one-idle-domain variant reproduces and slightly beats the Part 447-era baselines at identical
   peak memory. An idle domain carries no product state.
   kernel and bean are single-threaded (`Domain.` / `Mutex.` / `Condition.` / `Domainslib.` count there: zero).

## Sanctioned shapes (with census — verified by grep at the ruling date)

Principle (OWNER RULING 2026-12-11d): **constructors are not sins — invariants govern.** Using a
mutable type's constructor (`Hashtbl.create`, `ref` initialization, array literal) is sanctioned
by itself; a mutation site is auditable through its class invariant (A: caches-never-truth,
validated hits; C: mutation confined to construction, function pure), not by avoiding mutable
vocabulary. There is no mutation-zero wall on constructor use.

**Class A — validated caches.**
- kernel memos: 5 pure-`Map`-in-`ref` tables (`wmap/cmap/dmap/fmap`, `peel_p`, `infer_p`) driven by
  exactly TWO helpers, `pm_add` (whole-map swap at cap) and `pm_find` (`equal`-validated hit). No
  in-place entry surgery exists anywhere in the kernel.
- kernel Hashtbl machines (`Tbl`, `Memo`/`Intern` on `PtrKey`): bucket by address hash, validate
  hits physically. `Obj.magic` appears at exactly 3 sites, ALL hash-only, never in a comparison
  (standing rule). Safety depends on non-compacting GC: `gc_compact` is recorded in every diag row;
  measured 0 across all runs; compactions > 0 re-opens this design.
- bean arenas: 11 intern tables, exactly ONE mutation function (`hc` — one find, one add, cap
  clear at `arena_cap`); era-bool keys split scanner-born from kernel-born worlds.

**Class C — confined construction.**
- bean `Nat`: decimal limbs base 10^9; every ref in the module is a carry/borrow/loop counter
  declared inside its own op (`let c = ref 0 in for …`); each op builds a fresh `Array.init` buffer
  and returns it normalized. The functions are pure; the interior is scratch — the textbook bignum
  loop, exactly as in a compiler term project.
- mean `Sched` (mean_sched.ml): growable parallel arrays + counters for the DAG scheduler and the
  ordered log; **main-domain-only access** — workers never touch scheduler state, and the wave join
  is the happens-before edge. mean worker-env pair (`wenv`/`wdrained`, one pair per backend
  instantiation): mutated only by the chunk currently executing that instance — by construction one
  domain per wave (chunks are contiguous, instance-per-chunk).

**Not covered (pending conversion).** Class B — the 5 dynamic-wind refs in kernel.ml
(`delta_on`, `ambient_ctx`, `pi_open`, `rec_depth`/`pi_depth`): ambient state threaded via
`save → Fun.protect → restore`. These are the ONLY mutation a reader should not expect from an
ordinary interpreter; queued for explicit value-threading (gated on kernel LOC headroom, PLAN).

## Enforcement

- `purity_scan` at every landing + CI enumerates all occurrences; landing describes must carry a
  ledger-delta classification (reviewed, not automated).
- Wrong verdicts — the only way a broken invariant could hide — are caught by three independent
  nets: 227 exit-code-pinned fixtures with bean↔mean differential; the crowbar fuzz campaign
  re-run at every kernel change; and `with_delta`/`delta_on`, which turns the biggest machine
  family off entirely so verdicts re-derive uncached.
- Policy (owner ruling 2026-12-12a/b, PLAN 347): the only acceptable failures are resource constraints
  (memory or time) — OOM and stack exhaustion are resource classes, reported as exit 3, never verdicts;
  no built-in constant may decline a file; nothing that leanchecker accepts may be declined or abstained
  on. bean is expected to hit resource constraints far sooner than mean; mean should ~never, and "give
  it more memory" is always the answer. A wrong verdict never is.

## Where to slow down while reading

1. `PtrKey` hashing (`Obj.magic (Obj.repr e)`): addresses are hashed, never compared; hits pass
   physical `(==)`; GC compaction would break this and is monitored.
2. Arena `scan_stamp` era bit and the `arena_cap` clear: identity labels are canonical per era;
  measured verdict-neutral across all pins and fuzz runs.
3. `with_delta` / `in_ctx`: they look global; the `Fun.protect` brackets make them lexical.
4. Wave handoff `Obj.repr`/`Obj.obj` (`mean_scanner`: snapshot + `glevel`/`gexpr` + log items): the four
   backend instantiations are **nominally** distinct types, so structurally identical hc-built fragment
   arrays cross instances through this cast — the same proven class as the published-decl log handoff;
   transport only, never compared (the standing "may transport/hash, never compare" rule holds).
