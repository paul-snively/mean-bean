# mean-bean

**Bean and Mean: the Ballmer's Peak Lean Verifiers.**

*Two Lean 4 proof verifiers sharing one kernel, each inside a 1,500-line
audit promise — small judges a slightly buzzed CS freshman can read end to
end.*

![CI](https://github.com/paul-snively/mean-bean/actions/workflows/ci.yml/badge.svg)
![audit line](https://img.shields.io/badge/audit_line-1500_LOC_per_verifier-informational)
![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)

`bean` and `mean` are independent Lean 4 kernel verifiers built on the *same*
type-checking core, `Kernel.Make`, an OCaml functor implementing Lean's
calculus of constructions — universe polymorphism, inductives with strict
positivity, recursors, primitive projections, structure η, quotients, proof
irrelevance — **with nothing trusted from the export**: every axiom,
definition, theorem, quotient, inductive, constructor, and recursor in a
`lean4export` NDJSON stream is verified from first principles (recursor and
`Quot.*` types are synthesized and checked, not believed).

## The de Bruijn criterion — the entire point

Why should anyone believe a machine-verified proof? The oldest answer in
computer mathematics: because the machine's judge is *small*, and you can
read it. Nicola Govert de Bruijn built that judge (Automath, 1967) and
Henk Barendregt named the principle after him: a proof assistant meets the
[de Bruijn criterion](https://en.wikipedia.org/wiki/De_Bruijn_criterion)
when its proofs can be checked **independently, by a small program that a
skeptical reader could write or inspect themselves** — a program that "can
be inspected in the usual way by a mathematician or logician"
(Barendregt & Geuvers 2005, who coined the name; see Henk Geuvers,
[*N.G. de Bruijn's Contribution to the Formalization of Mathematics*](https://www.cs.ru.nl/~herman/PUBS/DeBruijn2013.pdf);
de Bruijn himself: "the rules of Automath involve little more than the art
of substitution"). It is *not* merely the design hygiene of separating a
clever elaborator from a dumb checker. A small untrusted checker is just a
smaller way to be untrusted. The criterion is about the human: the judge
must fit in a head.

And it is not a historical curiosity — it is how last week's Riemann
Hypothesis drama actually resolved. The proof arrived as a Lean library of
~17 million lines, which set off predictable hand-wringing about whether
anyone can trust machine mathematics at that scale. What actually certified
the result was [the Lean FRO & Mathlib joint statement](https://leanprover-community.github.io/blog/posts/riemann-hypothesis/):
a handful of small checkers — Lean's kernel plus independent third-party
checkers in several languages — run on an inert export. Seventeen million
lines of mathematics; judges of order a thousand. Nobody read the proof,
because nobody had to: several people read the judges. That is the de
Bruijn criterion, observed in the wild, working exactly as designed. bean
and mean are small judges of that kind — two of them, in OCaml, that
differentially check each other.

**Our target auditor, stated explicitly:** a bright university CS freshman
who has heard about this "logic" and "Lean" stuff, has taken a compiler
course in OCaml, and has a couple of shots of bourbon in them to help
ascend Ballmer's Peak. (The author's preferred Ballmer's Peak gear: Old
Forester 1910 Old Fine Whiskey.) Concretely, that auditor can hold bean's entire
trusted footprint — one `kernel.ml` file (~950 lines) plus a ~130-line
Stdlib-only backend and driver — in a single afternoon. CI enforces the
promise on every push: kernel + bean ≤ 1,500 audited lines; kernel + mean
≤ 1,500 plus a *declared, version-pinned* trust base of four standard OCaml
libraries (`tcb.lock`) — mean implements no kernel logic, only performance
engineering, and the bean⇄mean differential polices it.

| | bean | mean |
|---|---|---|
| Trusted kernel | `kernel.ml` (956 lines, budgeted ≤ ~1,100) | the *same* `kernel.ml` |
| Backend/driver | ~130 lines, plain ADTs, **zero dependencies** (bare `ocamlopt`) | ~400–450 lines: hash-consing (`hc`), GMP naturals (`zarith`), streaming JSON (`yojson`), multicore (`domainslib`) |
| Trust base | OCaml Stdlib only | kernel + driver + pinned `tcb.lock` libraries (assumed working; behavior policed by the differential) |
| Built for | an auditable reference oracle; the full [Lean Kernel Arena](https://arena.lean-lang.org) suite incl. every published exploit fixture | Mathlib- and RH-export scale: streams 17M-line NDJSON, ~1–2 GB RAM, all cores |

Both binaries run the identical functor, and property-based differential
tests (QCheck; Crowbar campaigns in P5) prove they never disagree. The full
audit contract — tiers, budgets, hook seams — is in [PLAN.md](PLAN.md).

## Quick start

```sh
# bean — zero dependencies, must build with bare ocamlopt (the firewall):
ocamlopt -O2 -o bean.exe kernel/kernel.ml bean/bean_backend.ml bean/bean.ml

# mean — OCaml 5 + OPAM:
opam install hc zarith yojson domainslib
dune build                            # also builds bean and the test suite
dune runtest                          # unit + property + differential tests

# fixtures are fetched from a pinned, checksummed Arena round release:
scripts/fetch-fixtures.sh
```

## Usage

```sh
./bean.exe export.ndjson                         # exit 0 = accepted
zstd -dc --long=30 solution.ndjson.zst | dune exec -- mean -   # stream a 17M-line export
dune exec -- mean --jobs 8 export.ndjson         # multicore
dune exec -- mean --compare challenge.ndjson solution.ndjson   # statement matching
```

Exit codes follow the Arena checker convention:

| Code | Meaning |
|---|---|
| 0 | proof accepted |
| 1 | proof rejected (invalid) |
| 2 | declined (outside what this checker claims to handle) |
| ≥3 | checker bug — please file an issue |

## Verification policy

- **Nothing trusted**: full strict positivity for mutual/nested inductives;
  expected `I.rec` and `Quot`/`Quot.mk`/`Quot.lift`/`Quot.ind` types
  synthesized and checked by definitional equality.
- **No name-based shortcuts**: `_nested` auxiliary types get no privileges;
  `Nat`/`Eq`/`String` fast-paths fire only after the genuine inductive shape
  is verified in the environment.
- **Normalize before inspecting**: universe levels are canonical by
  construction; `is_prop` checks a normalized `Sort`, never raw syntax.
- **One transparency mode** (defs/abbrevs unfold; theorems/opaque never) and
  positive-only caching of closed-term definitional equality — immune to the
  ordering bugs that bit real kernels (#14576, #14613, #14616, #14806,
  #14807, `rec-k-lie`, `constlevels`).
- **Stack-safe by construction**: substitution, `whnf`, and `is_def_eq` run
  on explicit work stacks; 100k-deep spines don't touch the call stack.
- **Performance cannot forge a verdict**: only kernel functions construct
  environment entries; mean implements no kernel logic, and its four
  semantic hooks (`expand_other`, `def_eq_other`, `other_type`,
  `reduce_nat_prim`) each carry a bean-side desugared counterpart and a
  differential law.

## Testing

- Lean Kernel Arena suites (positive + exploit fixtures) as pinned upstream
  round releases (`fixtures.lock`) plus vendored core fixtures.
- Property-based (QCheck): type-directed term generators, export mutation
  operators, algebraic laws for levels/substitution/η/proof irrelevance.
- Differential: `bean` vs `mean` verdict parity on every corpus and every
  generated file; in-process parity of the two functor instances.
- Crowbar fuzzing campaigns; every shrunk counterexample becomes a committed
  regression fixture. Test code has no line budget; the audited footprints
  stay inside 1,500 lines (`scripts/loc-check.sh` enforces, CI runs it).

## Status

Active development; see [PLAN.md](PLAN.md) for phases P0–P5 and acceptance
gates. Done today: kernel core (levels, substitution, whnf, `is_def_eq`,
`infer`, declaration checking), the bean⇄mean differential, all three CI
firewalls, 45 property/spot tests green. In progress: bean's NDJSON scanner
over the pinned Arena corpus. Milestones: bean green on the full Arena suite
→ mean parity → mean verifies the GRH-scale exports on a laptop → upstream
Arena checkers.

## License & acknowledgements

Apache-2.0. Test data © the Lean community ([lean-kernel-arena](https://github.com/leanprover/lean-kernel-arena), Apache-2.0). References: the [de Bruijn criterion](https://en.wikipedia.org/wiki/De_Bruijn_criterion); Mario Carneiro's *The Type Theory of Lean*; the [lean4export NDJSON format](https://github.com/leanprover/lean4export); Chris Bailey's *Type Checking in Lean 4*; design inspiration from [nanoda](https://github.com/ammkrn/nanoda_lib) and lean4lean.
