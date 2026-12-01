(* mean.ml — the scalable Lean 4 verifier driver (P4 in PLAN.md): streaming
   NDJSON ingest over the *same* Kernel.Make functor instantiated at the
   Zarith-literal backend. Exit codes (Lean Kernel Arena convention):
   0 accepted | 1 rejected (invalid) | 2 declined | >=3/crash: checker bug;
   an OOM is never a verdict (exit 3). *)

module S = Mean_scanner.Scan (Mean_backend.Mean_backend)

let () =
  if Array.length Sys.argv <> 2 then begin
    Printf.eprintf "usage: mean FILE|-   (exit 0 accept, 1 reject, 2 declined)\n";
    exit 2
  end;
  let file = Sys.argv.(1) in
  let ic = if file = "-" then stdin
    else (try open_in file with Sys_error e -> Printf.eprintf "mean: %s\n" e; exit 2) in
  let sc = S.create () in
  let lineno = ref 0 in
  (* tail-recursive: no stack growth on 95M-line exports *)
  let rec loop () =
    match input_line ic with
    | line -> incr lineno; if line <> "" then S.process sc line; loop ()
    | exception End_of_file -> () in
  (try
     loop ();
     exit 0
   with
   | Mean_scanner.Scan m -> Printf.eprintf "mean: declined: %s (at line %d)\n" m !lineno; exit 2
   | Mean_scanner.Bad m -> Printf.eprintf "mean: rejected: %s (at line %d)\n" m !lineno; exit 1
   | Kernel.TypeError m -> Printf.eprintf "mean: rejected: %s (at line %d)\n" m !lineno; exit 1
   | Kernel.Declined m -> Printf.eprintf "mean: declined: %s (at line %d)\n" m !lineno; exit 2
   | Out_of_memory -> Printf.eprintf "mean: out of memory (crash class, not a verdict)\n"; exit 3)
