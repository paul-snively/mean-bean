(* bean.ml — the Stdlib-only Lean 4 verifier driver. The audited bean footprint
   is kernel.ml + bean_backend.ml + this file; the specialized NDJSON scanner
   lands in P3 (PLAN.md).

   Must build with bare ocamlopt, no findlib:
     ocamlopt -O2 kernel/kernel.ml bean/bean_backend.ml bean/bean.ml -o bean *)

module K = Kernel.Make (Bean_backend.Bean_backend)

let () =
  let argc = Array.length Sys.argv in
  if argc = 1 then
    Printf.printf
      "bean 0.0.1 (Kernel.Make over a Stdlib-only backend; %s)\n\
       NDJSON checking arrives in P3 — see PLAN.md\n"
      "levels + substitution + whnf + is_def_eq + infer active"
  else begin
    Printf.eprintf "bean: scanner not implemented yet (P3); got %s\n" Sys.argv.(1);
    exit 2 (* Arena convention: 2 = declined *)
  end
