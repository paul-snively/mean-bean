(* mean.ml — the scalable Lean 4 verifier driver (P4 in PLAN.md): streaming
   NDJSON ingest over the same Kernel.Make functor at the Zarith-literal
   backend, as K per-instance workers over the Mean_shared DAG scheduler
   (hybrid pipeline, PLAN parts 125-126/129). Exit codes (Arena convention):
   0 accepted | 1 rejected | 2 declined | >=3/crash: checker bug; OOM is never
   a verdict (exit 3). K=1 (the default corpus path): per-line draining
   reproduces the serial order exactly; each worker streams the file itself.
   Opt-in -K lands with the Pool integration (PLAN part 133); fresh-id bases
   are partitioned per instance at the kernel (set_fresh_base). Backend node
   identity is hc-physical per instantiation, so the old C.base node-arena
   partition is GONE — instances cannot collide by construction. *)

module B0 = Mean_backend.Make (struct end)
module B1 = Mean_backend.Make (struct end)
module B2 = Mean_backend.Make (struct end)
module B3 = Mean_backend.Make (struct end)
open Mean_shared (* Shared scheduler in scope *)

module Worker (B : Kernel.BACKEND) = struct
  module SC = Mean_scanner.Scan (B)
  let run open_ic fresh =
    SC.K.set_fresh_base fresh; (* kernel fresh-id supply partitioned per instance *)
    let sc = SC.create () in
    let ic = open_ic () in
    let lineno = ref 0 in
    (try
      while true do
        match input_line ic with
        | line ->
            incr lineno;
            (try if line <> "" then SC.process sc !lineno line
             with Out_of_memory -> raise Out_of_memory
               | (Mean_scanner.Scan m | Kernel.Declined m) -> Shared.record !lineno "Scan" m
               | (Mean_scanner.Bad m | Kernel.TypeError m) -> Shared.record !lineno "Bad" m);
            sc.watermark <- !lineno;
            SC.drain_gen sc false; (* per-line drain bounds the deferred backlog at K=1 *)
            if Shared.bl () <= !lineno then raise Exit (* faithful stop at the best error line *)
        | exception End_of_file -> raise Exit
      done
    with Exit -> ());
    close_in ic;
    Shared.mark_eof ();
    SC.drain_gen sc true
end

module W0 = Worker (B0) module W1 = Worker (B1)
module W2 = Worker (B2) module W3 = Worker (B3)
(* P9d physics (part 380): space_overhead 25 with the DEFAULT policy is the measured sweet spot —
   632966 completes rc=0 at 470 s / 1.71 GB (vs 340 s / 3.26 GB); policy switches pay only combined
   with low overhead and tax mid-size files alone. Config-class only: no semantics, no lane change. *)
let () =
  Gc.set { (Gc.get ()) with Gc.space_overhead = 25 };
  if Array.length Sys.argv <> 2 then
    (Printf.eprintf "usage: mean FILE|-   (exit 0 accept, 1 reject, 2 declined)\n"; exit 2);
  let file = Sys.argv.(1) in
  let open_ic = if file = "-" then (fun () -> stdin)
    else (fun () -> try open_in file with Sys_error e -> Printf.eprintf "mean: %s\n" e; exit 2) in
  let k = 1 in Shared.k_workers := k;
  (* Purity contract (PURE_CONTRACT.md): the product's only spawn site; workers communicate solely
     through the Shared mutex-serialized log. *)
  let hs = Array.init k (fun i -> Domain.spawn (fun () -> match i with
    | 0 -> W0.run open_ic 0 | 1 -> W1.run open_ic (1 lsl 24)
    | 2 -> W2.run open_ic (2 lsl 24) | _ -> W3.run open_ic (3 lsl 24))) in
  (try Array.iter (fun h -> Domain.join h) hs with
   | Out_of_memory -> Printf.eprintf "mean: out of memory (crash class, not a verdict)\n"; exit 3
   | Stack_overflow -> Printf.eprintf "mean: stack exhausted (crash class, not a verdict)\n"; exit 3);
  match Shared.pick () with
  | Some (line, cls, msg) ->
      (match cls with
       | "Bad" | "TypeError" -> Printf.eprintf "mean: rejected: %s (at line %d)\n" msg line; exit 1
       | _ -> Printf.eprintf "mean: declined: %s (at line %d)\n" msg line; exit 2)
  | None -> exit 0
