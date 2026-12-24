# Part 451 — ByteArray/String literal probe census (measured 2026-12-24)

Toolchain: pinned `leanprover/lean4:v4.38.0-rc1` (githash 4b0b4e960f459d46bcc702df65fcda065cba602f);
bean/mean from `_build/default/{bean,mean}/…exe` on the Part-451 tree. Carrier law: all mutation
logic lives in `records/451/tools/mut451.ml` (exe); shell only launches binaries and records rc.

## A. Ground truth before implementation (bean baseline, all declined)

21 corpus rows (148-152, 153-156, 157-162, 164-169): official leanchecker rc measured at
`/tmp/opencode/p450/off_*.out` — 11 good rc=0, 10 bad rc=1 (165-169 = loader exceptions
`malformed byteArrayVal literal` / `expected a JSON string`, exit 1). bean baseline (P3.2.0-C):
all 21 declined ("unsupported expression key"). Captured: `/tmp/opencode/p450/batt_ba451.conf|log`.

## B. Mutant probes (fold-name shadow semantics)

`mut451.exe` mutants at `/tmp/opencode/p451/mutants/`; bean errs at `/tmp/opencode/p451/err_mut/`;
official outs at `/tmp/opencode/p451/off_mut_*.out`.

| Mutant | shape | official | bean | reading |
|---|---|---|---|---|
| m1_forgeSize148 | def body := λ_:ByteArray. natVal 999, ids NOT renumbered | rc=1 `Expr index 6807 out of order, expected 1235` | rc=1 same message | load-order law mirrored ✓ |
| m4_forgeMatch148 | def ByteArray.size := λ_:ByteArray. natVal 3 (matching claim; ids renumbered) | **rc=0 accepts** | rc=1 `non-canonical prelude` | blessed class (see D) |
| m2_axiomSize148 | ByteArray.size → axiom record (isUnsafe:false) | **rc=0 accepts** | rc=1 `non-canonical prelude` | blessed class |
| m3_axiomGet150 | ByteArray.getAsNat! → axiom | **rc=0 accepts** | rc=1 `non-canonical prelude` | blessed class |
| m5_thmize148 | ByteArray.size → thm record (non-Prop type) | rc=1 `type of theorem 'ByteArray.size' is not a proposition` | rc=1 `theorem outside Prop` | verdict-for-verdict match ✓ |
| m6_axiomNatAdd | Nat.add → axiom in nat-add-lie-consistent | rc=1 `unknown key (byte 416)` (fixture itself unparseable by the official loader — inconclusive) | rc=1 `non-canonical prelude` | no pin depends; mechanism identical to m2/m3 |

## C. Official whnf doctrine (4.38 sources, cached /tmp/opencode/p451/type_checker_438.cpp)

- `whnf_core` (whnf_core_cached App arm, :524-548): β/ι/let/proj only — **no delta**; a
  constant-headed application is returned unchanged.
- `whnf` loop (:749-760): `t1 = whnf_core(t)`; `if reduce_nat(t1) → FOLD decides`;
  `elif unfold_definition(t1) → δ`; else stuck.
- `is_delta` (:568-576): `info->has_value()` — def/opaque/thm unfold; **axioms are the only
  valueless heads** that survive to `reduce_nat`.
- `reduce_nat` (:703-738): pointer-equality name dispatch incl. `g_byte_array_size` (1 arg) and
  `g_byte_array_get_as_nat` (2 args); `reduce_byte_array_size` (:685), `reduce_byte_array_get_as_nat`
  (:691) — total: out-of-range index → `lit 0`.
Consequence: on a saturated literal spine the built-in fold decides **body-independently**; this is
the same doctrine bean's P-441v gate mirrors (bean folds a canonical head first, and REJECTS at the
fold site on a shadowed/contradicting declaration — the blessed class below).

## D. Blessed-class confirmation on ByteArray names

PLAN Part 443 (§E): official measures 20 accepts / 6 rejects across the 26 `bad-prelude/*`
mutants; bean REJECTS all 26 per the owner ruling (`prelude-canonicality-policy(P-441v;
owner-ruling-2026-12-22)`), and Part 443 records "a bean-accept/official-reject divergence is the
soundness side — not blessable". m2/m3/m4 reproduce exactly the blessed pattern (official accepts
fold-name shadow mutants; bean rejects via the fold-site gate) on the two NEW Part-451 fold names
`ByteArray.size` / `ByteArray.getAsNat!`. No gate change: the ruling already covers the class, and
the soundness-side fixture (`nat-add-lie-consistent`, official rc=1, bean reject) stays matched.

## E. Post-implementation corpus verdicts (bean, corpcheck run 1 on the Part-451 tree)

24 intended flips, zero collateral regressions (corpcheck: 24 failure(s), all on retagged rows):
11 good accept (148-152, 157-161, 164), 10 bad reject (153-156, 162, 165-169), 163 accept,
magma-string-n4 accept (~12 s), magma-string-pair-n9 timeout. Standalone pair-n9 long lane:
`759.18 s / 3,815,940 kB, rc=0` (bean now ACCEPTS, outside the 600 s slow-ok lane) → pinned
`timeout gap-perf(PART-451;official-rc0;bean-759s-3816MB-outside-600s-lane)` — precedent class
`magma-list-pair-n7/n21 gap-perf(P3.2.0-F)`. H rows: 163 accept rc=0 (1 s), magma-string-n4
accept rc=0 (12 s) — both close the Part-450 `defeq-literal-eval-gap`.
