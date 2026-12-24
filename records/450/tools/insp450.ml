(* insp450.ml — PART-450 fixture inspector (audit tool, NOT a verifier): resolve export name
   tables and dump inductive blocks (types/ctors/recursors with numMotives and `all` coverage)
   so the scanner/kernel recursor gates can be adjudicated against Lean 4.38's derived shapes. *)
open Yojson.Safe

let read_lines path =
  let ic = open_in path in
  let rec go acc = match input_line ic with
    | line -> go (line :: acc) | exception End_of_file -> close_in ic; List.rev acc
  in go []

let () =
  if Array.length Sys.argv < 2 then (prerr_endline "usage: insp450 FIXTURE [LINE...]"; exit 2);
  let path = Sys.argv.(1) in
  let targets = List.init (Array.length Sys.argv - 2) (fun i -> int_of_string Sys.argv.(i + 2)) in
  let parents = Hashtbl.create 4096 in   (* name id -> (parent id or 0, leaf string) *)
  let defs = Hashtbl.create 64 in        (* expr/name ids of interest, filled by def/thm records *)
  let resolve id =
    let parts = ref [] in let cur = ref id in
    (while !cur <> 0 do
       let (p, s) = try Hashtbl.find parents !cur with Not_found -> (0, "?") in
       parts := s :: !parts; cur := p done);
    String.concat "." !parts in
  let lines = read_lines path in
  List.iteri (fun i line ->
    let lno = i + 1 in
    let o = (try from_string line with _ -> `Null : Yojson.Safe.t) in
    match o with
    | `Assoc kv ->
        (match List.assoc_opt "in" kv with
         | Some (`Int id) ->
             let str = match List.assoc_opt "str" kv with
               | Some (`Assoc sf) ->
                   let pre = match List.assoc_opt "pre" sf with Some (`Int p) -> p | _ -> 0 in
                   let s = match List.assoc_opt "str" sf with
                     | Some (`String s) -> s
                     | Some (`Assoc nf) -> (match List.assoc_opt "i" nf with Some (`Int i) -> string_of_int i | _ -> "?")
                     | _ -> "?" in
                   (pre, s)
               | _ -> (0, "?") in
             Hashtbl.replace parents id str
         | _ -> ());
        (match List.assoc_opt "def" kv with
         | Some (`Assoc do') ->
             let fld k = match List.assoc_opt k do' with Some v -> v | None -> `Null in
             let gi k dflt = match fld k with `Int i -> i | _ -> dflt in
             if targets <> [] && List.mem lno targets then
               Printf.printf "LINE %d def name=%s(%s) type=%d value=%d\n" lno
                 (resolve (gi "name" 0)) (resolve (gi "name" 0)) (gi "type" (-1)) (gi "value" (-1));
             Hashtbl.replace defs lno ()
         | _ -> ());
        (match List.assoc_opt "thm" kv with
         | Some (`Assoc do') ->
             let fld k = match List.assoc_opt k do' with Some v -> v | None -> `Null in
             let gi k dflt = match fld k with `Int i -> i | _ -> dflt in
             if targets <> [] && List.mem lno targets then
               Printf.printf "LINE %d thm name=%s type=%d value=%d\n" lno
                 (resolve (gi "name" 0)) (gi "type" (-1)) (gi "value" (-1))
         | _ -> ());
        (match List.assoc_opt "inductive" kv with
         | Some (`Assoc io) ->
             let fld k = match List.assoc_opt k io with Some v -> v | None -> `Null in
             let dump_entries key =
               match fld key with
               | `List xs ->
                   List.iter (fun e -> match e with
                     | `Assoc ef ->
                         let nm k = match List.assoc_opt k ef with
                           | Some (`Int id) -> resolve id | _ -> "?" in
                         let extra = match key with
                           | "recs" ->
                               let nmot = match List.assoc_opt "numMotives" ef with
                                 | Some (`Int n) -> string_of_int n | _ -> "?" in
                               let all = match List.assoc_opt "all" ef with
                                 | Some (`List ids) ->
                                     String.concat "," (List.map (fun x -> match x with
                                       | `Int id -> resolve id | _ -> "?") ids)
                                 | _ -> "-" in
                               Printf.sprintf " numMotives=%s all=[%s]" nmot all
                           | "ctors" ->
                               let nf = match List.assoc_opt "numFields" ef with
                                 | Some (`Int n) -> string_of_int n | _ -> "?" in
                               Printf.sprintf " numFields=%s" nf
                           | _ -> "" in
                         Printf.printf "    %-9s %s%s\n" key (nm "name") extra
                     | _ -> ()) xs
               | _ -> () in
             if targets = [] || List.mem lno targets then begin
               Printf.printf "LINE %d (inductive block)\n" lno;
               dump_entries "types"; dump_entries "ctors"; dump_entries "recs"
             end
         | _ -> ())
    | _ -> ()) lines
