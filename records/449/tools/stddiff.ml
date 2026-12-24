(* stddiff.ml — PART-449 K-ladder comparator (audit tool, NOT part of any verifier): compare two
   mean-sweep stderr capture directories file-by-file (slug.err), report fixtures whose mean stderr
   is not byte-identical, with the first differing line each. Carrier law: all comparison logic
   lives here (OCaml); the sweep script only launches binaries and captures streams. *)

let read_all path =
  let ic = open_in_bin path in
  let n = in_channel_length ic in
  let s = really_input_string ic n in
  close_in ic; s

let first_diff a b =
  let la = String.split_on_char '\n' a and lb = String.split_on_char '\n' b in
  let rec go i x y = match (x, y) with
    | [], [] -> None
    | (p :: xs, q :: ys) -> if p = q then go (i + 1) xs ys else Some (i, p, q)
    | (p :: _, []) -> Some (i, p, "<eof>")
    | ([], q :: _) -> Some (i, "<eof>", q) in
  go 0 la lb

let () =
  if Array.length Sys.argv <> 3 then
    (prerr_endline "usage: stddiff BASE_DIR CAND_DIR  (compares CAND files against BASE)"; exit 2);
  let base = Sys.argv.(1) and cand = Sys.argv.(2) in
  let files = Array.of_list (List.filter (fun f -> Filename.check_suffix f ".err")
      (List.rev (Array.to_list (Sys.readdir cand)))) in
  Array.sort compare files;
  let ok = ref 0 and diffs = ref 0 and missing = ref 0 in
  Array.iter (fun f ->
    let pa = Filename.concat base f and pb = Filename.concat cand f in
    if not (Sys.file_exists pa) then begin incr missing; print_endline ("MISSING-BASE " ^ f) end
    else begin
      let a = read_all pa and b = read_all pb in
      if a = b then incr ok
      else begin
        incr diffs; print_endline ("DIFF " ^ f);
        (match first_diff a b with
         | Some (i, x, y) -> Printf.printf "    line %d:\n      base: %s\n      cand: %s\n" (i + 1) x y
         | None -> ())
      end
    end) files;
  Printf.printf "stddiff: %d files, %d identical, %d diff, %d missing-base\n"
    (Array.length files) !ok !diffs !missing;
  if !diffs = 0 && !missing = 0 then exit 0 else exit 1
