(* mean.ml — the scalable Lean 4 verifier driver (P4 in PLAN.md): streaming
   NDJSON ingest, segmented expression arena, hc interning, gated Zarith
   fast-paths, and a Domainslib dependency-DAG scheduler over the *same*
   Kernel.Make functor. The semantic backend core already exists in
   mean_backend.ml and is exercised by the P1 differential suite. *)

module K = Kernel.Make (Mean_backend.Mean_backend)

let () =
  Printf.printf
    "mean 0.0.1: Kernel.Make over the Zarith-literal backend; scheduler, \
     arena and streaming ingest land in P4\n"
