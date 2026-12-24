(* mean.ml — the scalable Lean 4 verifier driver (P4 in PLAN.md): streaming NDJSON ingest over
   the same Kernel.Make functor at the Zarith-literal backend, as per-instance workers executing
   Mean_sched WAVES through the Domainslib task pool (PART-449 concurrency conformance, owner
   push shape — waves of ready declarations dispatched and joined at main sync points, functional
   result merging; no Mutex, no Condition, no raw Domain.spawn; replaces the part-125/126/129
   k=1-locked pipeline). Opt-in -K 1|2|4 (default 1). Exit codes (Arena convention): 0 accepted
   | 1 rejected | 2 declined | >=3/crash: checker bug; OOM/Stack_overflow are never verdicts.
   K=1 sets up an EMPTY pool: every wave runs on the main domain, and per-line dispatch
   reproduces the original serial order exactly (the line-exact baseline of the K ladder).
   Workers never parse: each wave hands instance chunks a frozen snapshot of the main tables
   plus the published-declaration log prefix, which each worker replays into its own backend
   instance (the cross-instance Obj.repr/Obj.obj decl handoff proven at full-corpus parity).
   Kernel fresh-id supply is partitioned per instance (set_fresh_base). Backend node identity is
   hc-physical per instantiation, so instances cannot collide by construction. *)

module B0 = Mean_backend.Make (struct end)
module B1 = Mean_backend.Make (struct end)
module B2 = Mean_backend.Make (struct end)
module B3 = Mean_backend.Make (struct end)
open Mean_sched

module S0 = Mean_scanner.Scan (B0) module S1 = Mean_scanner.Scan (B1)
module S2 = Mean_scanner.Scan (B2) module S3 = Mean_scanner.Scan (B3)

module IntMap = Map.Make (Int)

let () =
  Gc.set { (Gc.get ()) with Gc.space_overhead = 25 }; (* P9d physics (part 380): measured sweet spot *)
  let (k, file) = match Array.length Sys.argv with
    | 2 -> (1, Sys.argv.(1))
    | 4 when Sys.argv.(1) = "-K" ->
        (match int_of_string_opt Sys.argv.(2) with
         | Some n when n = 1 || n = 2 || n = 4 -> (n, Sys.argv.(3))
         | _ -> Printf.eprintf "mean: -K must be 1, 2 or 4\n"; exit 2)
    | _ -> Printf.eprintf "usage: mean [-K 1|2|4] FILE|-   (exit 0 accept, 1 reject, 2 declined)\n"; exit 2
  in
  let open_ic = if file = "-" then (fun () -> stdin)
    else (fun () -> try open_in file with Sys_error e -> Printf.eprintf "mean: %s\n" e; exit 2) in
  (* Purity contract (PURE_CONTRACT.md): mean's only concurrency is this contracted-TCB pool;
     all scheduler state stays in the main domain; workers see only immutable dispatch payloads. *)
  let pool = Domainslib.Task.setup_pool ~num_domains:(max 1 (k - 1)) () in
  S0.K.set_fresh_base 0; S1.K.set_fresh_base (1 lsl 24);
  S2.K.set_fresh_base (2 lsl 24); S3.K.set_fresh_base (3 lsl 24);
  let sched = Sched.create () in
  let ahook = ref (fun (_ : int) -> ()) in (* assist hook bridge, fixed once before the scan *)
  let sc = S0.create sched (fun o -> !ahook o) () in
  let runners = [| S0.run_chunk; S1.run_chunk; S2.run_chunk; S3.run_chunk |] in
  (* One wave: contiguous chunks to instances 0..k-1 (chunk 0 runs on the main domain — the main
     scanner instance must never run while main parses), Task.run is the join. Results merge into
     an ordinal-keyed map and are recorded in BATCH order: the serial log order at every K. *)
  let dispatch batch =
    let snap = S0.snapshot sc sched in
    let rec take n xs = match (n, xs) with 0, _ | _, [] -> ([], xs) | _, x :: t -> let (a, b) = take (n - 1) t in (x :: a, b) in
    let results =
      if k = 1 then runners.(0) snap sched batch (* k=1: no pool, no effects — a direct call *)
      else begin
        let sz = (List.length batch + k - 1) / k in
        let rec split xs i = if i >= k then [] else let (a, b) = take sz xs in a :: split b (i + 1) in
        let chunks = split batch 0 in
        let task () =
          let proms = List.mapi (fun i ch -> if ch = [] then None else Some (Domainslib.Task.async pool (fun () -> runners.(i + 1) snap sched ch))) (List.tl chunks) in
          runners.(0) snap sched (List.hd chunks)
          @ List.concat (List.filter_map (fun p -> match p with Some p -> Some (Domainslib.Task.await pool p) | None -> None) proms) in
        Domainslib.Task.run pool task
      end in
    let rec merge m = function [] -> m | (o, r) :: t -> merge (IntMap.add o r m) t in
    let m = merge IntMap.empty results in
    List.iter (fun r -> let o = r.Sched.ord in match IntMap.find o m with
      | Err (cls, msg) -> Sched.fail sched o; Sched.record sched r.Sched.line cls msg
      | Ok items -> Sched.publish sched o items) batch
  in
  (* drive: run waves to quiescence (target None) or until one ordinal resolves (natlit assist).
     No waiting anywhere: an empty collect means no progress is possible, so we move on — the
      stuck verdict is then pinned by the recorded error or the stall rule, never by a hang. *)
  let rec drive target =
    if (match target with Some o -> Sched.pending sched o | None -> true)
    then match Sched.collect sched with [] -> () | batch -> dispatch batch; drive target
  in
  ahook := (fun o -> drive (Some o));
  let thresh = if k = 1 then 1 else 8 * k in
  let teardown () = Domainslib.Task.teardown_pool pool in
  let ic = open_ic () in
  let lineno = ref 0 in let stop = ref false in
  (try
     (try
        while not !stop do
          match input_line ic with
          | line ->
              incr lineno;
              (try if line <> "" then S0.process sc !lineno line
               with Out_of_memory -> raise Out_of_memory
                 | (Mean_scanner.Scan m | Kernel.Declined m) -> Sched.record sched !lineno "Scan" m
                 | (Mean_scanner.Bad m | Kernel.TypeError m) -> Sched.record sched !lineno "Bad" m);
              (* catch-up: a scheduled dangling pin must not outrank the queued checks the serial
                 baseline would have run before the pin (see Mean_sched header) *)
              (if Sched.catchup sched then (Sched.clear_catchup sched; drive None));
              Sched.apply_pins sched;
              if Sched.rdy_count sched >= thresh then drive None;
              if Sched.best sched <= !lineno then stop := true (* faithful stop at the best error line *)
          | exception End_of_file -> raise Exit
        done
      with Exit -> ());
     close_in ic;
     drive None (* EOF drain: waves until quiescence *)
   with Out_of_memory -> (teardown (); Printf.eprintf "mean: out of memory (crash class, not a verdict)\n"; exit 3)
     | Stack_overflow -> (teardown (); Printf.eprintf "mean: stack exhausted (crash class, not a verdict)\n"; exit 3));
  (* everything at EOF, nothing in flight, pending items stuck behind failed deps or dangling
     pins: the baseline aborted there — if no error was recorded yet, pin the decline faithfully *)
  if Sched.has_pending sched && Sched.pick sched = None then
    Sched.record sched (Sched.n_reg sched + 1) "Scan" "scheduler stalled";
  teardown ();
  match Sched.pick sched with
  | Some (line, cls, msg) ->
      (match cls with
       | "Bad" | "TypeError" -> Printf.eprintf "mean: rejected: %s (at line %d)\n" msg line; exit 1
       | _ -> Printf.eprintf "mean: declined: %s (at line %d)\n" msg line; exit 2)
  | None -> exit 0
