# Part 452 board-CI ledger addendum (measured 2026-12-25)

Board CI run 51690134760 on PR #583 completed GREEN end-to-end (watch
`/tmp/opencode/p452/arena_ci_watch.log`, rc=0). Both checker jobs finished: bean job
159786879547, mean job 159786879554. Result artifacts (authoritative per-test ledger, 505 tests each):
`results-bean.zip` artifact 17814068720 (sha256 `4386db6ea542341bd44205c2b9035fcf2eeaf59fb0a9ba4dbdb6d4add7ec76b8`),
`results-mean.zip` artifact 17814915841. Board ran our pinned rev `23f8f4877a67` (checker_commit_date
2026-12-24T21:31:56Z), K=1, timeout as declared.

## Tally (board verdict categories, straight from the artifacts)

| category | bean | mean |
|---|---|---|
| correct accepted | 241 | 242 |
| correct rejected | 226 | 226 |
| either accepted | 2 | 2 |
| either rejected | 10 | 10 |
| error timeout (600 s wall kill) | 23 | 23 |
| **incorrect** | **3** | **2** |

The 23 timeout rows are the heavy perf class (grind/init/magma families) — exactly the honest-gap
ledger declared in both manifests ("run and score as measured").

## Incorrect rows (all three confirmed by local three-way legs at the pinned rev)

1. `bad-prelude/nat-lor-sampled` — bean accepted / mean accepted; board expects reject.
   Local leg: official 0, bean 0, mean 0. Policy side: bean/mean match the official MEASURED verdict;
   P-441v gate coverage gap on the extended fold names (see `newtests452_survey.md`). Part 453 fix
   (b): fold-table canonicality coverage → blessed reject.
2. `bugs/nested-in-prop-container` — bean accepted / mean accepted; board expects reject.
   Local leg: official 1 (cluster-universe law at `T`), bean 0, mean 0. SOUNDNESS side — unblessable.
   Part 453 fix (a): mirror `check_inductive_types` cluster-universe law for nested aux inductives.
3. `other/nat-pow-base-zero-one` — **bean rejected (exit 1); mean accepted**; board expects accept.
   NOT in the 8-fixture git-tree survey — the board GENERATES it (yaml `leanfile:` + export-decls;
   fixture extracted from board `test-tarball` artifact 17811016951, `good/other/…ndjson`, sha256
   `4986ef10f86824f2a2834e41c0240830e68c8b6efc7c1d94d663f9de28fed48a`). Local leg: official 0, bean 1,
   mean 0. Root cause (bean_backend.ml:300): bean's `uint32_count` recognizes only 1-limb counts, but
   bean's base-10^9 limb encoding stores every count in [10^9, 2^32−1] — including the test's
   2^32−1 — in 2 limbs, so bean count-rejects a literal Lean (GMP 64-bit limbs) accepts. mean's
   zarith path checks the value correctly. False-reject side. Part 453 fix (c): 2-limb
   uint32_count (and the shared `Nat.shiftLeft` count arm inherits the fix; size checks unchanged —
   for k in the widened range, the size law still decides as Lean's does).

## Manifest-rev note

`checker_hash` in the artifacts keys to the pinned manifest rev; board re-runs on any `rev:` update.
Part 453 will re-pin both manifests' `rev:` and push a `re-register-bean-mean` branch update to #583
(submission-execution scope, owner "go" already on file) before maintainer merge.
