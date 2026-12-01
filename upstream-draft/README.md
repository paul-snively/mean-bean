# Upstream submission drafts — NOT PUBLISHED

Draft Arena checker definitions for <https://github.com/leanprover/lean-kernel-arena>
(`checkers/*.yaml`). **Publishing anything upstream requires an explicit owner
sign-off** (PLAN.md owner-decision rule); nothing in this directory has been
pushed to the arena repo, and `mean` is not even a runnable checker yet (its
driver is still the P4 stub).

Verified against the arena sources on 2026-12-01 (branch `master` — the repo has
no `main`):

- `schemas/checker.json`: required fields are `run` and `language`; a git-based
  checker also needs `url` (plus optional `ref`/`rev`, which render as
  `ref (rev7)`). `additionalProperties: false`, so only
  `version|language|description|url|ref|rev|dir|build|run|timeout|disable|declines|threads`
  may appear. **`ocaml` is already in the `language` enum** — no upstream schema
  change is needed; bean and mean would be the arena's first OCaml entrant
  (existing languages: rust ×12, lean ×7, cpp ×2, haskell ×2, and one each of
  aver, cobol, csharp, fortran, java, python, solidity, tex, vow, x86).
- `lka.py` maps the checker's exit code exactly the way bean already reports:
  `0 → accepted`, `1 → rejected`, `2 → declined`, anything else → `error`, and a
  wall-clock kill is recorded as `timeout` (= `error`). So bean needs no wrapper
  shim; a crash (`exit ≥ 3`, "checker bug" in bean's convention) surfaces as
  `error`, which is the honest mapping.
- The run command receives the export path in `$IN`.
- Timeouts: prefer the checker's own `timeout:` field — the arena kills the whole
  process group then; wrapping `run` in `timeout` is explicitly discouraged.
- The dev shell (`flake.nix`) provides `ocaml`, `opam` and `gmp`, so a bare
  `ocamlopt` build (bean) and an opam/dune build (mean) are both buildable there.

`bean.yaml` is the submittable draft (bean accepts every pinned good fixture in
its lane). `mean.yaml` is a placeholder with `disable: true` until P4 lands its
scheduler/arena/streaming ingest.
