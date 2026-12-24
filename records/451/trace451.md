# Part 451 trace — ByteArray literals (2026-12-24)

## Sequence
1. Ground truth FIRST: official verdicts measured on all 21 gap rows + 3 H rows with the pinned
   toolchain (`/home/psnively/.elan/bin/elan run leanprover/lean4:v4.38.0-rc1 leanchecker
   --from-export <fixture>`, rc recorded per row in `/tmp/opencode/p450/off_*.out`, copied to
   `captures/mut/`). bean baseline: 21 declines (`batt_ba451.conf|log`).
2. 4.38 kernel rules pulled from the pinned toolchain sources (local toolchain src tree + GitHub at
   githash 4b0b4e960f459d46bcc702df65fcda065cba602f) and cached under `/tmp/opencode/p451/`:
   whnf loop (no-δ whnf_core, fold before unfold), ByteArray fold arms (size/getAsNat!, total
   out-of-range 0), reduce_proj_core literal arms, byte_array_lit_data construction order, eta
   expansion for literals, `byteArrayVal` lowercase-hex loader law (`badByteArrayVal`), 3.2.0 record
   shapes (`axiom` needs isUnsafe; `opaque` has a value; `thm` requires Prop).
3. Implementation: BALit literal + hooks in both backends; `byteArrayVal` keys in both scanners
   (malformed -> `Bad` -> reject, matching official loader rc=1); kernel `proj_of_other` hook +
   literal-under-`SProj` arm in `step_head`; ByteArray arms in `nat_arity`/`nat_fold` (fold pre-δ);
   `ctor_form BALit = None` (literals expand via `eta_expand` to `ByteArray.mk (Proj …)`, mirroring
   4.38 `expand_eta_struct`, then the new seam reduces the Proj). `dune build` + `dune runtest` green.
4. Battery: 21 rows bean -> 11 accept / 10 reject, exactly the official matrix (batt_ba451b/c).
   H rows: 163 accept (1 s), magma-string-n4 accept (12 s), pair-n9 accept at 759.18 s / 3.82 GB
   (long lane, `pair_n9_long_lane.txt`) -> outside the 600 s slow-ok lane -> timeout pin.
5. Mutation probes via `records/451/tools/mut451.exe` (forge with full expr-id renumbering,
   axiomize, thmize): matrix in `census451.md`. Outcome: official ACCEPTS axiom/forged shadows of
   the fold names (body-independent fold — confirmed against `whnf_core`/`is_delta`/`reduce_nat`
   source law); bean rejects via the P-441v fold-site gate -> blessed class, owner-ruling 2026-12-22
   already covers it; NO gate change. Thm-shadow + load-order probes match official verdict-for-verdict.
   Re-probed on the final merged tree: identical verdicts (captures/mut/*.err re-copied).
5b. MEAN k2 RACE FOUND AND FIXED (mean_sweep_k2.log): the k2 ladder showed 2 divergences —
    perf/gf3-matrix-product (want=timeout got=accept 4.66 s peak 3,499,728 kB — the known envelope
    class; the Part-449 k2 ladder had exactly 1 divergence on this same row) and
    renovation/good/160_byteArrayDecide (want=accept got=reject, "argument type mismatch (at line
    12783)", deterministic at k2 x4 and k4 x4). Diagnosis (temporary DBG instrumentation, disclosed,
    since removed; diag_k1/k2_instrumented.log): the failing check ran on the MAIN instance in batch
    [12548,12783] while BitVec.ofNat (12749) and UInt8.ofNat (12757) were still Pending; k1 checks
    12783 after those decls publish and unfolds BitVec.decEq/toFin/ofNat in its own whnf — the
    ba_data chain (4.38 byte_array_lit_data: Array.mk/cons/UInt8.ofNat over the literal bytes)
    reaches those names TRANSITIVELY, but the injected names live in no record DAG, so the scheduler
    dependency graph never sees them. mean-reject where official accepts = the soundness side for
    mean — fixed, not blessable. Fix: mean_scanner ba_gate — the eager-gate law of the natlit gate
    applied at every strVal/byteArrayVal node: each chain name already declared gets sc.assist
    (drive to resolution before any check that can whnf the literal); a not-yet-declared name stays
    absent, and the wave-snapshot log prefix keeps the chain head stuck exactly like the official
    kernel before that prelude decl loads. Kernel delta 0; bean untouched (serial engine).
    Post-fix: 160 accepts at k1/k2/k4 (3x each; captures/fix160_k2_race.txt).
6. Pins retagged purely from measurements (24 rows). Corpcheck run 1 (pre-retag): 24 failures =
   exactly the intended flips, zero collateral. Run 2: DISCARDED — a concurrent `dune build` inflated
   slow rows (grind-ring-5 91.15 s vs 31.22 s clean); disclosed, kept as `*_CONTAMINATED_*` capture.
   Clean rerun on the final tree: **all 529 pinned fixtures match** (corpcheck451_clean529.log).
7. `dune runtest` on the final tree: GREEN (16 tests, 19.06 s). Bean corpcheck rerun after the DBG
   instrumentation removal: **all 529 pinned fixtures match** (corpcheck451_clean529_final.log; slow
   rows grind-ring-5/loop-unfolded-once-bad 6.73 s — clean-lane values). Mean ladder on the final
   binary: k1 **529 fixtures, 0 divergences** (mean_sweep_k1_final.log; MEANERR captures); k2
   **529, 1 divergence** — perf/gf3-matrix-product want=timeout got=accept 4.67 s peak 3,500,512 kB,
   the known envelope class identical to the Part-449 k2 ladder's single divergence
   (mean_sweep_k2_final.log). k4 **529, 1 divergence** (same gf3 row, 4.73 s peak 3,518,164 kB;
   mean_sweep_k4_final.log). stderr ladder stddiff.exe: k2-vs-k1 and k4-vs-k1 both **528 identical,
   1 diff** (gf3: k1 `Fatal error: allocation failure during minor GC` vs empty stderr in the
   parallel lane). 160 accepts inside both parallel sweeps (stddiff_k2_vs_k1.log, stddiff_k4_vs_k1.log).
8. locgate: kernel 1269/1550, bean tier 612/760, bean footprint 1881/2000, mean footprint
   **1999/2000** — 35 operand-order-preserving format merges (kernel level-algebra helpers,
   mean fold/literal blocks) offset the +31 mean-side ByteArray lines; ba_gate adds 3. Purity
   GREEN (rc=0; Domainslib mean=5, kernel+bean=0, audited occurrences 292). ocamlopt-side GREEN
   (bare ocamlopt -O2 bean build, 3,589,800 bytes, rc=0).

9. Landing: main = ce04a10fffeb (jj zposztlq) pushed from 61cf7db21d8d; CI 51651423591 GREEN
   (build-and-test 5.4.0, 17m12s; 2026-12-24T19:18:07Z→19:35:26Z) — runtest, corpcheck 529/529 on
   CI hardware, ocamlopt, locgate GREEN (captures/ci451_watch.log, captures/ci451_steps.log).
   Record change main = d395d0c7 (jj lxtvrnvu); fixup CI 51667951956 GREEN on d395d0c7
   (captures/ci451_fixup_watch.log).

## Carrier-law notes
- All fixture mutations live in OCaml (`mut451.exe`); batteries/sweeps only launch binaries and
  record rc/wall/peak. Official measurements: `elan run … leanchecker --from-export`, rc read
  without pipes.
- Lesson (disclosed): corpcheck run 2 was invalidated by running `dune build` concurrently —
  wall-inflation artifacts (4 slow-row timeouts). The final green gate is the clean rerun with no
  concurrent jobs.
