# Part 453 board-CI ledger (measured 2026-12-25)

Board CI run 51724309155 on PR #583 completed GREEN end-to-end (watch
`/tmp/opencode/p452/arena_ci_watch453b.log`, rc=0). Both checker jobs finished: bean job
159898779246, mean job 159898779298. Result artifacts (authoritative per-test ledger, 505 tests
each): `results-bean` 17829814554 (zip sha256 `3d0c8ff35fc7c93133b181bc7d8d95b480e687d8f63a725e51e02e2cefc4a68b`),
`results-mean` 17829578202 (zip sha256 `cbf0f92710ee1344eac468c740f2ce7e10b0b2ff80865ce219b8a80043d2d029`).
Board ran our pinned rev `857126a58631` (checker_commit_date 2026-12-25T04:04:46Z; checker_hash
bean `6bbe0ff67cd5212d`, mean `ef747460efc2f824` — both NEW binaries, no result reuse), K=1,
timeouts as declared.

## Tally (board verdict categories, straight from the artifacts)

| category | bean | mean | (Part-452 baseline) |
|---|---|---|---|
| correct accepted | 242 | 241 | 241 / 242 |
| correct rejected | 228 | 228 | 226 / 226 |
| either accepted | 2 | 2 | 2 / 2 |
| either rejected | 10 | 10 | 10 / 10 |
| error timeout (wall kill) | 23 | 24 | 23 / 23 |
| **incorrect** | **0** | **0** | 3 / 2 |

All three Part-452 incorrect rows are now scored correct on both checkers, with measured exit
codes matching the pinned ground truth:

1. `bad-prelude/nat-lor-sampled` — bean rejected (exit 1, 0.02 s) / mean rejected (exit 1, 0.03 s):
   fold-gate coverage of the six extended `reduce_nat` names (blessed class; pinned official
   measures accept, board outcome=reject).
2. `bugs/nested-in-prop-container` — bean rejected (exit 1, 0.02 s) / mean rejected (exit 1, 0.03 s):
   cluster-universe law for nested-elimination aux inductives (official rc=1).
3. `other/nat-pow-base-zero-one` — bean accepted (exit 0, 0.03 s) / mean accepted (exit 0, 0.06 s):
   `uint32_count` 2-limb window (official rc=0).

No new incorrect or error rows appear anywhere else in the 505-test ledgers (diff vs Part-452
ledgers: exactly the three rows above plus the mean timeout row below).

## mean timeout delta: `perf/magma-list-deep-n21` (borderline 70 s lane)

mean timed out on this row (board lane 70 s, wall 70.05 s, wall-kill exit −9). Board baseline
(Part-452 run, artifacts 17814068720/17814915841): mean 69.42 s accepted, bean 69.36 s accepted;
this run: bean 56.58 s accepted, mean 70.05 s killed. Board runner variance this run was large
(bean, same fixture, −18% wall), so the row is lane-borderline for mean either way; locally mean
measures 99.6 s and bean 60.7 s on this box (slow-ok lane pins). A/B measurement of Part-452
mean.exe (5,427,800 B) vs Part-453 mean.exe (5,439,680 B) on this fixture on this box, sequential runs:
old = 87.00 s / 80.75 s accept (exit 0); new = 79.63 s / 80.24 s accept (exit 0). The Part-453
kernel additions (cluster gate at nested-occurrence sites, per-fold-site ext-name test) cost
nothing measurable on this evaluation-heavy, few-inductive fixture; the board flip is
lane-borderline luck under this run's runner variance, not a regression. The earlier 99.6 s
mean-sweep figure was measured under sweep load (all lanes hot); idle-box figures are 80 s class.

Scoring impact: none — the board categorizes wall kills as `error timeout` (not incorrect), the
same class as the 23 already-declared heavy-perf honest-gap rows in both manifests. Disclosed in
the PR body ("heavy perf rows ... score as timeouts ... run and score as measured").
