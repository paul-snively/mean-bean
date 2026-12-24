(* mut451: OCaml fixture-mutation probe tool (carrier law: mutation logic lives here).
   usage:
     mut451 forge    FIXTURE OUT DEFNAME DOMAINNAME LITVAL
        def body := λ _ : Const DOMAINNAME. natVal LITVAL   (closed-literal forged canonical body;
        new expr records are INSERTED BEFORE the def line — export ids must be defined before use)
     mut451 axiomize FIXTURE OUT DEFNAME
        replace the def record with an axiom record (name/type/levelParams kept, value dropped):
        the name head becomes stuck (no δ) — Lean's name-keyed fold-vs-bean-gate probe. *)
open Yojson.Safe

let member_str k v default = match v with
  | `Assoc kv -> (match List.assoc_opt k kv with Some (`String s) -> s | _ -> default) | _ -> default

let () =
  if Array.length Sys.argv < 5 then
    (prerr_endline "usage: mut451 forge|axiomize FIXTURE OUT DEFNAME [DOMAINNAME LITVAL]"; exit 2);
  let mode = Sys.argv.(1) and src = Sys.argv.(2) and dst = Sys.argv.(3) and target = Sys.argv.(4) in
  let domain = if Array.length Sys.argv > 5 then Sys.argv.(5) else target in
  let litval = if Array.length Sys.argv > 6 then int_of_string Sys.argv.(6) else 0 in
  let ic = open_in_bin src in
  let lines = ref [] in
  (try while true do lines := input_line ic :: !lines done with End_of_file -> ());
  close_in ic;
  let lines = List.rev !lines in
  (* names: id -> full dotted name, resolving the `pre` prefix chain *)
  let names = Hashtbl.create 1024 in
  List.iter (fun s ->
    match from_string s with
    | `Assoc kv -> (match List.assoc_opt "in" kv with
        | Some (`Int id) ->
            let parent = match List.assoc_opt "str" kv with
              | Some (`Assoc sk) -> (match List.assoc_opt "pre" sk with Some (`Int p) -> p | _ -> -1)
              | _ -> -1 in
            let self = member_str "str" (Option.value ~default:`Null (List.assoc_opt "str" kv)) "" in
            let pstr = try Hashtbl.find names parent with Not_found -> "" in
            Hashtbl.replace names id (if parent < 0 then self else if pstr = "" then self else pstr ^ "." ^ self)
        | _ -> ())
    | _ -> ()) lines;
  let find_name_id n =
    Hashtbl.fold (fun i s acc -> match acc with Some a -> Some a | None -> if s = n then Some i else None) names None in
  let max_ie = List.fold_left (fun acc s -> match from_string s with
    | `Assoc kv -> (match List.assoc_opt "ie" kv with Some (`Int id) -> max acc id | _ -> acc) | _ -> acc) 0 lines in
  (* locate the def line *)
  let def_line = ref (-1) in
  List.iteri (fun i s ->
    if !def_line < 0 then match from_string s with
      | `Assoc [("def", `Assoc dk)] ->
          (match List.assoc_opt "name" dk with
           | Some (`Int nid) -> if (try Hashtbl.find names nid with Not_found -> "") = target then def_line := i
           | _ -> ())
      | _ -> ()) lines;
  if !def_line < 0 then (prerr_endline ("mut451: no def named " ^ target); exit 2);
  let dom_id = match find_name_id domain with
    | Some _ -> (let rec find = function
        | [] -> None
        | s :: tl -> (match from_string s with
            | `Assoc [("const", `Assoc ck)] ->
                (match List.assoc_opt "name" ck with
                 | Some (`Int nid) -> if (try Hashtbl.find names nid with Not_found -> "") = domain
                     then (match List.assoc_opt "us" ck with Some (`List []) ->
                         (match List.assoc_opt "ie" ck with Some (`Int e) -> Some e | _ -> None) | _ -> None)
                     else None
                 | _ -> None)
            | _ -> find tl) in
        match find lines with Some e -> e | None -> max_ie + 1)
    | None -> max_ie + 1 in
  let dv = match from_string (List.nth lines !def_line) with
    | `Assoc [("def", `Assoc dk)] -> (match List.assoc_opt "value" dk with Some (`Int v) -> v | _ -> -1)
    | _ -> -1 in
  if dv < 0 then (prerr_endline "mut451: def has no value id"; exit 2);
  let thr = dv + 1 and lam = dv + 3 in
  let extra = match mode with
    | "forge" ->
        [ Printf.sprintf "{\"natVal\":\"%d\",\"ie\":%d}" litval thr;
          Printf.sprintf "{\"const\":{\"name\":%d,\"us\":[]},\"ie\":%d}"
            (match find_name_id domain with Some i -> i | None -> -1) (thr + 1);
          Printf.sprintf "{\"lam\":{\"binderInfo\":\"default\",\"body\":%d,\"name\":%d,\"type\":%d},\"ie\":%d}"
            thr 1 (thr + 1) lam ]
    | _ -> [] in
  (* expr-id spaces are strictly consecutive: inserting the forge triple at `thr` requires bumping
     every expr id >= thr by 3 everywhere (ie fields and the reference keys type/value/body/fn/arg/
     struct/rhs; name ids (name/all/ctor) and level ids (levelParams/us) are separate spaces *)
  let rec bump_json thr d j = match j with
    | `Assoc kv -> `Assoc (List.map (fun (k, v) ->
        (match k with
         | "ie" | "type" | "value" | "body" | "fn" | "arg" | "struct" | "rhs" ->
             (match v with `Int i -> if i >= thr then (k, `Int (i + d)) else (k, v) | _ -> (k, bump_json thr d v))
         | _ -> (k, bump_json thr d v))) kv)
    | `List xs -> `List (List.map (bump_json thr d) xs)
    | j -> j in
  let oc = open_out_bin dst in
  List.iteri (fun i s ->
    if i = !def_line then begin
      List.iter (fun e -> output_string oc (e ^ "\n")) extra;
      let s' = match mode with
        | "forge" ->
            (match from_string s with
             | `Assoc [("def", `Assoc dk)] ->
                 let dk' = List.map (fun (k, v) -> if k = "value" then (k, `Int lam) else (k, v))
                   (match bump_json thr 3 (`Assoc dk) with `Assoc d2 -> d2 | _ -> dk) in
                 to_string (`Assoc [("def", `Assoc dk')])
             | _ -> s)
        | "axiomize" ->
            (match from_string s with
             | `Assoc [("def", `Assoc dk)] ->
                 let keep = List.filter (fun (k, _) -> k = "name" || k = "type" || k = "levelParams") dk in
                 to_string (`Assoc [("axiom", `Assoc (("isUnsafe", `Bool false) :: keep))])
             | _ -> s)
        | "thmize" ->
            (match from_string s with
             | `Assoc [("def", `Assoc dk)] ->
                 let keep = List.filter (fun (k, _) -> k = "all" || k = "levelParams" || k = "name"
                   || k = "type" || k = "value") dk in
                 to_string (`Assoc [("thm", `Assoc keep)])
             | _ -> s)
        | _ -> s in
      output_string oc (s' ^ "\n")
    end else
      output_string oc ((match mode with
        | "forge" -> (match from_string s with
            | `Assoc _ -> to_string (bump_json thr 3 (from_string s)) | j -> to_string (bump_json thr 3 j))
        | _ -> s) ^ "\n")) lines;
  close_out oc
