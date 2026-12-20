(* sweepdiff442.ml — final differential table for the bean/mean board sweep.
   Ground truth, in priority order:
   1. DIRECT official measurements on the checkout bytes: gt battery logs (renov/bco/tut:
      "RESULT label rc=N") and bad-prelude/init content evidence (leanchecker stdout:
      "accepts the solution" / "rejects the solution").
   2. BOARD LIVE CI official rows (board_live_results.json), used ONLY when the row's
      test_hash equals the checkout fixture's sha256 (byte-identical measurement).
   Scoring views: (A) exactness vs measured official; (B) board scoring vs declared outcome
   (declined/timeout ignored; either accepted). *)

let read_all p =
  let ic = open_in p in let buf = Buffer.create (1 lsl 16) in
  (try while true do Buffer.add_string buf (input_line ic); Buffer.add_char buf '\n' done
   with End_of_file -> ()); close_in ic; Buffer.contents buf

let read_lines p =
  let ic = open_in p in
  let rec go acc = match input_line ic with
    | l -> go (l :: acc) | exception End_of_file -> close_in ic; List.rev acc
  in go []

let find_sub ?(from=0) s sub =
  let n = String.length s and m = String.length sub in
  let rec go i = if i + m > n then None else if String.sub s i m = sub then Some i else go (i+1) in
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

(* fixture: outcome + sha from its stats.json *)
let stats_outcome_and_sha fixture =
  let sp = fixture ^ ".stats.json" in
  if not (Sys.file_exists sp) then ("?", "?") else
  let s = read_all sp in
  let o = match field s ~key:"\"outcome\":" ~from:0 with Some v -> v | None -> "?" in
  let h = match field s ~key:"\"sha256\":" ~from:0 with Some v -> v | None -> "?" in
  (o, h)

(* official live rows: rel -> (status, exit_code, test_hash) *)
(* tests[] block: fixture name -> sha256 (each object lists sha256 before name) *)
let tests_shas () =
  let m = Hashtbl.create 512 in
  let s = read_all "board_live_results.json" in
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

let live_official () =
  let m = Hashtbl.create 512 in
  let s = read_all "board_live_results.json" in
  let rec go from =
    match find_sub ~from s "\"checker\": \"official\"" with
    | None -> m
    | Some i ->
        let test = field s ~key:"\"test\": " ~from:i in
        let status = field s ~key:"\"status\": " ~from:i in
        let ec = field s ~key:"\"exit_code\": " ~from:i in
        let th = field s ~key:"\"test_hash\": " ~from:i in
        (match (test, status) with
         | Some t, Some st -> Hashtbl.replace m t (st, ec, th)
         | _ -> ());
        go (i + 22)
  in go 0

(* gt battery: conf (label->fixture) + log (RESULT label rc=N) *)
let gt_from_logs conf log acc =
  let cl = read_lines conf and ll = read_lines log in
  List.iter2
    (fun c l ->
      let toks = List.filter (fun t -> t <> "") (String.split_on_char ' ' c) in
      let label = List.hd toks in
      let path = List.nth toks (List.length toks - 1) in
      let rel = match find_sub path "_build/tests/" with
        | Some i -> let r = String.sub path (i + 13) (String.length path - i - 13) in
                    String.sub r 0 (String.length r - 7)
        | None -> "?" in
      match field l ~key:"rc=" ~from:0 with
      | Some r -> let v = match int_of_string r with
                    | 0 -> "accept" | 1 -> "reject" | x -> string_of_int x
                  in Hashtbl.replace acc rel ("direct:" ^ v, None)
      | None -> ()
    ) cl ll;
  acc

let () =
  let gt = gt_from_logs "run/batt_gt_renov.conf" "run/gt_renov.log" (Hashtbl.create 512) in
  ignore (gt_from_logs "run/batt_gt_bco.conf" "run/gt_bco.log" gt);
  ignore (gt_from_logs "run/batt_gt_tut.conf" "run/gt_tut.log" gt);
  ignore (gt_from_logs "run/batt_gt_perf441.conf" "run/gt_perf441.log" gt);
  (* bad-prelude + init/init-prelude content evidence *)
  let bpconf = read_lines "run/batt_gt_bp.conf" in
  List.iter
    (fun c ->
      let toks = List.filter (fun t -> t <> "") (String.split_on_char ' ' c) in
      let label = List.hd toks in
      let path = List.nth toks (List.length toks - 1) in
      let rel = match find_sub path "_build/tests/" with
        | Some i -> let r = String.sub path (i + 13) (String.length path - i - 13) in
                    String.sub r 0 (String.length r - 7)
        | None -> "?" in
      let f = "run/" ^ label ^ ".out" in
      if Sys.file_exists f then
        let s = read_all f in
        let v = if find_sub s "accepts the solution" <> None then "accept"
                else if find_sub s "rejects the solution" <> None then "reject"
                else "?" in
        Hashtbl.replace gt rel ("direct:" ^ v, None)
    ) bpconf;
  List.iter
    (fun name ->
      let f = "run/gt-" ^ name ^ ".out" in
      if Sys.file_exists f then begin
        let s = read_all f in
        let v = if find_sub s "accepts the solution" <> None then "accept"
                else if find_sub s "rejects the solution" <> None then "reject" else "?" in
        Hashtbl.replace gt name ("direct:" ^ v, None)
      end
    ) ["init"; "init-prelude"];
  let live = live_official () in
  let tshas = tests_shas () in
  (* sweeps *)
  let sweep conf log =
    let m = Hashtbl.create 512 in
    List.iter2
      (fun c l ->
        let toks = List.filter (fun t -> t <> "") (String.split_on_char ' ' c) in
        let path = List.nth toks (List.length toks - 1) in
        let rel = match find_sub path "_build/tests/" with
          | Some i -> let r = String.sub path (i + 13) (String.length path - i - 13) in
                      String.sub r 0 (String.length r - 7)
          | None -> "?" in
        let rc = match field l ~key:"rc=" ~from:0 with
          | Some r -> int_of_string r | None -> -1 in
        let wall = match field l ~key:"wall=" ~from:0 with Some w -> w | None -> "?" in
        Hashtbl.replace m rel (rc, wall)
      ) (read_lines conf) (read_lines log);
    m
  in
  let bean = sweep "run/batt_boardfull_bean.conf" "run/boardfull3_bean.log" in
  let mean = sweep "run/batt_boardfull_mean.conf" "run/boardfull3_mean.log" in
  let verdict rc = match rc with
    | 0 -> "accept" | 1 -> "reject" | 2 -> "declined" | 3 -> "oom" | 124 -> "timeout"
    | x -> string_of_int x in
  (* fixture universe: bean sweep conf *)
  let fixtures = List.filter_map
    (fun c -> match find_sub c "_build/tests/" with
      | Some i -> let r = String.sub c (i + 13) (String.length c - i - 13) in
                  Some (String.sub r 0 (String.length r - 7))
      | None -> None)
    (read_lines "run/batt_boardfull_bean.conf") in
  let out_ch = open_out "run/table443.tsv" in
  Printf.fprintf out_ch "rel\tboard\tofficial_src\tofficial\tbean_rc\tbean_wall\tmean_rc\tmean_wall\te_exact_b\te_exact_m\tboard_b\tboard_m\n";
  let cnt = Hashtbl.create 64 in
  let bump k = Hashtbl.replace cnt k (try Hashtbl.find cnt k + 1 with Not_found -> 1) in
  List.iter
    (fun rel ->
      let board, head_sha = stats_outcome_and_sha (Filename.concat "/tmp/opencode/arena_investigate/_build/tests/" rel) in
      let off_src, off =
        match Hashtbl.find_opt gt rel with
        | Some (v, _) -> ("direct", String.sub v 7 (String.length v - 7))
        | None ->
            (match Hashtbl.find_opt live rel with
             | Some (st, ec, th) ->
                 let st_v = match st with
                   | "accepted" -> "accept" | "rejected" -> "reject"
                   | "timeout" -> "timeout" | "declined" -> "declined" | s -> s in
                 let ecb = match ec with Some x -> x | None -> "?" in
                 (* byte-identity gate: the live tests[] sha must equal the checkout fixture sha *)
                 if Hashtbl.find_opt tshas rel = Some head_sha then ("live:" ^ ecb, st_v)
                 else ("live-byte-mismatch", st_v)
             | None -> ("none", "?")) in
      let brc, bwall = Option.value (Hashtbl.find_opt bean rel) ~default:(-1, "?") in
      let mrc, mwall = Option.value (Hashtbl.find_opt mean rel) ~default:(-1, "?") in
      let bv, mv = verdict brc, verdict mrc in
      (* exactness view vs measured official (byte-matched sources only) *)
      let e v = match off_src, off with
        | "direct", o -> if v = o then "OK" else "DIVERGE"
        | s, o when String.starts_with ~prefix:"live:" s ->
            (* official DECLINED (official.yaml jurisdiction: bad-prelude, older-format corpora):
               bean abstaining (declined/timeout/oom) is the blessed pattern; bean rendering a
               verdict where official renders none is a jurisdiction divergence to record *)
            if v = o then "OK"
            else if o = "declined" && (v = "declined" || v = "timeout" || v = "oom") then "OK*"
            else "DIVERGE"
        | "live-byte-mismatch", _ -> "byte?" | _, _ -> "?" in
      let eb, em = e bv, e mv in
      (* board scoring view vs declared outcome *)
      let b v = match board with
        | "either" -> "n/a"
        | o when o = v -> "OK"
        | "accept" when v = "reject" -> "INCOMPLETE"
        | "reject" when v = "accept" -> "UNSOUND"
        | _ when v = "declined" || v = "timeout" || v = "oom" -> "ignored"
        | _ -> "ERR" in
      let bb, mb = b bv, b mv in
      bump (eb ^ "/" ^ em); bump ("board:" ^ bb ^ "/" ^ mb);
      Printf.fprintf out_ch "%s\t%s\t%s\t%s\t%d\t%s\t%d\t%s\t%s\t%s\t%s\t%s\n"
        rel board off_src off brc bwall mrc mwall eb em bb mb
    ) fixtures;
  close_out out_ch;
  Hashtbl.iter (fun k v -> Printf.printf "CENSUS %-28s %d\n" k v) cnt
