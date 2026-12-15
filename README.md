# mean-bean

**Bean and Mean: the Ballmer Peak Lean Verifiers.**

*Two Lean 4 proof verifiers sharing one kernel, each inside a 2,000-line
audit promise — small enough that a reviewer fluent in Lean, CIC and OCaml can
audit one end to end in a day.*

![CI](https://github.com/paul-snively/mean-bean/actions/workflows/ci.yml/badge.svg)
![audit line](https://img.shields.io/badge/audit_line-2000_LOC_per_verifier-informational)
![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)

## bean

As in "smol bean." `bean` is smol but mighty: a Lean 4 verifier built entirely on
OCaml's standard library—no findlib, no dependencies, one bare `ocamlopt` line—that
verifies the official
[Lean Kernel Arena](https://arena.lean-lang.org) test corpus. It's not
entirely naïve about stack space—100k-deep terms never touch the call stack—but
it makes no effort whatsoever to take advantage of multiple cores, manage memory,
or keep anything more in RAM than the raw checks need, so it won't scale to
anything even remotely like the size of the Riemann hypothesis proof. It's real,
but really simple.

## mean

As in "lean and mean." For the low, _low_ price of ~150 more auditable lines
and some mature, well-understood libraries, you get `mean`: a Lean 4 verifier
engineered for industrial scale—it'll chew through your cores for breakfast,
stream input and discard everything it no longer needs, and streams the full
94.9 M-line GRH export through a laptop at ~1.7 GB resident (measured; its
632,966-line prefix verifies in 77 s at 1.2 GB — verifying such an export
end-to-end inside the Arena's 4 GB / 600 s envelope is the open P5 milestone).
The intent is to stand up to any
other Lean verifier available in terms of both soundness and performance.

## Why bean and mean are interesting

`bean` and `mean` are independent Lean 4 kernel verifiers built on the *same*
type-checking core, `Kernel.Make`, an OCaml functor implementing Lean's
calculus of inductive constructions—universe polymorphism, inductives,
recursors, primitive projections, structure η, proof irrelevance, and 
strict positivity and quotients—**with nothing trusted from the export**: every axiom,
definition, theorem, inductive, constructor, and recursor in a `lean4export`
NDJSON stream is verified from first principles.

## The de Bruijn criterion — the entire point

Why should anyone believe a machine-verified proof? The oldest answer in
computer mathematics: because the machine's judge is *small*, and you can
read it. Nicola Govert de Bruijn built that judge (Automath, 1967) and
Henk Barendregt named the principle after him: a proof assistant meets the
[de Bruijn criterion](https://en.wikipedia.org/wiki/De_Bruijn_criterion)
when its proofs can be checked **independently, by a small program that a
skeptical reader could write or inspect themselves**—a program that "can
be inspected in the usual way by a mathematician or logician"
(Barendregt & Wiedijk 2005, who coined the name; see Henk Geuvers,
[*N.G. de Bruijn's Contribution to the Formalization of Mathematics*](https://www.cs.ru.nl/~herman/PUBS/DeBruijn2013.pdf);
de Bruijn himself: "the rules of Automath involve little more than the art
of substitution"). It is *not* merely the design hygiene of separating a
clever elaborator from a dumb checker. A small untrusted verifier is just a
smaller way to be untrusted. The criterion is about the human: the verifier
must fit in a head.

And it is not a historical curiosity—it is how last week's Riemann
Hypothesis drama actually resolved. The proof arrived as a Lean library of
~17 million lines, which set off predictable hand-wringing about whether
anyone can trust machine mathematics at that scale. What actually certified
the result was [the Lean FRO & Mathlib joint statement](https://leanprover-community.github.io/blog/posts/riemann-hypothesis/):
a handful of small checkers—Lean's kernel plus independent third-party
checkers in several languages—run on an inert export. Seventeen million
lines of mathematics; verifiers of a few thousand lines. Nobody read the proof,
because nobody had to: several people read the verifiers. That is the de
Bruijn criterion, observed in the wild, working exactly as designed. bean
and mean are small verifiers of that kind—two of them, in OCaml, that
differentially check each other.

What's the payoff? A bright university CS undergrad
who has heard about this "logic" and "Lean" stuff, has taken a compiler
course in OCaml, has put some effort into learning the Calculus of Inductive
Constructions, has studied Lean's logic closely, and has a couple of shots of bourbon in them to help
ascend Ballmer Peak should be able to serve as a de Bruijn auditor
of this code. (The author's preferred Ballmer Peak gear: Old
Forester 1910 Old Fine Whiskey.) Concretely, that auditor can hold bean's entire
trusted footprint — one `kernel.ml` file (940 auditable lines today — code-only count, 1,307 raw — capped ≤ 1,550)
plus a ≤ 760-line (537 today) Stdlib-only backend, scanner and driver — in their head in a working day,
using the rule ledger (every kernel rule names the Lean
source line it mirrors, with a pinned test) and the differential/corpus
gates as evidence for the mechanical periphery.
CI enforces the promise on every push: kernel + bean ≤ 2,000 audited lines;
kernel + mean ≤ 2,000 plus a *declared, version-pinned* trust base of four
standard OCaml libraries (`tcb.lock`)—mean implements no kernel logic,
only performance engineering, and the bean⇄mean differential polices it.

| | bean | mean |
|---|---|---|
| Trusted kernel | `kernel.ml` (940 code-only auditable lines today, 1,307 raw, hard-capped ≤ 1,550) | the *same* `kernel.ml` |
| Backend/driver | budgeted ≤ 760 lines (537 today): plain ADTs, NDJSON scanner, **zero dependencies** (bare `ocamlopt`) | 679 code-only auditable lines today (raw 864), inside the same 2,000-line kernel+mean footprint: hash-consing (`hc`), GMP naturals (`zarith`), streaming JSON (`yojson`), multicore (`domainslib`) |
| Trust base | OCaml Stdlib only | kernel + driver + pinned `tcb.lock` libraries (assumed working; behavior policed by the differential) |
| Built for | an auditable reference oracle; targets the full [Lean Kernel Arena](https://arena.lean-lang.org) suite incl. every published exploit fixture | Mathlib- and GRH-export scale: streams the 94.9 M-line NDJSON export at ~1.7 GB resident, all cores |

Both binaries run the identical functor; differential tests police that they never disagree. The full
audit contract—tiers, budgets, hook seams—is in [PLAN.md](PLAN.md).

The expectation of an audit by our OCaml, Lean, and CIC-enjoying undergrad is essentially:

> "OK, `kernel.ml` looks solid, like it really implements Lean 4 with no way for it to be unsound.
`bean_backend.ml` does... basically nothing. It's the simplest thing that could possibly work.
`mean_backend.ml` does... let's look up these libraries in OPAM... oh, OK. It's just performance engineering.
No unsoundness opportunities anywhere. It passes all the tests. It verifies everything thrown at it, just like
all the others. It's just a lot smaller. Nice! Where's the pizza?"

## Quick start

```sh
# bean — zero dependencies, must build with bare ocamlopt (the firewall):
ocamlopt -O2 -o bean.exe kernel/kernel.ml bean/bean_backend.ml bean/bean_scanner.ml bean/bean.ml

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
zstd -dc --long=30 solution.ndjson.zst | dune exec -- mean -   # stream a 94.9M-line GRH export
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

- **Nothing trusted from the export**: metadata only ever serves to *decline*;
  recursor types and recursive positions are derived kernel-side. Full strict
  positivity for mutual/nested inductives and synthesized `I.rec` and
  `Quot`/`Quot.mk`/`Quot.lift`/`Quot.ind` types are P2 contract obligations —
  until they land, bean declines them (exit 2) rather than believe them.
- **No name-based shortcuts**: `_nested` auxiliary types get no privileges;
  `Nat`/`Eq`/`String` fast-paths fire only after the genuine inductive shape
  is verified in the environment.
- **Normalize before inspecting**: universe levels are canonical by
  construction; `is_prop` checks a normalized `Sort`, never raw syntax.
- **One transparency mode** (definitions — opaque-hinted ones included —
  unfold in `whnf`; theorems, axioms and inductives never) and positive-only
  caching of closed-term definitional equality — immune to the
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
  stay inside 2,000 lines per verifier footprint, kernel ≤ 1,550, bean's own files ≤ 760
  (`scripts/loc-check.sh` enforces, CI runs it).

## Status

Active development; see [PLAN.md](PLAN.md) for phases P0–P9 and acceptance
gates. Done today: kernel core (levels, substitution, whnf, `is_def_eq`,
`infer`, declaration checking) including full strict positivity and quotients;
bean's NDJSON scanner + driver on the pinned corpus — **all 227 pinned fixtures
verified: 131 accept, 94 reject, 2 honest beyond-harness `timeout` rows
(declared via `declines:`)** — and no known false accept: the one such class
ever observed (2026-12-07, live corpus) was fixed and is policed by committed
pins. Four test suites (unit + property + differential + in-process parity),
the 227-pin corpora gate, crowbar fuzz campaigns at 10 M runs per family under
the owner-named capped 7.4 GB envelope, the bare-`ocamlopt` firewall, the LOC
budget gate, and CI are all green. Open: bean capability for the two
beyond-harness magma fixtures, and mean verifying a full GRH export inside the
Arena envelope (P5). Milestones: upstream Arena checkers (drafts re-derived at
`rev 9e31386af7a6`, owner-gated).

## License & acknowledgements

Apache-2.0. Test data © the Lean community ([lean-kernel-arena](https://github.com/leanprover/lean-kernel-arena), Apache-2.0). References: the [de Bruijn criterion](https://en.wikipedia.org/wiki/De_Bruijn_criterion); Mario Carneiro's *The Type Theory of Lean*; the [lean4export NDJSON format](https://github.com/leanprover/lean4export); Chris Bailey's *Type Checking in Lean 4*; design inspiration from [nanoda](https://github.com/ammkrn/nanoda_lib) and lean4lean.
