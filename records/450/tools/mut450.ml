(* mut450: OCaml fixture-mutation probe tool (carrier law: mutation logic lives here).
   usage: mut450 FIXTURE OUT LINENO RECIDX FIELD VALUE
   Rewrites FIELD (int-valued) of the RECIDX-th recursor in the inductive block at line LINENO. *)
let patch_rec r ridx field value =
  let ik = Yojson.Safe.Util.member "inductive" r in
  match ik with
  | `Assoc ikv ->
      let recs = match List.assoc_opt "recs" ikv with Some v -> v | None -> `Null in
      (match recs with
       | `List rs when ridx < List.length rs ->
           let patch_one x =
             match x with
             | `Assoc rk -> `Assoc (List.map (fun (k, v) -> if k = field then (k, `Int value) else (k, v)) rk)
             | x -> x
           in
           let rs' = List.mapi (fun i x -> if i = ridx then patch_one x else x) rs in
           let ik' = `Assoc (List.map (fun (k, v) -> if k = "recs" then (k, `List rs') else (k, v)) ikv) in
           `Assoc [("inductive", ik')]
       | _ -> r)
  | _ -> r
let () =
  if Array.length Sys.argv < 7 then
    (prerr_endline "usage: mut450 FIXTURE OUT LINENO RECIDX FIELD VALUE"; exit 2);
  let src = Sys.argv.(1) and dst = Sys.argv.(2) in
  let line = int_of_string Sys.argv.(3) in
  let ridx = int_of_string Sys.argv.(4) in
  let field = Sys.argv.(5) and value = int_of_string Sys.argv.(6) in
  let ic = open_in_bin src and oc = open_out_bin dst in
  let rec go n =
    match input_line ic with
    | s ->
        let s' = if n <> line then s else Yojson.Safe.to_string (patch_rec (Yojson.Safe.from_string s) ridx field value) in
        output_string oc (s' ^ "\n"); go (n + 1)
    | exception End_of_file -> ()
  in
  go 1; close_in ic; close_out oc
