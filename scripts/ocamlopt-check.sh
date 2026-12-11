#!/usr/bin/env bash
# CARRIER ONLY — zero shell logic (owner infrastructure order 2026-12-10; retirement ladder part 299).
# The firewall itself is the audited OCaml binary ocamloptcheck/ocamloptcheck.ml: audited-source
# existence (missing audited source = VIOLATION rc=1, never a skip), flat copy to a fresh tmp dir,
# chdir + Unix.create_process of bare `ocamlopt -O2 -o bean kernel.ml bean_backend.ml bean_scanner.ml
# bean.ml` (PATH from the switch env; NO -I flags, NO findlib), wait-status proof (WEXITED 0 only),
# non-empty output proof, compiler-error dump on failure, tmp cleanup. Exit 0/1/2 fail closed.
exec "$(dirname "$0")/../_build/default/ocamloptcheck/ocamloptcheck.exe" "$(dirname "$0")/.."
