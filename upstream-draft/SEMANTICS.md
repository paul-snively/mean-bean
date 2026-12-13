# Semantics & trust model — DRAFT section for the upstream drafts (NOT PUBLISHED)

> Status: drafted 2026-12-13 following the owner's "Lean has no spec" discussion (PLAN part 390–391
> timeframe). This is a candidate standalone section for `README.md` and the two checker YAMLs at the
> P9e refresh. The publication HOLD stands: it is submitted only if and when the owner signs off.
> Every number below is measured at the landed head and re-derivable from `tests/corpora/expected.tsv`
> and `scripts/corpora-check.sh`; none is asserted from documentation.

## 1. What "Lean's semantics" means here, stated plainly

There is **no written, complete, normative specification of Lean 4**. The intended theory (CIC with
inductive families, structure eta, restricted K, quotients) is described informally in de Moura's
writings, but it is silent about everything an importer must decide: defeq's *algorithm* (delta/iota
scheduling, whnf literal conventions such as `0^0 = 1` or `x/0 = x`, level normalization), the export
encoding, and every tolerance threshold of the importer. The operative semantics of a Lean release are
the reference implementation — a pinned C++ kernel plus the `lean4export` stream format.

So this project does not claim conformance to a spec that does not exist. It claims conformance to a
**named, pinned reference**, and defines correctness behaviorally:

* **Reference identity.** Lean toolchain **4.36.0**, specifically its `leanchecker`, invoked as
  `leanchecker --from-export <file>` under the recorded envelope (`ulimit -v 4000000`). Stream format:
  **lean4export 3.1.0** — the one genuinely written piece of the interface.
* **Conformance, operationally.** A fixture is *good* iff `leanchecker` exits 0 on it — a stipulated
  definition, stated as such, not a metaphysical claim. `bean`/`mean` are conformant on the corpus iff
  their exit codes match the reference's class (accept / reject / no-verdict) fixture by fixture, at
  the pinned corpus of 227 fixtures.
* **What is not claimed.** No formal verification against Lean's metatheory, and no claim in the
  LeanInLean/Lean4Lean direction: those formalize the *idealized calculus*, not the binary — as a
  matter of logic, no such certification of an implementation by a model is possible from outside it.
  Everything asserted here is a measured exit code against the pinned artifact.

## 2. The invariant, and the graded failure mode

The asymmetry is deliberate and absolute:

* **Never accept what the reference rejects.** Accepting a file the reference rejects manufactures
  false theorems; this direction is a hard gate on every increment (the zero-flip sweep law: a
  reject→accept flip is the forbidden outcome).
* **Over-strictness is disclosed, not hidden.** A decline or timeout is a resource/scope statement,
  never a verdict inversion. Every abstention is a pinned, honest exit-class row in the ledger, with
  the reference's own behavior recorded alongside.

The divergence ledger is the disclosure instrument: **divergence #1** (era confusion in the raw
producer) and **divergence #2** (the F2 telescope-era defect) were found by differential testing and
cured by landed increments; **divergence #3** (`Fintype.subsingleton`: bean 1 / mean 1 / reference 0
on a minimal export cone) is **open**, reproduced at the landed head, with the cure in progress. A
project that reports its open divergences with reproduction cones is reporting real information about
the reference's unspoken semantics — that is the discovery machine working, not a caveat to bury.

## 3. Where the checkers are *stronger than the reference*, and why that is not a bug

Differential testing found exports on which `leanchecker` **tolerates** kernel-illegal recursor
metadata (a forged motive arity) while both `bean` and `mean` **reject** it, because they re-derive
the recursor's typing from the declaration's own fields and the inconsistency becomes visible. The
reference's tolerance is a property of its implementation, not of the theory. Our divergence there is
disclosed as a *strictness* divergence (sound direction preserved: we never accept more), and graded
like every other ledger entry.

## 4. bean and mean as specifications

Because the reference's kernel semantics are unwritten, a second implementation is itself a
specification artifact: `bean` (a Stdlib-only OCaml checker) and `mean` state, readably and
contestably, what checking a lean4export 3.1.0 file *means* — with each implementation quirk of the
reference either matched or explicitly flagged in code comments traceable to measurements. Independent
re-implementations play this role across ecosystems (e.g. `verit`, an independent re-implementation of
Coq's kernel checker; compiler conformance programs adjudicate C/C++ and floating-point semantics the
same differential way). The lean-kernel arena exists precisely because second checkers make the
reference's unspoken semantics findable — this submission is written to be *used* that way: every
claim carries its measurement, every abstention carries its exit code.

## 5. Relation to con-leche (the ecosystem's other answer to the same problem)

[`leanprover/con-leche`](https://github.com/leanprover/con-leche) (J. Breitner, Lean FRO; toolchain
**4.36.0** — the same pinned version as this project's reference) also re-implements the checker from
scratch, in Lean and over its own term representation, deliberately bypassing `Lean.Expr` and the
unverified C++ routines. Its trust route is the opposite horn of the same dilemma: a *model-based
consistency proof* (accepted declarations denote sets in an assumed set theory; no `False` theorem is
accepted), plus its own concessions — a uniform positivity-based treatment of inductives (no
nested-to-mutual reduction), an `And` k-rule hack for pre-opaque-bodies proofs, a certification tax of
extra `infer`/`defeq` calls its proof requires, and by its own admission a `.olean` parser it "cannot
prove matches how Lean interprets its data structures, only test."

So the ecosystem now demonstrates two distinct trust strategies for the same absent spec:

* **Model certification** (con-leche, lean4lean/Carneiro): prove your checker sound relative to a
  semantic model you assume. What is certified is the checker's own acceptance relative to that model —
  not conformance to the reference binary.
* **Behavioral conformance** (bean, mean): match a named, pinned implementation's verdicts fixture by
  fixture, with the never-accept direction absolute and every divergence disclosed with a reproduction.

These are complements, not rivals: a model-certified checker is not an oracle about what the official
kernel does (con-leche's inductive handling and Pi interpretation openly differ from it), and
conformance checkers make the reference's unwritten behavior findable — which is how con-leche's and
our divergences alike become information. This project's ledger (§2) is written so that *its own*
disagreements with the reference are auditable by anyone, including by con-leche: divergence #3
(`Fintype.subsingleton`; bean/mean reject, leanchecker 4.36.0 accepts) is published with a minimal
export cone, so any third checker — con-leche included — can adjudicate independently.

## 6. Two poles of verified Lean (owner's framing, 2026-12-13)

The ecosystem now grounds Lean in **at least two ways**, and this project intends bean+mean to be
definitive at the second pole:

* **The model pole** — con-leche (and lean4lean/Carneiro before it): a checker proven *consistent
  relative to 20th-century mathematical logic and beyond* — accepted declarations denote sets in an
  assumed set theory (ZF + a chain of Grothendieck universes; bridged to ω-many inaccessible
  cardinals). What is certified: the checker's soundness relative to a semantic model.
* **The de Bruijn pole** — bean and mean: proofs are emitted as portable export objects and checked
  by a **small, independent, line-by-line auditable checker**, in the sense of de Bruijn's criterion
  for proof systems (the checking machine must be small and transparent enough that humans can audit
  every decision, independently of the machine that produced the proof). The LOC walls (kernel
  ≤ 1,550; bean tier ≤ 760; footprints ≤ 2,000), the Stdlib-only bare-ocamlopt build, the purity
  ledger, and the exit-code-only measurement discipline are not housekeeping: they *are* the
  auditability budget. What is certified here is not a relative-consistency theorem but **definitive
  auditability**: every verdict is a small OCaml decision traceable to a line, every abstention an
  exit code, every divergence a published reproduction cone.

Together the poles change what "rejecting a Lean proof" means: to reject a proof is to reject *all
of* — 20th-century mathematical logic and beyond (the model pole), the Calculus of Inductive
Constructions, and Lean's logic insofar as it is formalized by con-leche and implemented by
bean+mean. No single checker closes the question; two independent groundings, a model proof and an
auditable re-derivation, is what "grounded" now actually looks like for Lean.


