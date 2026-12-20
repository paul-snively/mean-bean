(* diagrec.ml — recursor-mismatch triage: run bean's scanner on a fixture,
   stop at the first declined line, re-add that inductive block WITHOUT its
   recs, synthesize the kernel's own recursor type, and diff it against the
   export's declared recursor type. Dev diagnostic only; not a test. *)

module TB = Bean_backend.Bean_backend
module S = Bean_scanner.Scan (TB)
module K = Kernel.Make (TB)

let rec lvl l =
  match TB.level_view l with
  | TB.LZero -> "0" | TB.LSucc x -> "↑(" ^ lvl x ^ ")"
  | TB.LParam n -> n | TB.LMax (a, b) -> "max(" ^ lvl a ^ "," ^ lvl b ^ ")"
  | TB.LIMax (a, b) -> "imax(" ^ lvl a ^ "," ^ lvl b ^ ")"

let pp_expr e =
  let rec go d e =
    if d > 40 then "…"
    else
      match TB.view e with
      | TB.BVar k -> "BVar " ^ string_of_int k
      | TB.FVar (id, nm, _) -> "FVar " ^ string_of_int id ^ "(" ^ nm ^ ")"
      | TB.Sort l -> "Sort(" ^ lvl l ^ ")"
      | TB.Const (n, []) -> n
      | TB.Const (n, ls) -> n ^ "{lv" ^ string_of_int (List.length ls) ^ "}"
      | TB.App (f, a) -> "(" ^ go (d + 1) f ^ " " ^ go (d + 1) a ^ ")"
      | TB.Lam (n, ty, bd) -> "(lam " ^ n ^ ": " ^ go (d + 1) ty ^ ". " ^ go (d + 1) bd ^ ")"
      | TB.Pi (n, dom, cod) -> "(pi " ^ n ^ ": " ^ go (d + 1) dom ^ ". " ^ go (d + 1) cod ^ ")"
      | TB.Let (n, _, v, bd) -> "(let " ^ n ^ " = " ^ go (d + 1) v ^ " in " ^ go (d + 1) bd ^ ")"
      | TB.Proj (sn, i, e') -> sn ^ "." ^ string_of_int i ^ " " ^ go (d + 1) e'
      | TB.Other _ -> "Other"
  in
  go 0 e

let () =
  let path = Sys.argv.(1) in
  let sc = S.create () in
  let ch = open_in path in
  let lineno = ref 0 in
  let stop = ref None in
  (try
     while true do
       let line = input_line ch in
       incr lineno;
       try S.process sc line with e -> stop := Some (line, e); raise Exit
     done
   with Exit -> ());
  match !stop with
  | None -> print_endline "no decline: fixture ingests cleanly"
  | Some (line, e) ->
      Printf.printf "declined at line %d: %s\n\n" !lineno (Printexc.to_string e);
      let open Bean_scanner in
      match parse_json line with
      | Jobj o -> begin
          match List.assoc_opt "inductive" o with
          | None -> print_endline "(decline is not on an inductive record)"
          | Some (Jobj io) ->
              let fld_of k r = try List.assoc k r with Not_found -> Jstr "" in
              let nm r k =
                try S.IM.find (jnum (fld_of k r)) !(sc.names)
                with Not_found -> "<name?>" in
              let ty r =
                try S.IM.find (jnum (fld_of "type" r)) !(sc.exprs)
                with Not_found -> assert false in
              let stripped = Jobj (List.map (fun (k, v) ->
                  if k = "recs" then (k, Jarr []) else (k, v)) io) in
              (try S.handle_ind sc stripped with e ->
                  Printf.printf "re-ingest without recs failed: %s\n" (Printexc.to_string e));
              (* eliminator probe: bean's own elim-level decision, field by field *)
              List.iter
                (fun r -> match r with
                  | Jobj ro ->
                      (match jarr (List.assoc "all" ro) with
                       | x :: _ ->
                           let ind = (try S.IM.find (jnum x) !(sc.names) with Not_found -> "?") in
                           (match K.Env.lookup sc.env ind with
                            | Some (K.Decl.Inductive i) ->
                                let _pdoms, ps, _idoms, _ixs, result = K.ind_telescope sc.env i in
                                Printf.printf "%s: np=%d ni=%d nc=%d result=%s is_not_zero=%b\n"
                                  ind i.K.Decl.n_params i.K.Decl.n_indices
                                  (Array.length i.K.Decl.ctors) (lvl result)
                                  (K.is_not_zero result);
                                let cdatas = Array.map
                                    (fun c -> K.open_telescope sc.env c.K.Decl.ctor_type ps)
                                  i.K.Decl.ctors in
                                Printf.printf "eliminator says: %s\n"
                                  (match K.eliminator sc.env i result with
                                   | `Zero -> "Zero" | `Param -> "Param");
                                Array.iteri
                                  (fun j (_doms, vars, flds) ->
                                    Printf.printf "ctor%d fields %d:\n" j (List.length flds);
                                    List.iter
                                      (fun (dom, v) ->
                                        let s = (try K.as_sort sc.env (K.infer sc.env false [] dom)
                                                 with e -> Printf.printf "  infer failure: %s\n" (Printexc.to_string e); K.Level.zero) in
                                        Printf.printf "  dom sort=%s is_zero=%b\n" (lvl s) (K.Level.is_zero s);
                                        ignore (dom, vars, v))
                                      flds)
                                  cdatas
                            | _ -> ())
                       | [] -> ())
                  | _ -> ())
                (match List.assoc_opt "recs" io with Some (Jarr rs) -> rs | _ -> []);
              List.iter
                (fun r -> match r with
                  | Jobj ro ->
                      let rname = nm ro "name" in
                      let lps = List.map (fun id ->
                          try S.IM.find (jnum id) !(sc.names) with Not_found -> "?")
                        (jarr (fld_of "levelParams" ro)) in
                      Printf.printf "%s export   lvls [%s]\n  type: %s\n"
                        rname (String.concat ", " lps) (pp_expr (ty ro));
                      (match jarr (fld_of "all" ro) with
                       | x :: _ ->
                           let ind = (try S.IM.find (jnum x) !(sc.names) with Not_found -> "?") in
                           (match K.Env.lookup sc.env ind with
                            | Some (K.Decl.Inductive i) ->
                                let s = K.synth_recursor sc.env ind i in
                                Printf.printf "%s kernel    lvls [%s]\n  type: %s\n"
                                  rname (String.concat ", " s.K.Decl.levels) (pp_expr s.K.Decl.ty);
                                Printf.printf "defeq synth/export: %b\n\n"
                                  (K.is_def_eq sc.env s.K.Decl.ty (ty ro))
                            | _ -> Printf.printf "(ind %s not in env)\n\n" ind)
                       | [] -> ())
                  | _ -> ())
                (match List.assoc_opt "recs" io with Some (Jarr rs) -> rs | _ -> [])
          | _ -> print_endline "(inductive key not an object)"
        end
      | _ -> print_endline "(not an object line)"
