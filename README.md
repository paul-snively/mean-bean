# mean-bean

**bean & mean — two Lean 4 proof verifiers sharing one ~610-line kernel.**

![CI](https://github.com/psnively/mean-bean/actions/workflows/ci.yml/badge.svg)
![bean budget](https://img.shields.io/badge/bean%E2%89%A4800_lines-Stdlib%20only-informational)
![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)

`bean` and `mean` are independent Lean 4 kernel verifiers built on the *same*
type-checking core, `Kernel.Make`, an OCaml functor implementing Lean's
calculus of constructions — universe polymorphism, inductives with strict
positivity, recursors, primitive projections, structure η, quotients, proof
irrelevance — **with nothing trusted from the export**: every axiom,
definition, theorem, quotient, inductive, constructor, and recursor in a
`lean4export` NDJSON stream is verified from first principles (recursor and
`Quot.*` types are synthesized and checked, not believed).

| | bean | mean |
|---|---|---|
| Trusted kernel | `kernel.ml` (~610 lines) | the *same* `kernel.ml` |
| Driver/backend | ~185 lines, plain ADTs | ~740 lines: hash-consing (`hc`), GMP naturals (`zarith`), multicore (`domainslib`) |
| Dependencies | **zero** (OCaml Stdlib; builds with bare `ocamlopt`) | 4 OPAM libs |
| Built for | an auditable reference oracle; passes the full [Lean Kernel Arena](https://arena.lean-lang.org) suite incl. every published exploit fixture | Mathlib- and Riemann-export scale: streams 17M-line NDJSON, ~1–2 GB RAM, all cores |

Both binaries run the identical functor, and a property-based differential
test suite (QCheck + Crowbar) proves they never disagree.

## Why

A verifier you can actually read is the point. The entire trusted footprint —
CIC typing rules, reduction, universe arithmetic, inductive positivity,
recursor synthesis — is ~610 lines of idiomatic,Stdlib-only OCaml: one
afternoon of auditing, not a multi-week archaeology project. `bean` is that
kernel plus a minimal Stdlib driver. `mean` wraps the *same* functor in
performance machinery (hash-consed DAG-preserving substitution, memoized
`whnf`/`is_def_eq`, bignum `Nat` fast-paths, a dependency-DAG multicore
scheduler) that cannot forge a verified declaration, because only the kernel
constructs environment entries. The design history is in [PLAN.md](PLAN.md).

## Quick start

```sh
# bean — zero dependencies, must build with bare ocamlopt:
ocamlopt -O2 -o bean kernel/kernel.ml bean/bean.ml

# mean — OCaml 5 + OPAM:
opam install hc zarith yojson domainslib
dune build                            # also builds bean and the test suite
dune runtest                          # unit + property + differential tests

# fixtures are fetched from a pinned, checksummed Arena round release:
scripts/fetch-fixtures.sh
```

## Usage

```sh
./bean export.ndjson                  # exit 0 = accepted
zstd -dc --long=30 solution.ndjson.zst | ./mean -   # stream the 17M-line export
./mean --jobs 8 export.ndjson         # multicore
./mean --compare challenge.ndjson solution.ndjson   # statement matching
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

## Testing

- Lean Kernel Arena suites (positive + exploit fixtures) as pinned upstream
  round releases (`fixtures.lock`) plus vendored core fixtures.
- Property-based (QCheck): type-directed term generators, export mutation
  operators, algebraic laws for levels/substitution/η/proof irrelevance.
- Differential: `bean` vs `mean` verdict parity on every corpus and every
  generated file; in-process parity of the two functor instances.
- Crowbar fuzzing campaigns; every shrunk counterexample becomes a committed
  regression fixture. Test code has no line budget; kernel + bean stay ≤800.

## Status

Active development; see [PLAN.md](PLAN.md) for phases P0–P5 and acceptance
gates. Milestones: bean green on the full Arena suite → mean parity → mean
verifies the Sernau GRH exports on a laptop → upstream Arena checkers.

## License & acknowledgements

Apache-2.0. Test data © the Lean community ([lean-kernel-arena](https://github.com/leanprover/lean-kernel-arena), Apache-2.0). References: Mario Carneiro's *The Type Theory of Lean*; the [lean4export NDJSON format](https://github.com/leanprover/lean4export); Chris Bailey's *Type Checking in Lean 4*; design inspiration from [nanoda](https://github.com/ammkrn/nanoda_lib) and lean4lean.
