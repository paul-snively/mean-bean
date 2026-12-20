(* debug: replay 063_boolRec through the scanner, then probe the value *)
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
    | B.Const (n, us) ->
        n ^ ".{" ^ String.concat "," (List.map dump_lvl us) ^ "}"
    | B.App (f, a) -> Printf.sprintf "(%s %s)" (go f) (go a)
    | B.Lam (n, d, b) -> Printf.sprintf "lam %s : %s. %s" n (go d) (go b)
    | B.Pi (n, d, c) -> Printf.sprintf "pi %s : %s. %s" n (go d) (go c)
    | B.Let _ -> "let"
    | B.Proj _ -> "proj"
    | B.Other _ -> "other"
  in
  go e

let try_infer env ctx label e =
  (try
     let t = K.infer env false ctx e in
     Printf.printf "infer %s = %s\n%!" label (dump t);
     Some t
   with Kernel.TypeError m ->
     Printf.printf "infer %s RAISED: %s\n%!" label m;
     None)

let main () =
  let ic = open_in "tests/corpora/arena/good/tutorial/063_boolRec.ndjson" in
  let sc = S.create () in
  let lineno = ref 0 in
  let rec loop () =
    match input_line ic with
    | line ->
        incr lineno;
        if !lineno <> 53 && line <> "" then begin
          (try S.process sc line with
           | ex -> Printf.printf "line %d scanner raised: %s\n%!" !lineno
               (Printexc.to_string ex))
        end;
        loop ()
    | exception End_of_file -> ()
  in
  loop ();
  let g id = S.IM.find id !(sc.exprs) in
  List.iter (fun id -> Printf.printf "ie%d = %s\n%!" id (dump (g id)))
    [15; 23; 24; 25; 26; 27; 31];
  (* value31 binder domains as ctx, innermost first: lam16 (mot) lam8 lam9 lam7 *)
  let ctx = [g 1; g 9; g 6; g 3] in
  List.iteri (fun i d -> Printf.printf "ctx[%d] = %s\n%!" i (dump d)) ctx;
  ignore (try_infer sc.env [] "value31" (g 31));
  (match try_infer sc.env ctx "ie23 (Bool.rec.{u})" (g 23) with
   | Some t23 -> begin
       (match B.view (K.whnf sc.env t23) with
        | B.Pi (n, dom, _) ->
            Printf.printf "rec pi: %s : %s. ...\n%!" n (dump dom);
            (match try_infer sc.env ctx "motive arg (bvar3)" (B.mk_bvar 3) with
             | Some ta ->
                 Printf.printf "arg type = %s ; defeq = %b\n%!" (dump ta)
                   (K.is_def_eq sc.env ta dom)
             | None -> ())
        | _ -> Printf.printf "ie23 whnf not a pi: %s\n%!"
            (dump (K.whnf sc.env t23)))
     end
   | None -> ());
  ignore (try_infer sc.env ctx "ie24" (g 24));
  ignore (try_infer sc.env ctx "ie25" (g 25))

let () = main ()
