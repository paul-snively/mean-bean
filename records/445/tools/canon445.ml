(* canon443: prelude-canonicality census tool (Part 443 / P-441v diagnostic; NOT part of any
   verifier's audited footprint). Decodes an arena .ndjson export and prints, for every declaration
   whose FULL name matches a target, the declaration kind, level params, hints, type tree and value
   tree with names resolved — the ground truth for what a canonical prelude declaration looks like in
   the pinned 4.38.0-rc1 export (init-prelude.ndjson) and how each bad-prelude/* mutant deviates.

   Streams/keys mirror bean/bean_scanner.ml: name lines {"in":i,"str":{pre,str}}; level keys
   zero/succ/max/imax; expr keys bvar/sort/const/app/lam/forallE/letE/proj/natVal/strVal; decl lines
   axiom/def/thm/opaque/quot/inductive (types + ctors blocks).

   Usage: canon443 IN.ndjson [NAMES...]  — a NAME matches exactly, or as a prefix when suffixed with
   '*' (e.g. 'Nat.*'). No NAME = summarize every declaration. *)

let jint v = match v with `Int i -> i | `Intlit s -> int_of_string s | _ -> -1
let kget o k = match o with
  | `Assoc l -> (match List.assoc_opt k l with Some v -> Some v | None -> None) | _ -> None
let kint o k = match kget o k with Some v -> Some (jint v) | None -> None
let kstr o k = match kget o k with Some (`String s) -> Some s | _ -> None
let klist o k = match o with
  | `Assoc l -> (match List.assoc_opt k l with Some (`List xs) -> xs | _ -> []) | _ -> []
let kelems o = match o with `Assoc l -> l | _ -> []
let has k o = match o with `Assoc l -> List.mem_assoc k l | _ -> false

type env = {
  names : (int, string) Hashtbl.t;
  lvls  : (int, string) Hashtbl.t;
  exprs : (int, Yojson.Safe.t) Hashtbl.t;
  decls : (string * Yojson.Safe.t) list ref;
  recs  : (int, string list) Hashtbl.t;   (* recursor summaries by covered inductive name id *)
}
let create () = { names = Hashtbl.create 64; lvls = Hashtbl.create 64;
                  exprs = Hashtbl.create 64; decls = ref []; recs = Hashtbl.create 16 }

let full e id = match Hashtbl.find_opt e.names id with Some s -> s | None -> "?" ^ string_of_int id

let rec level_render e (v : Yojson.Safe.t) : string = match v with
  | `Assoc l ->
      (match kelems (`Assoc l) with
        | [("zero", _)] -> "0"
        | [("succ", u)] -> "succ(" ^ level_render e u ^ ")"
        | [("imax", u)] -> "imax(" ^ level_render e u ^ ")"
        | [("max", `List xs)] -> "max(" ^ String.concat ", " (List.map (level_render e) xs) ^ ")"
        | [("max", u)] -> "max(" ^ level_render e u ^ ")"
        | _ -> "?lvl")
  | `Int i -> if i = 0 then "0" else (match Hashtbl.find_opt e.lvls i with Some s -> s | None -> "?" ^ string_of_int i)
  | `Intlit s -> level_render e (`Int (int_of_string s))
  | _ -> "?"

let eid p k = match kint p k with Some i -> i | None -> -1

let atom e (p : Yojson.Safe.t) = match kelems p with
  | [("bvar", v)] -> Some ("#" ^ string_of_int (jint v))
  | [("sort", v)] -> Some ("Sort " ^ level_render e v)
  | [("natVal", `String s)] -> Some ("lit " ^ s)
  | [("strVal", `String s)] -> Some ("str \"" ^ s ^ "\"")
  | [("const", c)] ->
      Some (full e (eid c "name")
            ^ (let us = List.map (level_render e) (klist c "us") in
               if us = [] then "" else "{" ^ String.concat "," us ^ "}"))
  | _ -> None

let rec node e depth id =
  if id < 0 then "??" else if depth < 0 then "…" else
  match Hashtbl.find_opt e.exprs id with
  | None -> "?" ^ string_of_int id
  | Some p ->
      (match atom e p with
        | Some s -> s
        | None ->
            let l = kelems p in
            if List.mem_assoc "app" l then begin
              let a = List.assoc "app" l in
              let spine = ref [] in
              let rec walk acc cur =
                match Hashtbl.find_opt e.exprs cur with
                | Some (`Assoc q) when List.mem_assoc "app" q ->
                    let aa = List.assoc "app" q in
                    walk (eid aa "arg" :: acc) (eid aa "fn")
                | _ -> (cur, acc) in
              let (h, args) = walk [] id in
              let hd = (match Hashtbl.find_opt e.exprs h with
                        | Some q -> node e (depth - 1) h | None -> "?none") in
              hd ^ " [" ^ String.concat " , " (List.map (node e (depth - 1)) args) ^ "]" end
            else if List.mem_assoc "lam" l || List.mem_assoc "forallE" l then
              let b = List.assoc (if List.mem_assoc "lam" l then "lam" else "forallE") l in
              (if List.mem_assoc "lam" l then "λ" else "Π")
              ^ full e (eid b "name") ^ " : " ^ node e (depth - 1) (eid b "type")
              ^ ". " ^ node e (depth - 1) (eid b "body")
            else if List.mem_assoc "letE" l then
              let b = List.assoc "letE" l in
              "let " ^ full e (eid b "name") ^ " := " ^ node e (depth - 1) (eid b "value")
              ^ " in " ^ node e (depth - 1) (eid b "body")
            else if List.mem_assoc "proj" l then
              let p' = List.assoc "proj" l in
              "(" ^ node e (depth - 1) (eid p' "struct") ^ ")."
              ^ string_of_int (match kint p' "idx" with Some i -> i | None -> -1)
              ^ "@" ^ full e (eid p' "typeName")
            else "?node")

let matches nm targets =
  targets = [] ||
  List.exists (fun t ->
    if String.ends_with ~suffix:"*" t then
      let p = String.sub t 0 (String.length t - 1) in
      String.length nm >= String.length p && String.sub nm 0 (String.length p) = p
    else String.equal nm t) targets

let decl_name e p = match kint p "name" with Some i -> full e i | None -> "?"

let show e (k, p) =
  Printf.printf "== %s  [%s]\n" (decl_name e p) k;
  let lp = List.map (fun i -> full e i) (List.map jint (klist p "levelParams")) in
  Printf.printf "   levelParams: [%s]\n" (String.concat ", " lp);
  (match kget p "hints" with
    | Some (`String s) -> Printf.printf "   hints: %s\n" s
    | Some x -> Printf.printf "   hints: %s\n" (Yojson.Safe.to_string x) | None -> ());
  (match kstr p "safety" with Some s -> Printf.printf "   safety: %s\n" s | None -> ());
  List.iter (fun k -> match kint p k with
      | Some v -> Printf.printf "   %s: %d\n" k v | None -> ())
    ["nParams"; "nIndices"; "nFields"; "nctors"; "nArgs"];
  List.iter (fun k -> match kget p k with
      | Some (`Bool b) -> Printf.printf "   %s: %b\n" k b | _ -> ())
    ["isProp"; "isK"; "hasEta"; "hasProjections"; "isImpredicative"; "hasLargeElim"; "isUnsafe"];
  (match kstr p "typeName" with
    | Some _ -> () | None -> ());
  (match kint p "typeName" with Some i -> Printf.printf "   typeName: %s\n" (full e i) | None -> ());
  (match kint p "type" with Some i -> Printf.printf "   type: %s\n" (node e 16 i) | None -> ());
  (match kint p "value" with Some i -> Printf.printf "   value: %s\n" (node e 16 i) | None -> ());
  (match kint p "name" with
    | Some i -> List.iter print_string (List.rev (try Hashtbl.find e.recs i with Not_found -> []))
    | None -> ())

let () =
  if Array.length Sys.argv < 2 then begin
    prerr_endline "usage: canon443 IN.ndjson [NAMES...]"; exit 2 end;
  let path = Sys.argv.(1) in
  let targets = List.init (Array.length Sys.argv - 2) (fun i -> Sys.argv.(i + 2)) in
  let e = create () in
  let ic = open_in path in
  let rec loop () =
    match input_line ic with
    | line ->
        let v = (try Yojson.Safe.from_string line with _ -> `Assoc []) in
        let l = kelems v in
        (* name line: {"in":i,"str":{pre,str}} *)
        (match List.assoc_opt "in" l, List.assoc_opt "str" l with
          | Some i, Some (`Assoc sp) ->
              let id = jint i in
              let pre = (match kint (`Assoc sp) "pre" with
                  | Some 0 -> "" | Some j -> full e j | None -> "") in
              let s = (match kstr (`Assoc sp) "str" with Some s -> s | None -> "?") in
              Hashtbl.replace e.names id (if pre = "" then s else pre ^ "." ^ s)
          | _ -> ());
        (* level line: {"il":i, <level key>:...} *)
        (match List.assoc_opt "il" l with
          | Some _ ->
              let id = jint (List.assoc "il" l) in
              let payload = `Assoc (List.filter (fun (k, _) -> k <> "il") l) in
              Hashtbl.replace e.lvls id (level_render e payload)
          | None -> ());
        (* expr line: {"ie":i, <expr key>:...} *)
        (match List.assoc_opt "ie" l with
          | Some _ ->
              let id = jint (List.assoc "ie" l) in
              Hashtbl.replace e.exprs id (`Assoc (List.filter (fun (k, _) -> k <> "ie") l))
          | None -> ());
        (* declaration lines *)
        List.iter (fun (k, decl) ->
          if List.mem k ["axiom"; "def"; "thm"; "opaque"; "quot"] then begin
            if matches (decl_name e decl) targets then e.decls := (k, decl) :: !(e.decls)
          end
          else if k = "inductive" then begin
            let ki o j = match kint o j with Some i -> i | None -> -1 in
            List.iter (fun r ->
              let nm = full e (eid r "name") in
              let ids = List.map jint (klist r "all") in
              let kb = (match kget r "k" with Some (`Bool b) -> string_of_bool b | _ -> "?") in
              let line = Printf.sprintf "   rec %s: all=[%s] k=%s motives=%d minors=%d params=%d indices=%d rules=%d\n"
                nm (String.concat "," (List.map (full e) ids)) kb
                (ki r "numMotives") (ki r "numMinors") (ki r "numParams") (ki r "numIndices")
                (List.length (klist r "rules")) in
              let line = line ^ String.concat "" (List.map (fun ru -> match ru with
                | `Assoc rl ->
                    let cid = (match kint (`Assoc rl) "ctor" with Some c -> full e c | None -> "?") in
                    let rh = (match kint (`Assoc rl) "rhs" with Some x -> node e 22 x | None -> "?") in
                    Printf.sprintf "     rule ctor=%s rhs=%s\n" cid rh
                | _ -> "") (klist r "rules")) in
              List.iter (fun id ->
                Hashtbl.replace e.recs id (line :: try Hashtbl.find e.recs id with Not_found -> [])) ids)
              (klist decl "recs");
            List.iter (fun t ->
              let nm = full e (eid t "name") in
              let kind = if has "ctor" t then "ctor" else "inductive-type" in
              if matches nm targets then e.decls := (kind, t) :: !(e.decls))
              (klist decl "types");
            List.iter (fun t ->
              let nm = full e (eid t "name") in
              if matches nm targets then e.decls := ("ctor", t) :: !(e.decls))
              (klist decl "ctors")
          end) l;
        loop ()
    | exception End_of_file -> () in
  loop (); close_in ic;
  let ds = List.rev !(e.decls) in
  List.iter (fun d -> show e d) ds;
  List.iter (fun t ->
    if String.length t > 1 && t.[0] = 'e' then
      (match int_of_string_opt (String.sub t 1 (String.length t - 1)) with
        | Some id -> Printf.printf "== expr %d: %s\n" id (node e 40 id)
        | None -> ())) targets;
  Printf.printf "%d declaration(s)\n" (List.length ds)
