# Part 442 captures — raw measurement artifacts behind `trace442.md`

Every file is the captured stdout (`.out`) / stderr (`.err`) of one carrier launch. rc and wall
are quoted in `trace442.md`; stderr here contains the `/usr/bin/time -f 'wall=… peak=…'` line
plus whatever the binary printed. Adjudications use the pinned toolchain
(`elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export FILE`).

| group | what it is |
|---|---|
| `full_{cslib,mathlib,navier-stokes-euler}.err` | bean @ main `4c863bf1` on the three heavy exports: the original false-reject signatures (`argument type mismatch … fn=App/4 arg=Lam/0` at cslib 607 009 / mathlib 451 042 / nse 541 871 after the δ gate was applied in the scratch build) |
| `pre_*.err` | the same pre-fix build on the four controls (`perm442`, `perm442min`, `msproof3`, `msmin`): rc=1 — the controls demonstrably detect the bug |
| `gt_*.err` | pinned `leanchecker` on the controls (rc=0) |
| `ms_dbg4.err` | instrumented scratch build (`/tmp/opencode/bean_dbg442`): `SC442` args-shortcut and `DZ442` stuck-pair trail on the compact `Multiset.pmap._proof_3` control — the bean-only `@List α =?= @Quot (List α) (List.Perm α)` descent |
| `dbg_msmin_pi.err` | same build with `PI_ENTRY=1`: the 9 `PI442 close` events, all on proof spines (`@And.left{}` / `@And.intro` applications differing only in membership evidence) |
| `gt10_*.err` / `gt10_*.out` | pinned `leanchecker` on the ten fixtures the first gated corpcheck flagged (§4a/§4b): rc=0 on the five `tutorial/good` exports, on `perf/args-before-unfold-tree`, `perf/let-fold`, `perf/magma-string-n4`, `perf/magma-string-pair-n9`; rc=1 on `perf/loop-unfolded-once-bad` |
| `v1_*.err` | scratch build with the δ gate + tag classification and PI kept in the FALLBACK (the attribution control: verdicts correct, entry-PI cost avoided) |
| `cnt_*.err` | counter build (scratch, no behavior change): `CNT defeq=… pi=… hit=… miss=…` — e.g. `defeq=60134 pi=20003 hit=0 miss=20003` on `perf/args-before-unfold-tree`, 128 s spent on probes none of which could fire |
| `v5_*.err` | scratch build with the `infer_only` law (Lean `infer_app` else-arm): the cured walls |
| `heavy442_*.err` / `.out` | bean, final build, slow-ok envelope (6 GB / 600 s) on cslib / mathlib / navier-stokes-euler; `heavy442_nse8g.*` is the widened 8 GB / 900 s probe. Empty `.out` = no verdict line at all |
| `trunc442b_final.err` | bean, final build, on the first 607 012 cslib lines (contains `Multiset.pmap._proof_3`): rc=0 @35.98 s, peak 2 386 012 kB |
| `v4_*.err` | intermediate build (δ gate + entry PI, before the `infer_only` law) on the perf lanes |
| `gtvend_*.err` | pinned `leanchecker` re-run on the VENDORED control bytes after pinning (rc=0 both) |
| `attr_bean_pre442_*.err`, `attr_bean_v1_*.err`, `attr_final_*.err`, `attr_pre442_gr2.err` | the perf attribution differential on `perf/grind-ring-5` and `perf/beta-ladder`: pre-fix build / δ-gate-only build / final build / pre-fix repeat (variance), all at `RLIMIT_AS 6 000 000 kB` + `timeout -k 10 600` |
| `mean_trunc442b.err` / `.out` | `mean`, final build, on the first 607 012 cslib lines: rc=0 @73.30 s, peak 1 821 872 kB |
