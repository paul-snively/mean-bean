(* mean_shared.ml — the shared DAG scheduler of the hybrid scanner (V3 probe,
   PLAN parts 125-126: 18/18 exact verdict parity, rb 2.08x at K=4). Registration
   barrier: every worker instance passes every decl line; ordinal order is global
   and the first arrival initializes the slot and its dep edges. A decl is
   claimable when all published deps are Done and its line is within the
   claimer's watermark and the best recorded error line. Forward (dangling) name
   references pin a faithful Scan decline at each referring line. *)

type json = Yojson.Safe.t (* contracted ingest AST (PLAN part 133): yojson IS the json layer *)

module Shared = struct
  type rec_t = { ord : int; line : int; kind : string; jd : json }
  type st = Pending | Done | Failed
  (* Purity contract (PURE_CONTRACT.md): mean's only concurrency — k domain workers serialized
     through this one mutex/condition pair; ALL Shared-state mutation happens under the lock. *)
  let mtx = Mutex.create () and cv = Condition.create ()
  let k_workers = ref 1
  let blank = { ord = 0; line = 0; kind = ""; jd = `String "" }
  let recs = ref (Array.init 1024 (fun _ -> blank))
  let sts = ref (Array.init 1024 (fun _ -> Pending))
  let remaining = ref (Array.init 1024 (fun _ -> 0))
  let revdeps = ref (Array.init 1024 (fun _ -> ([] : int list)))
  let claimed = ref (Array.init 1024 (fun _ -> false))
  let log = ref (Array.init 1024 (fun _ -> (0, ([] : (string * Obj.t) list))))
  let log_n = ref 0
  let rdy_f = ref ([] : int list) and rdy_b = ref ([] : int list)
  let name_ord_g = Hashtbl.create 8192          (* name -> FIRST declaring ordinal *)
  let dangling = Hashtbl.create 64              (* name -> ordinals that referenced it early *)
  let n_reg = ref 0 and n_resolved = ref 0 and n_claims = ref 0 and n_eof = ref 0
  let err : (int * string * string) option ref = ref None
  let best_line = ref max_int
  let grow a n init =
    if n >= Array.length !a then begin
      let c = ref (2 * Array.length !a) in while !c <= n do c := 2 * !c done;
      let old = !a in a := Array.init !c (fun j -> if j < Array.length old then old.(j) else init ())
    end
  let push o = rdy_b := o :: !rdy_b
  let rec pop_rdy () =
    match !rdy_f with
    | x :: xs -> rdy_f := xs; Some x
    | [] -> if !rdy_b = [] then None else (rdy_f := List.rev !rdy_b; rdy_b := []; pop_rdy ())
  let record0 line cls msg = (* caller already holds mtx *)
    (match !err with
     | None -> err := Some (line, cls, msg)
     | Some (l, _, _) when line < l -> err := Some (line, cls, msg)
     | _ -> ());
    if line < !best_line then best_line := line
  let record line cls msg = Mutex.lock mtx; record0 line cls msg; Condition.broadcast cv; Mutex.unlock mtx

  (* Registration barrier: every instance passes every decl line, ordinal order is
     global; the first arrival initializes the slot and its dep edges. *)
  let register o line kind jd own refs =
    Mutex.lock mtx;
    let rec loop () =
      if !n_reg >= o then (Mutex.unlock mtx; false)
      else if !n_reg = o - 1 then begin
        grow recs o (fun () -> blank); grow sts o (fun () -> Pending);
        grow remaining o (fun () -> 0); grow revdeps o (fun () -> []);
        grow claimed o (fun () -> false);
        (!recs).(o) <- { ord = o; line; kind; jd };
        (* declare own names first: self/block references resolve to d = o *)
        List.iter (fun n ->
          if not (Hashtbl.mem name_ord_g n) then begin
            Hashtbl.replace name_ord_g n o;
            (match Hashtbl.find_opt dangling n with
             | Some xs ->
                 Hashtbl.remove dangling n;
                 (* forward reference detected: pin the verdict at each referring line *)
                 List.iter (fun d ->
                   if d < o then begin
                     record0 (!recs).(d).line "Scan" ("forward constant reference " ^ n);
                     if (!sts).(d) = Pending then begin
                       (!remaining).(d) <- (!remaining).(d) + 1;
                       (!revdeps).(d) <- o :: (!revdeps).(d) end end) xs
             | None -> ()) end) own;
        let ds = Hashtbl.create 8 in
        List.iter (fun r ->
          match Hashtbl.find_opt name_ord_g r with
          | Some d -> if d < o && d <> o then Hashtbl.replace ds d ()
          | None -> (match Hashtbl.find_opt dangling r with
                     | Some xs -> Hashtbl.replace dangling r (o :: xs)
                     | None -> Hashtbl.replace dangling r [o])) refs;
        (* deps published BEFORE our registration are already satisfied: only
           non-Done deps count, and only they need the revdeps edge *)
        let live = ref 0 in
        Hashtbl.iter (fun d () ->
          if (!sts).(d) <> Done then begin incr live; (!revdeps).(d) <- o :: (!revdeps).(d) end) ds;
        (!remaining).(o) <- !live;
        if !live = 0 then push o;
        incr n_reg; Condition.broadcast cv; Mutex.unlock mtx; true
      end
      else (Condition.wait cv mtx; loop ())
    in loop ()

  (* block=false never waits: per-line drains use it so a lone worker cannot
     deadlock on work only later lines (or other workers) will unblock. *)
  let claim max_line block =
    Mutex.lock mtx;
    let staged = ref ([] : int list) in let restage () = List.iter (fun x -> push x) !staged; staged := [] in
    let rec loop () =
      if !n_resolved = !n_reg && !n_claims = !n_resolved && !rdy_f = [] && !rdy_b = []
         && !n_eof = !k_workers
      then begin Mutex.unlock mtx; None end
      else match pop_rdy () with
      | Some o ->
          let r = (!recs).(o) in
          if not (!claimed).(o) && (!sts).(o) = Pending && (!remaining).(o) = 0
             && r.line <= max_line && r.line <= !best_line
          then begin
            (!claimed).(o) <- true; incr n_claims; restage ();
            Mutex.unlock mtx; Some r end
          else (staged := o :: !staged; loop ())
      | None ->
          if !n_claims > !n_resolved || !n_eof < !k_workers
          then if block then (restage (); Condition.wait cv mtx; loop ())
               else (restage (); Mutex.unlock mtx; None)
          else begin
            (* everything at EOF, nothing in flight, nothing claimable: pending items
               are stuck behind failed deps — the baseline aborted there, err is Some. *)
            if !err = None then record0 (!n_reg + 1) "Scan" "scheduler stalled";
            restage (); Mutex.unlock mtx; None end
    in loop ()
  let publish o items =
    Mutex.lock mtx;
    grow log !log_n (fun () -> (0, []));
    (!log).(!log_n) <- (o, items); incr log_n;
    (!sts).(o) <- Done; incr n_resolved;
    (!recs).(o) <- { blank with ord = o; line = (!recs).(o).line }; (* release the decl json *)
    List.iter (fun rev ->
      (!remaining).(rev) <- (!remaining).(rev) - 1;
      if (!remaining).(rev) = 0 then push rev) (!revdeps).(o);
    Condition.broadcast cv; Mutex.unlock mtx
  let fail o =
    Mutex.lock mtx;
    if (!sts).(o) = Pending then begin (!sts).(o) <- Failed; incr n_resolved end;
    Condition.broadcast cv; Mutex.unlock mtx
  let pending o = Mutex.lock mtx; let p = (!sts).(o) = Pending in Mutex.unlock mtx; p
  (* lock once, loop inside: Condition.wait RE-LOCKS on wake (part-121 lesson) *)
  let wait_until o =
    Mutex.lock mtx;
    let rec loop () = if (!sts).(o) = Pending then (Condition.wait cv mtx; loop ()) in
    loop (); Mutex.unlock mtx
  let mark_eof () = Mutex.lock mtx; incr n_eof; Condition.broadcast cv; Mutex.unlock mtx
  let bl () = Mutex.lock mtx; let b = !best_line in Mutex.unlock mtx; b
  let pick () = !err
  let log_len () = Mutex.lock mtx; let l = !log_n in Mutex.unlock mtx; l
  let log_at i = Mutex.lock mtx; let x = (!log).(i) in Mutex.unlock mtx; x
end
