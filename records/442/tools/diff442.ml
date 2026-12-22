(* diff442: find the first divergence between two single-line dumps (DOM442/TA442 etc.).
   Usage: diff442 FILE KEY1 KEY2 — greps lines starting with KEY1/KEY2, prints first/last
   40-char window where they differ, plus a token-level diff around it. *)
let read_key file k =
  let ic = open_in_bin file in
  let res = ref None in
  (try while true do
      let s = input_line ic in
      if String.length s > String.length k && String.sub s 0 (String.length k) = k then begin
        res := Some s;
        raise Exit
      end
    done with Exit -> ());
  close_in ic; !res

let () =
  let f = Sys.argv.(1) in
  let k1 = Sys.argv.(2) in
  let k2 = Sys.argv.(3) in
  let a = read_key f k1 and b = read_key f k2 in
  match a, b with
  | None, _ | _, None -> print_endline "key not found"
  | Some a, Some b ->
      let a = String.sub a (String.length k1 + 1) (String.length a - String.length k1 - 1) in
      let b = String.sub b (String.length k2 + 1) (String.length b - String.length k2 - 1) in
      let la = String.length a and lb = String.length b in
      Printf.printf "len a=%d b=%d\n" la lb;
      let n = min la lb in
      let i = ref 0 in
      while !i < n && a.[!i] = b.[!i] do incr i done;
      if !i = n then
        Printf.printf "common prefix %d chars; tails:\nA-tail: %s\nB-tail: %s\n" n
          (String.sub a n (min 300 (la - n))) (String.sub b n (min 300 (lb - n)))
      else begin
        let s = max 0 (!i - 120) in
        Printf.printf "first diff at char %d\nA: %s\nB: %s\n" !i
          (String.sub a s (min 400 (la - s)))
          (String.sub b s (min 400 (lb - s)))
      end
