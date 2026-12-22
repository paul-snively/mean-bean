(* trim442: closure extractor for arena .ndjson exports (Part 442 tooling, OCaml+yojson).
   Keeps meta/in/il/ie/quot lines verbatim; keeps only decl lines whose own declared names
   intersect the transitive closure of the ROOT decl names.
   Reference semantics mirror bean_scanner:
     expr lines carry "ie" plus a kind:
       app{fn,arg}  lam/forallE{name,type,body}  letE{name,type,value,body}
       const{name,us}  proj{typeName,idx,struct}  bvar/sort/natVal/strVal
     decl lines: axiom/def/thm/opaque own=name, exprs=type+value (all/levelParams are name
       entries w/o own decls: levelParams are level-param names, not deps);
       quot own=name, kept unconditionally (4 primitive lines);
       inductive: whole block kept if any item name (types/ctors/recs) is closed;
         deps: item type, rec rules (ctor names own, rhs exprs).
   Usage: trim442 IN OUT ROOT_NAME_IDX... *)

let jint v = match v with `Int i -> i | `Intlit s -> int_of_string s | _ -> failwith "expected int"

let key_int o k = match o with
  | `Assoc l -> (match List.assoc_opt k l with Some v -> Some (jint v) | None -> None)
  | _ -> None

let key_assoc (o : Yojson.Safe.t) (k : string) : Yojson.Safe.t option = match o with
  | `Assoc l -> (match List.assoc_opt k l with Some (`Assoc a) -> Some (`Assoc a) | _ -> None)
  | _ -> None

let key_list (o : Yojson.Safe.t) (k : string) : Yojson.Safe.t list = match o with
  | `Assoc l -> (match List.assoc_opt k l with Some (`List xs) -> (xs : Yojson.Safe.t list) | _ -> [])
  | _ -> []

(* expr-line deps: (names, expr-idxs) *)
let expr_deps (v : Yojson.Safe.t) : int list * int list =
  let pair_ints o ks = List.filter_map (fun k -> key_int o k) ks in
  match v with
  | `Assoc l ->
      let acc = ref ([], []) in
      List.iter (fun (k, node) ->
        match k with
        | "ie" -> ()
        | "app" -> acc := (fst !acc, pair_ints node ["fn"; "arg"] @ snd !acc)
        | ("lam" | "forallE") -> acc := (fst !acc, pair_ints node ["type"; "body"] @ snd !acc)
        | "letE" -> acc := (fst !acc, pair_ints node ["type"; "value"; "body"] @ snd !acc)
        | "const" -> acc := (pair_ints node ["name"] @ fst !acc, snd !acc)
        | "proj" ->
            let n = pair_ints node ["typeName"] in
            let e = pair_ints node ["struct"] in
            acc := (n @ fst !acc, e @ snd !acc)
        | ("bvar" | "sort" | "natVal" | "strVal") -> ()
        | k -> Printf.eprintf "trim442: unhandled expr key %s\n" k) l;
      !acc
  | _ -> ([], [])

(* decl-line (non-inductive) own names + expr roots; the record is nested under the tag *)
let simple_deps (tag : string) (v : Yojson.Safe.t) : int list * int list =
  let d = match key_assoc v tag with Some d -> d | None -> failwith ("bad " ^ tag ^ " line") in
  let own = (match key_int d "name" with Some i -> [i] | None -> []) in
  let es = List.filter_map (fun k -> key_int d k) ["type"; "value"] in
  (own, es)

let inductive_items (v : Yojson.Safe.t) : (string * Yojson.Safe.t) list =
  match key_assoc v "inductive" with
  | Some blk ->
      List.concat_map (fun k ->
        List.map (fun it -> (k, it)) (key_list blk k)) ["types"; "ctors"; "recs"]
  | None -> failwith "bad inductive line"

let inductive_deps (v : Yojson.Safe.t) : int list * int list =
  let own = ref [] and es = ref [] in
  List.iter (fun (_, it) ->
      (match key_int it "name" with Some i -> own := i :: !own | None -> ());
      (match key_int it "type" with Some i -> es := i :: !es | None -> ());
      List.iter (fun r ->
          (match key_int r "ctor" with Some i -> own := i :: !own | None -> ());
          (match key_int r "rhs" with Some i -> es := i :: !es | None -> ()))
        (key_list it "rules")) (inductive_items v);
  (!own, !es)

let decl_own (tag : string) (v : Yojson.Safe.t) : int list =
  if tag = "inductive" then fst (inductive_deps v) else fst (simple_deps tag v)

let decl_roots (tag : string) (v : Yojson.Safe.t) : int list =
  if tag = "inductive" then snd (inductive_deps v) else snd (simple_deps tag v)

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
  let name_set = Hashtbl.create 65536 in
  let simple_names = Hashtbl.create 1024 in   (* bare str -> idx, for seeds like "Eq" *)
  let expr_children = Hashtbl.create 65536 in (* expr idx -> (names, exprs) *)
  let decl_by_name = Hashtbl.create 8192 in   (* name idx -> expr roots of its decl line *)
  let lines : (string * string) list ref = ref [] in (* raw line, kind *)
  let ic = open_in_bin in_path in
  let n = ref 0 in
  (try while true do
      let s = input_line ic in
      incr n;
      let v = Yojson.Safe.from_string s in
      let kind = line_kind v in
      (match kind with
      | "in" ->
          (match key_int v "in" with
          | Some i ->
              Hashtbl.add name_set i ();
              (match key_assoc v "str" with
              | Some e ->
                  let pre = (match key_int e "pre" with Some p -> p | None -> 0) in
                  if pre = 0 then
                    (match e with
                    | `Assoc l ->
                        List.iter (fun (k, sv) ->
                          match k, sv with
                          | "str", `String s -> Hashtbl.replace simple_names s i
                          | _ -> ()) l
                    | _ -> ())
              | None -> ())
          | None -> failwith "bad in")
      | "ie" ->
          (match key_int v "ie" with
          | Some i -> Hashtbl.replace expr_children i (expr_deps v)
          | None -> failwith "bad ie")
      | "thm" | "def" | "opaque" | "axiom" | "quot" | "inductive" ->
          List.iter (fun nm -> Hashtbl.replace decl_by_name nm (decl_roots kind v)) (decl_own kind v)
      | _ -> ());
      lines := (s, kind) :: !lines
    done with End_of_file -> ());
  close_in ic;
  Printf.eprintf "read %d lines; names %d exprs %d decls %d\n" !n
    (Hashtbl.length name_set) (Hashtbl.length expr_children) (Hashtbl.length decl_by_name);
  (* BFS closure: names -> their decl's expr roots -> their child names *)
  let name_closed = Hashtbl.create 4096 in
  let expr_seen = Hashtbl.create 8192 in
  (* seed: roots + "Eq" (quot lines need a genuine Eq already declared; mirror of
     bean_scanner/Lean environment ordering) *)
  let qname = ref (match Hashtbl.find_opt simple_names "Eq" with
                   | Some i -> i :: roots | None -> roots)
  and qexpr = ref [] in
  let step () =
    match !qname with
    | nm :: rest ->
        qname := rest;
        if Hashtbl.mem name_closed nm then true
        else begin
          Hashtbl.replace name_closed nm ();
          (match Hashtbl.find_opt decl_by_name nm with
          | Some rs -> List.iter (fun i -> if not (Hashtbl.mem expr_seen i) then qexpr := i :: !qexpr) rs
          | None -> ());
          true
        end
    | [] -> (match !qexpr with
        | ex :: rest ->
            qexpr := rest;
            if Hashtbl.mem expr_seen ex then true
            else begin
              Hashtbl.replace expr_seen ex ();
              (match Hashtbl.find_opt expr_children ex with
              | Some (ns, es) ->
                  List.iter (fun i ->
                    if Hashtbl.mem name_set i && not (Hashtbl.mem name_closed i) then qname := i :: !qname) ns;
                  List.iter (fun i ->
                    if Hashtbl.mem expr_children i && not (Hashtbl.mem expr_seen i) then qexpr := i :: !qexpr) es
              | None -> ());
              true
            end
        | [] -> false)
  in
  let continue = ref true in
  while !continue do continue := step () done;
  Printf.eprintf "closure: %d names %d exprs\n" (Hashtbl.length name_closed) (Hashtbl.length expr_seen);
  let oc = open_out_bin out_path in
  let kept_decl = ref 0 and kept = ref 0 in
  List.iter (fun (s, kind) ->
      let keep = match kind with
      | "thm" | "def" | "opaque" | "axiom" | "inductive" ->
          let v = Yojson.Safe.from_string s in
          let hit = List.exists (fun i -> Hashtbl.mem name_closed i) (decl_own kind v) in
          if hit then incr kept_decl;
          hit
      | _ -> true (* meta / in / il / ie / quot / other kept verbatim *)
      in
      if keep then begin output_string oc s; output_char oc '\n'; incr kept end)
    (List.rev !lines);
  close_out oc;
  Printf.eprintf "kept %d lines (%d decls)\n" !kept !kept_decl
