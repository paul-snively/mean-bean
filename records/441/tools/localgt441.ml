let read_all p =
  let ic = open_in p in let buf = Buffer.create 4096 in
  (try while true do Buffer.add_string buf (input_line ic); Buffer.add_char buf '\n' done
   with End_of_file -> ()); close_in ic; Buffer.contents buf

let () =
  let want = Hashtbl.create 64 in
  List.iter (fun l ->
    match String.split_on_char '\t' l with
    | rel :: w :: _ when String.starts_with ~prefix:"local/" rel -> Hashtbl.replace want rel w
    | _ -> ()) (String.split_on_char '\n' (read_all "/home/psnively/mean-bean/tests/corpora/expected.tsv"));
  let n = ref 0 in
  List.iter
    (fun l ->
      match String.split_on_char ' ' l with
      | lbl :: rc :: _ when String.starts_with ~prefix:"o-" lbl ->
          let path =
            String.sub lbl 2 (String.length lbl - 2)
            |> String.split_on_char '_' |> String.concat "/"
          in
          let rel = "local/" ^ path ^ ".ndjson" in
          let w = try Hashtbl.find want rel with Not_found -> "?" in
          let v = match rc with
            | "rc=0" -> "accept" | "rc=1" -> "reject" | "rc=2" -> "decline" | _ -> "timeout" in
          incr n;
          if v <> w then Printf.printf "MISMATCH %s want=%s official438=%s\n" rel w v
      | _ -> ())
    (String.split_on_char '\n' (read_all "/tmp/opencode/run/gt_local441.log"));
  Printf.printf "checked %d rows\n" !n
