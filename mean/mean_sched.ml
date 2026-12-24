(* mean_sched.ml — mean's wave-scheduler data plane (PART-449: replaces the part-125/126
   Mutex/Condition claim scheduler with the owner-directed Domainslib shape; PLAN part 447
   correction (i) + the pre-registered "change 3"). ALL state here is touched by the MAIN
   domain only: the driver scans, registers, and advances this structure between waves;
   mean.ml dispatches ready declarations to the Domainslib pool and joins before continuing.
   No locks, no condition variables, no claim queue: a wave is one synchronous Task.run, so
   no scheduler state is ever shared with a worker task. Registration semantics carry over
   from the V3 probe line-for-line: ordinal order is global (scan order); a decl dispatches
   when all published deps are Done and its line is not past the best recorded error line;
   forward (dangling) name references pin a faithful Scan decline at each referring line and
   abandon the referent. PART-449 additions: (a) a duplicate OWN name depends on its first
   declarator — the V3 scheduler ordered such pairs only through the serial claim queue, so
   at K>1 the order is now exact (the second declaration is the reject point); (b) dangling
   pins against still-pending referents are SCHEDULED and applied only after the driver has
   drained the queued ready work (catch-up), which reproduces the k=1 per-line drain order:
   a ready referent is always checked before a forward-reference pin can claim its line. *)

type json = Yojson.Safe.t (* contracted ingest AST (PLAN part 133): yojson IS the json layer *)

module Sched = struct
  type rec_t = { ord : int; line : int; kind : string; jd : json }
  type st = Pending | Disp | Done | Failed
  let blank = { ord = 0; line = 0; kind = ""; jd = `String "" }
  type t = { mutable n_reg : int; mutable n_resolved : int;
             mutable recs : rec_t array; mutable sts : st array;
             mutable remaining : int array; mutable revdeps : int list array;
             mutable log : (int * (string * Obj.t) list) array; mutable log_n : int;
             mutable rdy_f : int list; mutable rdy_b : int list;
             name_ord_g : (string, int) Hashtbl.t; (* name -> FIRST declaring ordinal *)
             dangling : (string, int list) Hashtbl.t; (* name -> ordinals that referenced it early *)
             mutable pins : (int * int * int * string * string) list; (* scheduled: d, declarant o, line, cls, msg *)
             mutable catchup : bool;
             mutable err : (int * string * string) option; mutable best_line : int }
  let create () =
    { n_reg = 0; n_resolved = 0; recs = Array.init 1024 (fun _ -> blank); sts = Array.init 1024 (fun _ -> Pending);
      remaining = Array.init 1024 (fun _ -> 0); revdeps = Array.init 1024 (fun _ -> []); log = Array.init 1024 (fun _ -> (0, [])); log_n = 0;
      rdy_f = []; rdy_b = []; name_ord_g = Hashtbl.create 8192; dangling = Hashtbl.create 64;
      pins = []; catchup = false; err = None; best_line = max_int }
  (* class-C confined growth (main domain only): the four parallel arrays share one capacity *)
  let grow2 t n =
    if n >= Array.length t.recs then begin
      let c = ref (2 * Array.length t.recs) in while !c <= n do c := 2 * !c done;
      let old = t.recs in t.recs <- Array.init !c (fun j -> if j < Array.length old then old.(j) else blank);
      let old = t.sts in t.sts <- Array.init !c (fun j -> if j < Array.length old then old.(j) else Pending);
      let old = t.remaining in t.remaining <- Array.init !c (fun j -> if j < Array.length old then old.(j) else 0);
      let old = t.revdeps in t.revdeps <- Array.init !c (fun j -> if j < Array.length old then old.(j) else [])
    end
  (* min-line pinning, first-wins on a tie — identical rule to the old record0. Only the main
     domain records: scan-side pins immediately, wave results in fixed batch order at the join. *)
  let record t line cls msg =
    (match t.err with None -> t.err <- Some (line, cls, msg)
     | Some (l, _, _) when line < l -> t.err <- Some (line, cls, msg) | _ -> ());
    if line < t.best_line then t.best_line <- line
  let push t o = t.rdy_b <- o :: t.rdy_b
  (* Registration: ordinal o arrives in scan order (main is the sole registrant — the V3
     first-arrival barrier is trivially satisfied). Own names declare first, so self/block
     references resolve to d = o. *)
  let register t o line kind jd own refs =
    grow2 t o;
    t.recs.(o) <- { ord = o; line; kind; jd };
    List.iter (fun n ->
      if not (Hashtbl.mem t.name_ord_g n) then begin
        Hashtbl.replace t.name_ord_g n o;
        (match Hashtbl.find_opt t.dangling n with
         | Some xs ->
             Hashtbl.remove t.dangling n;
             (* forward reference detected: pin the verdict at each referring line *)
             List.iter (fun d ->
               if d < o then
                 if t.sts.(d) = Pending then begin
                   (* referent not yet checked: schedule the pin (the driver drains queued
                      ready work first — see the header catch-up rule), then abandon d *)
                   t.pins <- (d, o, t.recs.(d).line, "Scan", "forward constant reference " ^ n) :: t.pins;
                   t.catchup <- true
                 end
                 else record t t.recs.(d).line "Scan" ("forward constant reference " ^ n)) xs
         | None -> ()) end) own;
    let ds = Hashtbl.create 8 in
    List.iter (fun r ->
      match Hashtbl.find_opt t.name_ord_g r with
      | Some d -> if d < o && d <> o then Hashtbl.replace ds d ()
      | None -> (match Hashtbl.find_opt t.dangling r with
                 | Some xs -> Hashtbl.replace t.dangling r (o :: xs)
                 | None -> Hashtbl.replace t.dangling r [o])) refs;
    (* PART-449: a duplicate OWN name is a dependency on its FIRST declarator *)
    List.iter (fun n -> match Hashtbl.find_opt t.name_ord_g n with
      | Some d when d < o -> Hashtbl.replace ds d () | _ -> ()) own;
    (* deps published BEFORE this registration are already satisfied: only non-Done deps
       count, and only they need the revdeps edge *)
    let live = ref 0 in
    Hashtbl.iter (fun d () ->
      if t.sts.(d) <> Done then begin incr live; t.revdeps.(d) <- o :: t.revdeps.(d) end) ds;
    t.remaining.(o) <- !live;
    if !live = 0 then push t o
  (* apply scheduled dangling pins after catch-up draining: a referent still Pending is
     abandoned (the k=1 edge shapes, verbatim); a checked referent keeps its own verdict
     first (a same-line tie goes to the earlier record, exactly like the serialized V3 log) *)
  let apply_pins t =
    let ps = List.rev t.pins in t.pins <- [];
    List.iter (fun (d, o, l, cls, msg) -> record t l cls msg;
      (* verbatim V3 abandonment: the edge lands on d's own list, which d (never published)
         cannot consume — d stays Pending forever and the pinned decline stands *)
      if t.sts.(d) = Pending then begin t.remaining.(d) <- t.remaining.(d) + 1; t.revdeps.(d) <- o :: t.revdeps.(d) end) ps
  let catchup t = t.catchup
  let clear_catchup t = t.catchup <- false
  let log_len t = t.log_n
  let log_at t i = t.log.(i)
  let publish t o items =
    if t.log_n >= Array.length t.log then begin
      let l = ref (2 * Array.length t.log) in while !l <= t.log_n do l := 2 * !l done;
      let old = t.log in t.log <- Array.init !l (fun j -> if j < Array.length old then old.(j) else (0, [])) end;
    t.log.(t.log_n) <- (o, items); t.log_n <- t.log_n + 1;
    t.sts.(o) <- Done; t.n_resolved <- t.n_resolved + 1;
    t.recs.(o) <- { blank with ord = o; line = t.recs.(o).line }; (* release the decl json *)
    List.iter (fun rev ->
      t.remaining.(rev) <- t.remaining.(rev) - 1;
      if t.remaining.(rev) = 0 then push t rev) t.revdeps.(o)
  let fail t o = if t.sts.(o) = Pending || t.sts.(o) = Disp then
    begin t.sts.(o) <- Failed; t.n_resolved <- t.n_resolved + 1 end
  let pending t o = t.sts.(o) = Pending
  let has_pending t = t.n_reg > t.n_resolved
  let n_reg t = t.n_reg
  let pick t = t.err
  let best t = t.best_line
  let rdy_count t = List.length t.rdy_f + List.length t.rdy_b
  (* Drain the ready queue: claimable entries (Pending, deps done, not past the best error
     line) join the batch in queue order and become Disp (never dispatched twice); the rest
     keep their queue order (the old staging semantics, one queue). *)
  let collect t =
    let q = t.rdy_f @ List.rev t.rdy_b in t.rdy_f <- []; t.rdy_b <- [];
    let keep = ref [] in let batch = ref [] in
    List.iter (fun o -> let r = t.recs.(o) in
      if t.sts.(o) = Pending && t.remaining.(o) = 0 && r.line <= t.best_line
      then begin t.sts.(o) <- Disp; batch := r :: !batch end else keep := o :: !keep) q;
    t.rdy_f <- List.rev !keep; List.rev !batch
end
