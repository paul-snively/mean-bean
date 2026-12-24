(* tree451.ml — PART-451 fixture inspector (audit tool, NOT a verifier): parse an export NDJSON
   (names table + expr pool + decl lines) and pretty-print the full expression tree of selected
   expr ids or of every decl in the file, resolving const/proj name ids through the name table.
   Carrier law: all resolution/printing logic lives here (OCaml). *)
open Yojson.Safe

let read_lines path =
  let ic = open_in path in
  let rec go acc = match input_line ic with
    | line -> go (line :: acc) | exception End_of_file -> close_in ic; List.rev acc
  in go []

let fld k v = match v with
  | `Assoc kv -> (match List.assoc_opt k kv with Some x -> x | None -> `Null)
  | _ -> `Null
let jnum v = match v with `Int i -> i | `String s -> int_of_string s | _ -> -1
let jstr v = match v with `String s -> s | _ -> "?"

let () =
  if Array.length Sys.argv < 2 then (prerr_endline "usage: tree451 FIXTURE [--decl|--expr ID...]"; exit 2);
  let path = Sys.argv.(1) in
  let mode = if Array.length Sys.argv > 2 then Sys.argv.(2) else "--decl" in
  let targets = List.init (max 0 (Array.length Sys.argv - 3)) (fun i -> int_of_string Sys.argv.(i + 3)) in
  let parents = Hashtbl.create 8192 in   (* name id -> (pre id, leaf) *)
  let exprs = Hashtbl.create 8192 in     (* ie -> json obj *)
  let decls = ref [] in                  (* (lno, kind, obj) *)
  List.iteri (fun i line ->
    let lno = i + 1 in
    let o = (try from_string line with _ -> `Null : Yojson.Safe.t) in
    match o with
    | `Assoc kv ->
        (match List.assoc_opt "in" kv with
         | Some (`Int id) ->
             (match List.assoc_opt "str" kv with
               | Some (`Assoc sf) ->
                   let pre = match List.assoc_opt "pre" sf with Some (`Int p) -> p | _ -> 0 in
                   let s = match List.assoc_opt "str" sf with
                     | Some (`String s) -> s
                     | Some (`Assoc nf) -> (match List.assoc_opt "i" nf with Some (`Int i) -> string_of_int i | _ -> "?")
                     | _ -> "?" in
                   Hashtbl.replace parents id (pre, s)
               | Some (`String s) -> Hashtbl.replace parents id (0, s)
               | _ -> ())
         | _ -> ());
        (match List.assoc_opt "ie" kv with
         | Some (`Int id) -> Hashtbl.replace exprs id o | None -> ());
        List.iter (fun k ->
          match List.assoc_opt k kv with
          | Some (`Assoc dok) -> decls := (lno, k, `Assoc dok) :: !decls
          | _ -> ())
          ["def"; "thm"; "axiom"; "opaque"; "inductive"]
    | _ -> ()) (read_lines path);
  let resolve id =
    let parts = ref [] in let cur = ref id in
    (while !cur <> 0 do
       let (p, s) = try Hashtbl.find parents !cur with Not_found -> (0, "?") in
       parts := s :: !parts; cur := p done);
    String.concat "." !parts in
  let rec show id depth =
    let pad = String.make (2 * depth) ' ' in
    match try Some (Hashtbl.find exprs id) with Not_found -> None with
    | None -> pad ^ "expr?" ^ string_of_int id
    | Some o ->
        let sub key k = show (jnum (fld k (fld key o))) in
        match () with
        | () when fld "bvar" o <> `Null -> pad ^ "bvar " ^ string_of_int (jnum (fld "bvar" o))
        | () when fld "const" o <> `Null ->
            let c = fld "const" o in
            pad ^ "const " ^ resolve (jnum (fld "name" c))
              ^ (match fld "us" c with `List us -> "(" ^ String.concat "," (List.map (fun u -> string_of_int (jnum u)) us) ^ ")" | _ -> "()")
        | () when fld "app" o <> `Null ->
            pad ^ "app\n" ^ sub "app" "fn" (depth + 1) ^ "\n" ^ sub "app" "arg" (depth + 1)
        | () when fld "lam" o <> `Null ->
            pad ^ "lam " ^ resolve (jnum (fld "name" (fld "lam" o))) ^ " : " ^ sub "lam" "type" (depth + 1) ^ "\n" ^ sub "lam" "body" (depth + 1)
        | () when fld "forallE" o <> `Null ->
            pad ^ "pi " ^ resolve (jnum (fld "name" (fld "forallE" o))) ^ " : " ^ sub "forallE" "type" (depth + 1) ^ "\n" ^ sub "forallE" "body" (depth + 1)
        | () when fld "letE" o <> `Null ->
            pad ^ "let " ^ resolve (jnum (fld "name" (fld "letE" o))) ^ " : " ^ sub "letE" "type" (depth + 1)
              ^ "\n" ^ sub "letE" "value" (depth + 1) ^ "\n" ^ sub "letE" "body" (depth + 1)
        | () when fld "proj" o <> `Null ->
            pad ^ "proj " ^ resolve (jnum (fld "typeName" (fld "proj" o))) ^ "." ^ string_of_int (jnum (fld "idx" (fld "proj" o)))
              ^ "\n" ^ sub "proj" "struct" (depth + 1)
        | () when fld "natVal" o <> `Null -> pad ^ "natVal " ^ jstr (fld "natVal" o)
        | () when fld "strVal" o <> `Null -> pad ^ "strVal " ^ jstr (fld "strVal" o)
        | () when fld "byteArrayVal" o <> `Null -> pad ^ "byteArrayVal " ^ jstr (fld "byteArrayVal" o)
        | () -> pad ^ "?keys:" ^ String.concat "," (List.map fst (match o with `Assoc kv -> kv | _ -> []))
  in
  (match mode with
   | "--expr" -> List.iter (fun id -> Printf.printf "== expr %d\n%s\n" id (show id 0)) targets
   | _ ->
       List.iter (fun (lno, kind, o) ->
         Printf.printf "LINE %d %s %s\n" lno kind (resolve (jnum (fld "name" o)));
         if List.mem kind ["def"; "thm"; "opaque"; "axiom"] then begin
           Printf.printf "  type:\n%s\n" (show (jnum (fld "type" o)) 1);
           if fld "value" o <> `Null then Printf.printf "  value:\n%s\n" (show (jnum (fld "value" o)) 1)
         end) (List.rev !decls))
