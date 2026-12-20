(* expected441.ml — regenerate tests/corpora/expected.tsv from the measured Part-441
   ground truth (run/table443.tsv: bean/mean rc+wall per fixture + official verdict with
   measurement source) and the vendored ledger. Pins = bean's MEASURED verdict in the gate
   lane (regression baseline); any divergence from the official verdict, or the official
   "no verdict" class, gets an explicit gap tag. Lane policy: slow-ok only where bean's
   measured accept wall leaves no margin in the default 2 GB / 30 s lane; timeout pins are
   deterministic in the default lane because the sweep wall kill proves runtime > 30 s.
   local/ rows are carried over unchanged (frozen byte-identical controls, PLAN 276). *)

let read_all p =
  let ic = open_in p in let buf = Buffer.create (1 lsl 16) in
  (try while true do Buffer.add_string buf (input_line ic); Buffer.add_char buf '\n' done
   with End_of_file -> ()); close_in ic; Buffer.contents buf

let verdict_of_rc rc =
  match rc with
  | "0" -> "accept" | "1" -> "reject" | "2" -> "decline" | _ -> "timeout"

(* table443: rel, board, official_src, official, bean_rc, bean_wall, mean_rc, mean_wall, ... *)
type row = { rel : string; official : string; off_src : string; brc : string; bw : float }

let () =
  let rows = ref [] in
  List.iter
    (fun l ->
      match String.split_on_char '\t' l with
      | rel :: _board :: src :: off :: brc :: bw :: _ :: _ :: _ when rel <> "rel" && rel <> "" ->
          rows := { rel; official = off; off_src = src; brc; bw = float_of_string bw } :: !rows
      | _ -> ())
    (String.split_on_char '\n' (read_all "/tmp/opencode/run/table443.tsv"));
  let old = read_all "/home/psnively/mean-bean/tests/corpora/expected.tsv" in
  let local_rows =
    List.filter_map
      (fun l ->
        match String.split_on_char '\t' l with
        | rel :: rest when String.starts_with ~prefix:"local/" rel -> Some (rel, rest)
        | _ -> None)
      (String.split_on_char '\n' old)
  in
  let oc = open_out "/home/psnively/mean-bean/tests/corpora/expected.tsv" in
  List.iter
    (fun r ->
      let want = verdict_of_rc r.brc in
      let official = if r.official = "124" then "timeout" else r.official in
      (* official verdict may be accept/reject/timeout(no verdict in envelope) *)
      let off_no_verdict = official = "timeout" in
      let tags = ref [] in
      if String.starts_with ~prefix:"bad-prelude/" r.rel then
        tags := "prelude-canonicality-policy(P-441v;owner-ruling-2026-12-22)" :: !tags
      else if r.brc = "2" then tags := "gap-byteArrayVal(P3.2.0-C)" :: !tags
      else if official = "accept" && want = "timeout" then tags := "gap-perf(P3.2.0-F)" :: !tags
      else if official = "reject" && want = "timeout" then tags := "gap-perf-vs-reject(P3.2.0-F)" :: !tags
      else if official = "reject" && want = "accept" then tags := "gap-false-accept(PLAN-441)" :: !tags
      else if official = "accept" && want = "reject" then tags := "gap-false-reject(PLAN-441)" :: !tags
      else if off_no_verdict && want = "timeout" then tags := "official-no-verdict(PLAN-441)" :: !tags;
      if r.brc = "0" && r.bw > 10. then tags := "slow-ok" :: !tags;
      let tag = String.concat ";" (List.rev !tags) in
      Printf.fprintf oc "%s.ndjson\t%s\t%s\n" r.rel want tag)
    (List.sort (fun a b -> String.compare a.rel b.rel) !rows);
  List.iter
    (fun (rel, rest) -> Printf.fprintf oc "%s\t%s\n" rel (String.concat "\t" rest))
    local_rows;
  close_out oc;
  Printf.printf "expected.tsv: %d arena rows + %d local rows\n" (List.length !rows) (List.length local_rows)
