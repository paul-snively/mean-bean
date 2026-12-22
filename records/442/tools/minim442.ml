(* minim442: closure minimizer with DENSE RENUMBERING for arena .ndjson exports (Part 442 tooling).

   trim442 keeps the in/il/ie streams verbatim, which preserves the original index holes and keeps
   the file at full size. bean_scanner (and the pinned 4.38 leanchecker loader) require the name,
   level and expr streams to be consecutive from 0 ("Name/Level/Expr index out of order",
   bugs/sparse-name-index), so a compact control must be re-emitted with dense indices and every
   reference remapped. This tool does that closure+renumber pass.

   Index-space contract mirrored from bean/bean_scanner.ml add_name/add_level/add_expr + the
   decl lines:
     name refs : pre, param, name, all, levelParams, typeName, induct, ctor
     level refs : us, succ, max, imax, and an expr line's "sort" payload
     expr refs  : fn, arg, type, body, value, struct, rhs
   Non-index ints (bvar idx, proj idx, cidx, num*, num(i)) are passed through untouched.

   Usage: minim442 IN OUT ROOT_NAME_IDX...   (the bare name "Eq" is always seeded: bean and Lean
   both need a genuine single-ctor Eq declared before the four primitive quotient lines.) *)

let jint v = match v with `Int i -> i | `Intlit s -> int_of_string s
  | _ -> failwith ("expected int, got " ^ Yojson.Safe.to_string v)

let key_int o k = match o with
  | `Assoc l -> (match List.assoc_opt k l with Some v -> Some (jint v) | None -> None)
  | _ -> None

let key_ints (o : Yojson.Safe.t) (k : string) : int list = match o with
  | `Assoc l ->
      (match List.assoc_opt k l with
       | Some (`List xs) ->
           List.filter_map (fun x -> match x with `Int _ | `Intlit _ -> Some (jint x) | _ -> None) xs
       | Some v -> (match v with `Int _ | `Intlit _ -> [jint v] | _ -> [])
       | None -> [])
  | _ -> []

(* several keys, concatenated *)
let kis (o : Yojson.Safe.t) (ks : string list) : int list = List.concat_map (key_ints o) ks

let key_assoc (o : Yojson.Safe.t) (k : string) : Yojson.Safe.t option = match o with
  | `Assoc l -> (match List.assoc_opt k l with Some (`Assoc a) -> Some (`Assoc a) | _ -> None)
  | _ -> None

let key_list (o : Yojson.Safe.t) (k : string) : Yojson.Safe.t list = match o with
  | `Assoc l -> (match List.assoc_opt k l with Some (`List xs) -> (xs : Yojson.Safe.t list) | _ -> [])
  | _ -> []

let name_keys = ["pre"; "param"; "name"; "all"; "levelParams"; "typeName"; "induct"; "ctor"; "ctors"]
let level_keys = ["us"; "succ"; "max"; "imax"]
let expr_keys  = ["fn"; "arg"; "type"; "body"; "value"; "struct"; "rhs"]

(* per-expr-line deps: (names, levels, exprs) *)
let expr_deps (v : Yojson.Safe.t) : int list * int list * int list =
  match v with
  | `Assoc l ->
      let ns = ref [] and lv = ref [] and es = ref [] in
      let add_ns xs = ns := xs @ !ns in let add_ls xs = lv := xs @ !lv in let add_es xs = es := xs @ !es in
      List.iter (fun (k, (node : Yojson.Safe.t)) ->
        match k with
        | "ie" -> ()
        | "app" -> add_es (kis node ["fn"; "arg"])
        | ("lam" | "forallE") -> add_ns (key_ints node "name"); add_es (kis node ["type"; "body"])
        | "letE" -> add_ns (key_ints node "name"); add_es (kis node ["type"; "value"; "body"])
        | "const" -> add_ns (key_ints node "name"); add_ls (key_ints node "us")
        | "proj" -> add_ns (key_ints node "typeName"); add_es (key_ints node "struct")
        | "sort" -> add_ls [jint node]
        | ("bvar" | "natVal" | "strVal") -> ()
        | k -> Printf.eprintf "minim442: unhandled expr key %s\n" k) l;
      (!ns, !lv, !es)
  | _ -> ([], [], [])

(* decl-line deps: (own names [name + all], extra names [levelParams + inductive ctor/induct], exprs) *)
let decl_deps (tag : string) (v : Yojson.Safe.t) : int list * int list * int list =
  let d = match key_assoc v tag with Some d -> d | None -> failwith ("bad " ^ tag ^ " line") in
  let own = (match key_int d "name" with Some i -> [i] | None -> []) @ key_ints d "all" in
  let extra = key_ints d "levelParams" in
  let es = kis d ["type"; "value"] in
  if tag <> "inductive" then (own, extra, es)
  else begin
    let items = List.concat_map (fun k ->
        List.map (fun it -> (k, it)) (key_list d k)) ["types"; "ctors"; "recs"] in
    let own2 = ref own and extra2 = ref extra and es2 = ref es in
    List.iter (fun (_, it) ->
        (match key_int it "name" with Some i -> own2 := i :: !own2 | None -> ());
        (match key_int it "induct" with Some i -> extra2 := i :: !extra2 | None -> ());
        (match key_int it "type" with Some i -> es2 := i :: !es2 | None -> ());
        extra2 := key_ints it "levelParams" @ key_ints it "ctors" @ !extra2;
        List.iter (fun r ->
            (match key_int r "ctor" with Some i -> extra2 := i :: !extra2 | None -> ());
            (match key_int r "rhs" with Some i -> es2 := i :: !es2 | None -> ()))
          (key_list it "rules")) items;
    (!own2, !extra2, !es2)
  end

(* il-line deps: (names, levels) *)
let level_deps (v : Yojson.Safe.t) : int list * int list =
  let ns = ref [] and ls = ref [] in
  List.iter (fun (k, (node : Yojson.Safe.t)) ->
    match k with
    | "il" -> ()
    | "param" -> ns := jint node :: !ns
    | ("succ" | "max" | "imax") -> ls := (key_ints v k) @ !ls
    | k -> Printf.eprintf "minim442: unhandled level key %s\n" k) (match v with `Assoc l -> l | _ -> []);
  (!ns, !ls)

let line_kind (v : Yojson.Safe.t) : string = match v with
  | `Assoc l ->
      let ks = List.map fst l in
      if List.mem "ie" ks then "ie"
      else if List.mem "in" ks then "in"
      else if List.mem "il" ks then "il"
      else if List.mem "meta" ks then "meta"
      else
        let decl_tags = ["thm"; "def"; "opaque"; "axiom"; "quot"; "inductive"] in
        (match List.filter (fun k -> List.mem k decl_tags) ks with
        | k :: _ -> k
        | [] -> "other")
  | _ -> "other"

let () =
  let in_path = Sys.argv.(1) in
  let out_path = Sys.argv.(2) in
  let roots = List.init (Array.length Sys.argv - 3) (fun i -> int_of_string Sys.argv.(i + 3)) in
  let name_parent = Hashtbl.create 65536 in
  let bare_names = Hashtbl.create 1024 in
  let expr_children = Hashtbl.create 65536 in
  let lvl_children = Hashtbl.create 1024 in
  let decl_lines = Hashtbl.create 16384 in   (* line idx -> (tag, own, extra, exprs) *)
  let decl_by_name = Hashtbl.create 8192 in  (* own name -> line idx list *)
  let ic = open_in_bin in_path in
  let buf = ref [] in
  let n = ref 0 in
  (try while true do
      let s = input_line ic in
      let i = !n in incr n;
      let v = Yojson.Safe.from_string s in
      let kind = line_kind v in
      (match kind with
      | "in" ->
          let id = (match key_int v "in" with Some i -> i | None -> failwith "bad in") in
          let pay = (match key_assoc v "str" with Some e -> e | None ->
            match key_assoc v "num" with Some e -> e | None -> failwith "bad name payload") in
          (match key_int pay "pre" with
           | Some p when p <> 0 -> Hashtbl.replace name_parent id p | _ -> ());
          if key_int pay "pre" = Some 0 then
            (match pay with
             | `Assoc l ->
                 List.iter (fun (k, sv) -> match k, sv with
                   | "str", `String nm -> Hashtbl.replace bare_names nm id
                   | _ -> ()) l
             | _ -> ())
      | "il" ->
          let id = (match key_int v "il" with Some i -> i | None -> failwith "bad il") in
          Hashtbl.replace lvl_children id (level_deps v)
      | "ie" ->
          let id = (match key_int v "ie" with Some i -> i | None -> failwith "bad ie") in
          Hashtbl.replace expr_children id (expr_deps v)
      | ("thm" | "def" | "opaque" | "axiom" | "quot" | "inductive") ->
          let own, extra, es = decl_deps kind v in
          Hashtbl.replace decl_lines i (kind, own, extra, es);
          List.iter (fun nm ->
            if not (List.mem i (Hashtbl.find_opt decl_by_name nm |> Option.value ~default:[]))
            then Hashtbl.replace decl_by_name nm (i :: (Hashtbl.find_opt decl_by_name nm |> Option.value ~default:[])))
            own
      | _ -> ());
      buf := (s, kind) :: !buf
    done with End_of_file -> ());
  close_in ic;
  let lines = Array.of_list (List.rev !buf) in
  Printf.eprintf "read %d lines; names %d levels %d exprs %d decl-lines %d\n" !n
    (Hashtbl.length name_parent + Hashtbl.length bare_names) (Hashtbl.length lvl_children)
    (Hashtbl.length expr_children) (Hashtbl.length decl_lines);
  (* closure fixpoint over names, exprs, levels and decl lines *)
  let keep_name = Hashtbl.create 4096 in
  let keep_expr = Hashtbl.create 8192 in
  let keep_level = Hashtbl.create 256 in
  let keep_line = Hashtbl.create 1024 in
  let qname = ref (match Hashtbl.find_opt bare_names "Eq" with Some i -> i :: roots | None -> roots) in
  let qexpr = ref [] and qlevel = ref [] in
  let add_expr i = if not (Hashtbl.mem keep_expr i) then qexpr := i :: !qexpr in
  let add_level i = if not (Hashtbl.mem keep_level i) then qlevel := i :: !qlevel in
  let add_name i = if not (Hashtbl.mem keep_name i) then qname := i :: !qname in
  let add_line i =
    if not (Hashtbl.mem keep_line i) then begin
      Hashtbl.replace keep_line i ();
      match Hashtbl.find_opt decl_lines i with
      | Some (_, own, extra, es) ->
          List.iter add_name own; List.iter add_name extra; List.iter add_expr es
      | None -> ()
    end in
  let rec drain () =
    match !qname with
    | nm :: rest ->
        qname := rest;
        if Hashtbl.mem keep_name nm then drain ()
        else begin
          Hashtbl.replace keep_name nm ();
          (match Hashtbl.find_opt name_parent nm with Some p -> add_name p | None -> ());
          (match Hashtbl.find_opt decl_by_name nm with Some ls -> List.iter add_line ls | None -> ());
          drain ()
        end
    | [] ->
        match !qexpr with
        | ex :: rest ->
            qexpr := rest;
            if Hashtbl.mem keep_expr ex then drain ()
            else begin
              Hashtbl.replace keep_expr ex ();
              (match Hashtbl.find_opt expr_children ex with
               | Some (ns, ls, es) -> List.iter add_name ns; List.iter add_level ls; List.iter add_expr es
               | None -> ());
              drain ()
            end
        | [] ->
            match !qlevel with
            | lv :: rest ->
                qlevel := rest;
                if Hashtbl.mem keep_level lv then drain ()
                else begin
                  Hashtbl.replace keep_level lv ();
                  (match Hashtbl.find_opt lvl_children lv with
                   | Some (ns, ls) -> List.iter add_name ns; List.iter add_level ls
                   | None -> ());
                  drain ()
                end
            | [] -> ()
  in
  drain ();
  Printf.eprintf "closure: names %d levels %d exprs %d decl-lines %d\n"
    (Hashtbl.length keep_name) (Hashtbl.length keep_level) (Hashtbl.length keep_expr)
    (Hashtbl.length keep_line);
  (* dense re-emission with reference remapping *)
  let map_name = Hashtbl.create 4096 and map_level = Hashtbl.create 256 and map_expr = Hashtbl.create 8192 in
  let miss tbl what k line =
    Printf.eprintf "minim442: unmapped %s ref %d on line %d\n" what k line; exit 2 in
  let mname k line = match Hashtbl.find_opt map_name k with Some j -> j | None -> miss map_name "name" k line in
  let mlevel k line = match Hashtbl.find_opt map_level k with Some j -> j | None -> miss map_level "level" k line in
  let mexpr k line = match Hashtbl.find_opt map_expr k with Some j -> j | None -> miss map_expr "expr" k line in
  let ints_only xs = List.for_all (fun x -> match x with `Int _ | `Intlit _ -> true | _ -> false) xs in
  let line_no = ref 0 in
  let rec walk_node (v : Yojson.Safe.t) =
    match v with
    | `Assoc l -> `Assoc (List.map (fun (k, x) -> (k, walk_field k x)) l)
    | `List xs -> `List (List.map walk_node xs)
    | _ -> v
  and walk_field k v =
    if List.mem k name_keys then match v with
      | `Int _ | `Intlit _ -> `Int (mname (jint v) !line_no)
      | `List xs when ints_only xs -> `List (List.map (fun x -> `Int (mname (jint x) !line_no)) xs)
      | _ -> walk_node v
    else if List.mem k level_keys then match v with
      | `Int _ | `Intlit _ -> `Int (mlevel (jint v) !line_no)
      | `List xs when ints_only xs -> `List (List.map (fun x -> `Int (mlevel (jint x) !line_no)) xs)
      | _ -> walk_node v
    else if List.mem k expr_keys then match v with
      | `Int _ | `Intlit _ -> `Int (mexpr (jint v) !line_no)
      | _ -> walk_node v
    else walk_node v
  in
  let oc = open_out_bin out_path in
  (* bean_scanner (line 145) reserves name 0 = "" and level 0 = Level.zero and starts its streams
     at ni = 1, li = 1, ei = 0; the compacted export must use the same reserved slots. *)
  let ni = ref 1 and li = ref 1 and ei = ref 0 in
  Hashtbl.replace map_name 0 0; Hashtbl.replace map_level 0 0;
  let kept = ref 0 and kept_decl = ref 0 in
  let emit v = output_string oc (Yojson.Safe.to_string v); output_char oc '\n'; incr kept in
  (* rebuild one line's assoc list, replacing the stream key with the dense index and
     remapping every index-carrying payload key *)
  let rebuild lineno skey kind stream_new v =
    line_no := lineno;
    match v with
    | `Assoc l ->
        `Assoc (List.map (fun (k, (node : Yojson.Safe.t)) ->
            if k = skey then (k, `Int stream_new)
            else if k = "sort" && kind = "ie" then (k, `Int (mlevel (jint node) lineno))
            else (k, walk_field k node)) l)
    | _ -> assert false in
  Array.iteri (fun i (s, kind) ->
    match kind with
    | "meta" | "other" -> output_string oc s; output_char oc '\n'; incr kept
    | "in" ->
        let v = Yojson.Safe.from_string s in
        let k = (match key_int v "in" with Some i -> i | None -> failwith "bad in") in
        if Hashtbl.mem keep_name k then begin
          Hashtbl.replace map_name k !ni; emit (rebuild i "in" kind !ni v); incr ni
        end
    | "il" ->
        let v = Yojson.Safe.from_string s in
        let k = (match key_int v "il" with Some i -> i | None -> failwith "bad il") in
        if Hashtbl.mem keep_level k then begin
          Hashtbl.replace map_level k !li; emit (rebuild i "il" kind !li v); incr li
        end
    | "ie" ->
        let v = Yojson.Safe.from_string s in
        let k = (match key_int v "ie" with Some i -> i | None -> failwith "bad ie") in
        if Hashtbl.mem keep_expr k then begin
          Hashtbl.replace map_expr k !ei; emit (rebuild i "ie" kind !ei v); incr ei
        end
    | ("thm" | "def" | "opaque" | "axiom" | "quot" | "inductive") ->
        if Hashtbl.mem keep_line i then begin
          incr kept_decl; line_no := i; emit (walk_node (Yojson.Safe.from_string s)) end)
    lines;
  close_out oc;
  Printf.eprintf "emitted %d lines (%d decls): names %d levels %d exprs %d\n"
    !kept !kept_decl !ni !li !ei
