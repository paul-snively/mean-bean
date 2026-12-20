(* defdebug FILE LINE — replay the fixture before LINE, then check the
   declaration on that line, dumping declared type, inferred body type,
   and the defeq verdict. Debug-only; not part of the audited footprint. *)
module B = Bean_backend.Bean_backend
module S = Bean_scanner.Scan (B)
module K = S.K

let rec dump_lvl l =
  match B.level_view l with
  | B.LZero -> "0"
  | B.LSucc x -> "succ(" ^ dump_lvl x ^ ")"
  | B.LMax (a, b) -> "max(" ^ dump_lvl a ^ "," ^ dump_lvl b ^ ")"
  | B.LIMax (a, b) -> "imax(" ^ dump_lvl a ^ "," ^ dump_lvl b ^ ")"
  | B.LParam p -> "param " ^ p

let dump e =
  let rec go e =
    match B.view e with
    | B.BVar k -> Printf.sprintf "bvar%d" k
    | B.FVar (i, n, _) -> Printf.sprintf "fvar%d %s" i n
    | B.Sort l -> "Sort " ^ dump_lvl l
    | B.Const (n, us) -> n ^ ".{" ^ String.concat "," (List.map dump_lvl us) ^ "}"
    | B.App (f, a) -> Printf.sprintf "(%s %s)" (go f) (go a)
    | B.Lam (n, d, b) -> Printf.sprintf "lam %s : %s. %s" n (go d) (go b)
    | B.Pi (n, d, c) -> Printf.sprintf "pi %s : %s. %s" n (go d) (go c)
    | B.Let (n, t, v, b) ->
        Printf.sprintf "let %s : %s = %s. %s" n (go t) (go v) (go b)
    | B.Proj (n, i, s) -> Printf.sprintf "proj[%d](%s)@%s" i n (go s)
    | B.Other _ -> "other"
  in
  go e

(* re-walk the value, replicating infer's binder scoping + application rule,
   to localize which argument/domain pair fails defeq *)
let rec check_apps env ctx e =
  match B.view e with
  | B.Lam (_, d, b) ->
      let v = K.mk_fvar (K.fresh_id ()) "x" d in
      check_apps env (v :: ctx) (K.abstract_fvar b (K.fv_id v))
  | B.Pi _ -> ()
  | B.App (f, a) ->
      check_apps env ctx f;
      check_apps env ctx a;
      (try
         let tf = K.whnf env (K.infer env false ctx f) in
         (match K.as_pi env tf with
         | (_, dom, _) ->
             let ta = K.infer env false ctx a in
             if not (K.is_def_eq env ta dom) then
               Printf.printf "APP FAIL@\n  f   = %s\n  a   = %s\n  ta  = %s\n  dom = %s\n" (dump f)
                 (dump a) (dump ta) (dump dom)
         | exception _ -> Printf.printf "APP NON-PI: %s : %s\n" (dump f) (dump tf))
       with ex -> Printf.printf "APP INFER FAIL (%s): %s\n" (Printexc.to_string ex) (dump f))
  | _ -> ()

let () =
  let file = Sys.argv.(1) and target = int_of_string Sys.argv.(2) in
  let ic = open_in file in
  let sc = S.create () in
  let lineno = ref 0 in
  let target_line = ref "" in
  let rec loop () =
    match input_line ic with
    | line ->
        incr lineno;
        if !lineno = target then target_line := line
        else if line <> "" then
          (try S.process sc line with
           | ex -> Printf.printf "line %d raised: %s\n%!" !lineno
               (Printexc.to_string ex));
        loop ()
    | exception End_of_file -> ()
  in
  loop ();
  let json = Bean_scanner.parse_json !target_line in
  let key =
    List.find (fun k -> Bean_scanner.assoc k json <> None)
      ["axiom"; "def"; "thm"; "opaque"]
  in
  let o = Option.get (Bean_scanner.assoc key json) in
  let g id = S.IM.find id !(sc.exprs) in
  let ty_id = Bean_scanner.jnum (Bean_scanner.fld "type" o) in
  let val_id =
    (match Bean_scanner.assoc "value" o with
     | Some v -> Some (Bean_scanner.jnum v) | None -> None)
  in
  Printf.printf "decl type (ie%d) = %s\n%!" ty_id (dump (g ty_id));
  check_apps sc.env [] (g ty_id);
  (match val_id with
   | None -> ()
   | Some vid ->
       Printf.printf "value (ie%d) = %s\n%!" vid (dump (g vid));
       (try
          let tb = K.infer sc.env false [] (g vid) in
          Printf.printf "inferred    = %s\n%!" (dump tb);
          check_apps sc.env [] (g vid);
          Printf.printf "defeq       = %b\n%!" (K.is_def_eq sc.env tb (g ty_id))
        with Kernel.TypeError m -> Printf.printf "infer raised: %s\n%!" m));
  ()
