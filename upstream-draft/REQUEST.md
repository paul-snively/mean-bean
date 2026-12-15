# P9e REQUEST — owner decision sheet (drafted 2026-12-14 at `5b2751cdd6ff`)

All rows below are exit-code measurements at the landed head `5b2751cdd6ffa25113fbc4d1b938cbaea9daaa26`
(CI 49274098373 GREEN; five-leg gate green: runtest, corpora 227/227, bare ocamlopt 3,483,128 B,
locgate 537/938/1475/1617 code-only; gap tags 0). Nothing in this file has been published or landed
beyond main; the submission HOLD (part 291) stands until you answer Q1.

## OPEN DECISIONS 2026-12-15 09:3xZ (newest first — parts 424/425/426; the 2026-12-14 answers below stand)

P9e finished re-measuring the grh battery at the landed cure head `5943ac4d7540`. Two verdict-direction
changes were found and **measured-attributed to the cure landing itself** (same-session bisection; the M3d-era
control rebuild reproduces its 2026-12-12 record within 0.05 % peak, so this is not host drift):

- **bean** on grh `compact_slice632966` @4 GB: pre-cure builds **accept** (119–124 s, 3.12–3.19 GB); landed is
  **134** (367–422 s, 3.72 GB, **+527 MB**). Peak scales with the cap (134 @4 GB, 134 @4.5 GB, 124 @5 GB
  without OOM); no tested envelope yet accepts at the landed head.
- **mean** on the same slice @4 GB: pre-cure builds **accept** (445–462 s, 1.71 GB); landed is **124** — no
  verdict even at the sanctioned 900 s wall (three independent legs, peaks 1.86–2.07 GB agree ≤ 0.1 %).

Both are resource boundaries (124/134-class), **never wrong verdicts**; no pinned fixture changed (227 hold;
gate + CI green). Sutherland proved **scale-driven** (150k prefix accepts both checkers < 7 s / < 0.42 GB;
600k wall-fails at 900 s). Mean's 900k-line peaks are now 1.61–2.24 GB (was 2.84–3.62) — the P5 memory goal
met, paid in wall. Full tables: PLAN parts 424–426; ledgers `/tmp/opencode/p9e/rows{,2,3,4,5}.tsv`.

**Your three admissible answers (I am taking none):**
1. **Restate and ship** — disclose the new physics (cure-attributed) in both drafts' grh paragraphs; no perf work.
2. **Reprice the cure** — the flip is now attributed to `5943ac4d7540`, so any reshaping (e.g. narrower
   source-expr return, memo changes) is a deliberate semantic choice on the P9f soundness win — owner-only.
3. **Re-envelope with an explicit cap** — unproven: bean spends whatever cap it is given. To test bean's
   acceptability at a bigger lane, `touch /tmp/opencode/p9e/RUN_BATTERY6` and I run the prepared 6 GB / 1800 s
   probe uncontended. (≥9 GB rehearsal legs stay SKIPPED per your 2026-12-14 ruling.)

**Submission posture:** both manifests re-pinned to `5943ac4d7540`, staged locally (`/tmp/opencode/arena_upstream`
branch `add-bean-mean-ocaml`, blobs byte-identical to `upstream-draft/checkers/*.yaml`), on your standing
**"Not yet — hold"** (2026-12-15 01:0xZ). The two grh paragraphs are frozen STOP-AND-ASK subjects until you pick
1/2/3. Remaining DONE clauses: your ruling → grh paragraphs updated + YAMLs re-validated → your PR review
(submit or decline) → DONE + delete automation `aut_24bfc072e001UGlrQ7iYMyIOiN`.

## ANSWERS RECORDED 2026-12-14 18:0xZ (owner, live answers — these now govern)

**Status 19:5xZ: the cure has LANDED** — `main` = `5943ac4d75402e666891f78cae2ad02e4fa798a0` (was
`5b2751cdd6ff`), five-leg gate green locally (runtest 0 · corpora 0 "all 227 pinned fixtures match" · bare
ocamlopt 0, binary 3,487,400 B · locgate 0: kernel 939 / bean tier 537 / k+b 1476 / k+m 1618 code-only), and the
crowbar campaign at the honest 10 M/family depth is **rc=0, 10/10 PASS with `whnf-idempotent` included**. CI on
the pushed head is running (run `49423912719`); the `rev:` re-pin of both drafts and the PR opening wait for that
to come back green.

- **Q1 / cure path (part 421): ruled (D2) + (C).** Land the sound kernel variant (thread `(src, carried)`; a
  stuck spine with no foreign eliminations is returned as the source expr, no re-interning) and disclose the
  representation-identity churn in the manifests. (A′), (B) and naive (D) are **not** taken. Publication:
  **submit after the cure lands** — land through the gate + CI, re-pin the `rev:` blocks to the new head, then
  open the PRs for your review.
- **Q2 / P9d M4b (part 420): ruled (A) — close at the measured physics** (~2.47 GB held flat on
  `readable_slice904402`); no lazy-assembly restructure, no bar renegotiation.
- **Q3: all three items confirmed** — deep-n21 closed by measurement, the ≥ 9 GB P5 rehearsal legs stay honestly
  SKIPPED on this host, and pair-n21 / deep-n36 stay beyond-harness. No further re-measurement of those.

## Q1 — Publication ask (STOP-AND-ASK per part 291 + loop rules)
The 2026-12-10 decline was gated on "purity conversions land first". They have: P-1..P-6 landed, the
mutation ledger is now report-mode auditable (`scripts/purity-check.sh`; kernel 40 / bean 97 / mean 141,
total 278; `Obj.magic` kernel 3 hashing-only; `Obj.obj` mean 1). Both checker YAMLs are refreshed and
rev-pinned to `5b2751cdd6ff`, incl. the divergence-#3 closure narrative. **2026-12-14 addendum:** the
crowbar 10 M/family campaign at this head found a `whnf-idempotent` counterexample, now diagnosed (Q3 item 3)
— submission is gated on your **cure-path ruling** (part 421 addendum: A′/B/C/D).
**Question:** authorize submission of `checkers/bean.yaml` + `checkers/mean.yaml` to lean-kernel-arena
(as a PR), or hold for a stricter purity bar (e.g. PURITY_STRICT=1 zero wall)?

## Q2 — P9d M4b mechanism fork (STOP-AND-ASK, PLAN part 420)
Census evidence (parts 418-420 + /tmp/opencode/m4b/notes.md): the `Exprs` dense table pins every parsed
fragment (87.7% of 823,982 slots never read on the 904402 class); back-references span up to 114,946
export lines; bar fixture `readable_slice904402` holds 2.47-2.49 GB flat from ~720 s to the end (peak
held by table pinning; K=1 drain puts any post-parse release exactly at the peak). The owner-authorized
"paired last-use `Exprs`+`env` blanking" (M4b) cannot soundly reach the peak.
**Question (pick one):** (A) close P9d accepting the o=25 physics (~2.47 GB) and retire the ≤ 2 GB slice
bar; (B) authorize a lazy-assembly restructure (table stores raw fragments; trees materialize on demand
— root-cause attack, P9b-class campaign); (C) renegotiate the bar. Scratch + census instruments staged
for any answer.

## Q3 — Closure confirmations (no action taken; confirm or redirect)
1. **deep-n21 closed by measurement**: `good/perf/magma-list-deep-n21` accept 56.59 s / 1,153,900 kB in
   the slow-ok lane at this head — the bean-arith carve-out needs no dedicated increment.
2. **Slow-lane pins re-measured at this head** (land gate): fueled-chain 156.00 s / 2.77 GB, grind-ring-5
   24.26 s / 1.17 GB, pair-n7 76.66 s / 1.79 GB — all accept in lane; pair-n21 600.12 s / 2.98 GB and
   deep-n36 600.09 s / 1.98 GB remain honest timeouts (beyond-harness per your 2026-11-30 ruling (b)).
3. **P5 torture state**: crowbar sanity pass RAN at this head (5k repeats, 10/10 PASS, findings 0); the
   canonical 10 M/family campaign RAN (2026-12-14 09:23): **9/10 families PASS but `whnf-idempotent` FAILED**
   — deterministic counterexample `(let Nat.zero/0 (Nat.succ/0 Nat.succ/0))`, reproduced identically on a
   second run. **P9f is now diagnosed, not in flight**: the churn is bean's intern-table **cap clear**
   (`arena_cap = 1_000_000`, bean_backend:177/207) meeting kernel whnf's **stuck-spine rebuild**
   (`rebuild head elims`, kernel:440 + 9 stuck sites) — after a clear the re-interned spine is a fresh node,
   and bean's `expr_eq` is node-id identity. Mechanism predates `ae27ea119fe8` (the cap clear is `388f7cc`),
   so it is not caused by the P9b/P9c work; it is invisible below 1 M interned nodes, which is why every
   earlier campaign looked green. Verdicts unaffected (`defeq` true on the pair; 227 pins, 10 M defeq
   families, grh cones, CI all green). The **cure path is your call** (part 421 addendum: A′ arena policy /
   B restate the fuzz property semantically / C disclose as churn / D no-rebuild-when-stuck — candidate D is
   built in scratch, nothing landed). THIS IS
   undisclosed-in-public territory: **Q1 submission should not proceed until you pick a path** (fix lands +
   re-run 10/10, or the limitation gets disclosed in the drafts). Sutherland control recorded (4.71 GB /
   4,206 s; leanchecker OOM-panics on the full export). The >=9 GB rehearsal legs stay honestly SKIPPED
   while `strata-host` holds ~51 GB. Confirm P5 is DONE on this evidence or name the missing legs.

## Q1a — P9f cure options: the measured economics (all rows exit-code backed; nothing landed)

Mechanism in one line: bean interns every node it builds and **recycles each intern table at 1,000,000
entries** (`bean_backend.ml`:177 `arena_cap`, :207 `Hashtbl.clear`); bean's `expr_eq` is **node-id identity**
(:219); kernel whnf **rebuilds a stuck spine** (`rebuild head elims`, `kernel.ml`:440 + 9 stuck sites). After a
recycle the re-interned spine is a fresh node, so whnf is not a physical fixpoint. The probe at the landed head
flips exactly at the cap: `fill < 1,000,000` all stable, `fill ≥ 1,000,000` → `eq a c=false`,
**`eq (whnf a) a=false`**, with `defeq a c=true` throughout (369–650 MB, all exit 0).

Live relevance measured with an ARENA counter (`stamp` = interned nodes, `clears` = recycles) on real legs:
app-lam 46,333/0 · init-prelude 581,852/0 · loop-unfolded-once 777,057/0 · **grind-ring-5 4,612,532/3** ·
**magma-list-deep-n21 5,248,329/4** · proj-app-lazy-delta 12,112/0 — so the heaviest in-repo legs already
recycle several times, and all 227 verdicts are correct anyway. The kernel never calls `expr_eq` (only its
signature + the two definitions exist in bean/mean/kernel), which is why.

| Option | Change | Measured | Cost / risk |
|---|---|---|---|
| **(A′)** | bean: `arena_cap` 1 M → 10 M (one line) | identity preserved at every probe fill; **five-leg gate green on a clean 227-fixture copy** (runtest 0 · corpora 0 "all 227 pinned fixtures match" · ocamlopt 0 · loc 0: 938/1475/1617 unchanged) → **no verdict changes anywhere**; serialized legs: grind-ring-5 28.02 s / 1.429 GB, deep-n21 69.15 s / 1.430 GB, fueled-chain 171.20 s / 3.350 GB; **crowbar 10 M/family rc=0, 10/10 PASS** incl. `whnf-idempotent` | memory: ≈ 0.3–0.4 kB per retained node. fueled-chain headroom 1.23 GB → **0.65 GB**; in the sweep envelope (slow-ok 6 GB) `pair-n7` peaks **3.98 GB**, `magma-list-pair-n21` **5.72 GB** and `magma-list-deep-n36` **5.74 GB** (1.76 / 3.01 / 2.04 GB in the matching uncontended pristine sweep) — (A′) eats almost the whole 6 GB lane on the largest streams |
| **(B)** | tests: `whnf-idempotent` asserted as `is_def_eq w1 w2` (physical churn counted, not asserted away) | **10 M/family rc=0, 10/10 PASS** | honesty riders: `kernel_tests2` also asserts physical whnf idempotence (209/221/224/254/362/524) and is green only because suites stay under the cap; crowbar forks per test so an in-process churn counter is not an aggregate |
| **(C)** | no code change; disclose as a limitation | — | drafts carry the factual row already; ready paragraph: *"Representation identity is not a maintained invariant: bean recycles its intern tables at 1,000,000 entries, after which a structurally identical expression interns to a different node. Judgment paths are content-based and unaffected — at 10,000,000 runs per family the `whnf-idempotent` fuzz family finds such a case while every defeq family, the 227-fixture corpus and CI are green (PLAN part 421)."* |
| **(D)** naive | kernel: return the source expr at the 9 stuck sites | **REFUTED**: suite `reduction_laws defeq-cong-app` FAIL, good fixture `proj-app-lazy-delta` accept→reject, 2 crowbar families fail at 10 M | dropped *carried* eliminations (`step_head env e elims` carries foreign elims) — the landed rebuild is load-bearing |
| **(D2)** sound kernel variant | thread `(src, carried)`; `let stuck src carried head elims = if carried = [] then src else rebuild head elims` | **gate-green**: runtest 0 · **corpora 0, all 227 pins match** · ocamlopt 0 · loc 0 (kernel 939, +1 line; k+b 1476; k+m 1618) · **crowbar 10 M/family rc=0, 10/10 PASS** incl. `whnf-idempotent` | **cheap**: in the serialized, interleaved, core-pinned comparison D2 is at or under pristine on grind-ring-5 (25.63 vs 26.04 s) and deep-n21 (60.48 vs 60.97 s), and +4.6 % (161.97 vs 154.80 s, 6 GB cap) to +18 % (187.55 vs 159.01 s, 4 GB cap) on fueled-chain, at unchanged RSS. An earlier "+77 % grind tax" row is **retracted** as a contention artifact. Identity churn in general remains (`eq a c = false` post-clear) |
| **(D3)** diagnostic (memo self-entries) | D2 + let the whnf memos store self-entries (`pm_add` even when `r == e`) | **refuted**: **crowbar 10 M/family rc=1, `whnf-idempotent` FAILS** (9/10; counterexample `((Nat.id/0 (post/0 post/0)) Ax/0)`), and it buys nothing: grind-ring-5 26.44 s (pristine 26.04), deep-n21 59.62 s (61.05), fueled-chain **173.40 s / 3,491,572 kB** vs pristine 158.44 s / 2,806,080 kB | the memo self-entries cost ~0.67 GB and time on the memory-heavy leg, and they restore the churn: a memo that stores `e -> e` can later answer a *content-equal* key with a **different** physical node. So D2's refusal to memoize a stuck whnf is load-bearing for its idempotence — and it costs no time |

Sequencing note (your call — it is a semantic/budget trade-off), **corrected after a clean re-measurement**:
**(A′)** and **(D2)** are both green on both nets (10/10 crowbar families at 10 M/family *and* the full five-leg
gate). **(D2)** is the cheap one — +1 kernel line, no measurable grind or deep-n21 cost, a fueled-chain delta
between +4.6 % and +41 % depending on the run (RSS unchanged), and it does *not* restore identity in general,
only whnf-idempotence at the stuck sites. **(A′)** does restore node identity outright but is the expensive one:
it lifts the peak of `magma-list-pair-n21` to 5,721 MB and `magma-list-deep-n36` to 5,736 MB against the 6,000 MB
slow-ok cap — i.e. it consumes nearly the whole lane envelope on the biggest streams, and those two legs are
already beyond-harness for leanchecker. **(B)+(C)** remain free, honest and verdict-neutral but leave the
physical invariant false. **(D3)** is refuted and shows D2's refusal to memoize a stuck whnf is what its
idempotence rests on. (A′)+(B)+(C) are mutually compatible and compatible with any later kernel decision.

## Q4 — At DONE
Loop automation to delete: `aut_24bfc072e001UGlrQ7iYMyIOiN`. Transient check-backs (`aut_2742ab382001…`,
`aut_274864ea0001…`, `aut_274e281fa001…`) self-terminate after firing.
