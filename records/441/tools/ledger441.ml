(* ledger441.ml — corpus provenance ledger builder (tooling, not audited footprint).
   Joins: vendored arena tree (sha256 via coreutils sha256sum), board checkout repo tree
   (repo-stored vs board-built class), live board results.json fixture shas (byte-identity
   audit at live rev 54aba962), and the measured ground-truth table table443.tsv.
   Emits tests/corpora/arena.sha256.tsv: rel, sha256, class, live_match. *)

let read_all p =
  let ic = open_in p in let buf = Buffer.create (1 lsl 16) in
  (try while true do Buffer.add_string buf (input_line ic); Buffer.add_char buf '\n' done
   with End_of_file -> ()); close_in ic; Buffer.contents buf

let find_sub ?(from=0) s sub =
  let n = String.length s and m = String.length sub in
  let rec go i = if i + m > n then None else if String.sub s i m = sub then Some i else go (i + 1) in
  go from

let field s ~key ~from =
  match find_sub ~from s key with
  | None -> None
  | Some i ->
      let j = i + String.length key in
      let j = ref j in
      while !j < String.length s && (s.[!j] = ' ' || s.[!j] = '\n' || s.[!j] = '\t') do incr j done;
      if !j < String.length s && s.[!j] = '"' then begin
        let st = !j + 1 in
        (try Some (String.sub s st (String.index_from s st '"' - st)) with Not_found -> None)
      end else begin
        let st = !j in
        let e = ref st in
        while !e < String.length s && (s.[!e] >= '0' && s.[!e] <= '9' || s.[!e] = '-' || s.[!e] = '.') do incr e done;
        if !e = st then None else Some (String.sub s st (!e - st))
      end

let tests_shas () =
  let m = Hashtbl.create 512 in
  let s = read_all "/tmp/opencode/board_live_results.json" in
  let tb = match find_sub s "\"tests\": [" with Some i -> i | None -> 0 in
  let rb = match find_sub ~from:tb s "\"results\": [" with Some i -> i | None -> String.length s in
  let block = String.sub s tb (rb - tb) in
  let rec scan from =
    match find_sub ~from block "\"name\": \"" with
    | None -> ()
    | Some i ->
        let last_sha = ref None in
        let j = ref 0 in
        while !j < i do
          match find_sub ~from:!j block "\"sha256\": \"" with
          | Some k when k < i -> last_sha := field block ~key:"\"sha256\": " ~from:k; j := k + 12
          | _ -> j := i
        done;
        (match (field block ~key:"\"name\": " ~from:i, !last_sha) with
         | Some nm, Some sh -> Hashtbl.replace m nm sh
         | _ -> ());
        scan (i + 8)
  in scan 0; m

let rec walk dir acc =
  Array.fold_left
    (fun acc name ->
      let p = Filename.concat dir name in
      if Sys.is_directory p then walk p acc
      else if Filename.check_suffix name ".ndjson" then p :: acc else acc)
    acc (Sys.readdir dir)

let shq s =
  let b = Buffer.create (String.length s + 8) in
  Buffer.add_char b '\'';
  String.iter (fun c -> if c = '\'' then Buffer.add_string b "'\\''" else Buffer.add_char b c) s;
  Buffer.add_char b '\''; Buffer.contents b

let sha256 path =
  let ic = Unix.open_process_in ("sha256sum " ^ shq path) in
  let l = input_line ic in
  ignore (Unix.close_process_in ic);
  String.sub l 0 64

let exists_repo rel = Sys.file_exists ("/tmp/opencode/arena_investigate/tests/" ^ rel)

let tsv = read_all "/tmp/opencode/run/table443.tsv"
let gt = Hashtbl.create 512 (* rel -> (official, off_src) *)
let () =
  String.split_on_char '\n' tsv
  |> List.iter (fun l ->
      match String.split_on_char '\t' l with
      | rel :: board :: src :: off :: _ when rel <> "rel" -> Hashtbl.replace gt rel (off, src)
      | _ -> ())

let () =
  let live = tests_shas () in
  let arena = "/home/psnively/mean-bean/tests/corpora/arena" in
  let files = List.sort String.compare (walk arena []) in
  let oc = open_out "/home/psnively/mean-bean/tests/corpora/arena.sha256.tsv" in
  Printf.fprintf oc "# Vendored Arena corpus provenance ledger (PLAN part 441). rel, sha256, class, live54aba962.\n";
  Printf.fprintf oc "# Source tree: lean-kernel-arena git checkout at 270bb12 (#510, 2026-12-21), exports materialized\n";
  Printf.fprintf oc "# by the board's own build at that commit. class: repo = .ndjson bytes stored in the board git\n";
  Printf.fprintf oc "# tree (immutable commit provenance); built = materialized by the board build from repo sources.\n";
  Printf.fprintf oc "# live54aba962: yes = byte-identical to the fixture sha published by the live board (results.json,\n";
  Printf.fprintf oc "# rev 54aba962, 2026-12-21T23:08Z); no = board byte differs at live HEAD; n/a = fixture not on live board.\n";
  Printf.fprintf oc "rel\tsha256\tclass\tlive54aba962\n";
  let match_yes = ref 0 and match_no = ref 0 and match_na = ref 0 in
  List.iter
    (fun p ->
      let rel =
        let base = arena in String.sub p (String.length base + 1) (String.length p - String.length base - 1)
      in
      let sh = sha256 p in
      let cls = if exists_repo rel then "repo" else "built" in
      (* live board names flatten the good/bad subdirs: renovation/good/NNN -> renovation/NNN *)
      let board_name =
        let n = Filename.chop_suffix rel ".ndjson" in
        match String.split_on_char '/' n with
        | a :: ("good" | "bad") :: rest -> String.concat "/" (a :: rest)
        | _ -> n
      in
      let lm = match Hashtbl.find_opt live board_name with
        | Some s -> if s = sh then (incr match_yes; "yes") else (incr match_no; "NO")
        | None -> incr match_na; "n/a" in
      Printf.fprintf oc "%s\t%s\t%s\t%s\n" rel sh cls lm)
    files;
  close_out oc;
  Printf.printf "ledger: %d fixtures; live-identical %d; live-DIFFER %d; not-on-live %d\n"
    (List.length files) !match_yes !match_no !match_na
