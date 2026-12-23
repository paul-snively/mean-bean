(* loc447: per-file LOC census (Part 447 diagnostic; NOT part of any verifier's audited
   footprint). Reproduces locgate.ml's code-only rule verbatim (comments/strings/char literals
   blanked, line counted if any non-space remains) and reports (raw, code-only) for every file
   in the four locgate tiers, so tier growth can be attributed to a single file.

   Usage: loc447 [ROOT]   (default root ".") *)

let ident_char c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' || c = '\''

type st = Normal | InString | Comment of int

let blank out a b = for k = a to b do Bytes.set out k ' ' done

let strip_line line st =
  let n = String.length line in
  let out = Bytes.create n in
  Bytes.blit_string line 0 out 0 n;
  let i = ref 0 in
  match st with
  | Comment d0 ->
      let d = ref d0 in
      while !i < n && !d > 0 do
        let c = String.get line !i in
        if c = '(' && !i + 1 < n && String.get line (!i + 1) = '*'
        then (blank out !i (!i + 1); d := !d + 2; i := !i + 2)
        else if c = '*' && !i + 1 < n && String.get line (!i + 1) = ')'
        then (blank out !i (!i + 1); d := !d - 2; i := !i + 2)
        else (Bytes.set out !i ' '; incr i)
      done;
      (Bytes.to_string out, if !d > 0 then Comment !d else Normal)
  | InString ->
      while !i < n do
        let c = String.get line !i in
        if c = '\\' then (blank out !i (min (n - 1) (!i + 1)); i := !i + 2)
        else if c = '"' then (Bytes.set out !i ' '; incr i; i := n)
        else Bytes.set out !i ' '
      done;
      (Bytes.to_string out, Normal)
  | Normal ->
      let instr = ref false in
      let d = ref 0 in
      while !i < n do
        let c = String.get line !i in
        if !instr then
          if c = '\\' then (blank out !i (min (n - 1) (!i + 1)); i := !i + 2)
          else if c = '"' then (Bytes.set out !i ' '; incr i; instr := false)
          else (Bytes.set out !i ' '; incr i)
        else if !d > 0 then
          if c = '(' && !i + 1 < n && String.get line (!i + 1) = '*'
          then (blank out !i (!i + 1); d := !d + 2; i := !i + 2)
          else if c = '*' && !i + 1 < n && String.get line (!i + 1) = ')'
          then (blank out !i (!i + 1); d := !d - 2; i := !i + 2)
          else (Bytes.set out !i ' '; incr i)
        else if c = '"' then (Bytes.set out !i ' '; incr i; instr := true)
        else if c = '(' && !i + 1 < n && String.get line (!i + 1) = '*'
        then (blank out !i (!i + 1); d := !d + 2; i := !i + 2)
        else if c = '\'' && !i > 0 && not (ident_char (String.get line (!i - 1))) then begin
          let j = ref (!i + 1) in
          let closed = ref false in
          while !j < n && not !closed do
            let c2 = String.get line !j in
            if c2 = '\\' then (j := !j + 2; if !j <= n then blank out !i (min (n - 1) (!j - 1)))
            else if c2 = '\'' then (blank out !i !j; incr j; closed := true)
            else (Bytes.set out !j ' '; incr j)
          done;
          if !closed then i := !j else (Bytes.blit_string line !i out !i (n - !i); i := n)
        end
        else incr i
      done;
      (Bytes.to_string out, if !instr then InString else if !d > 0 then Comment !d else Normal)

let has_code s =
  let n = String.length s in
  let rec go i = if i >= n then false
    else if s.[i] <> ' ' && s.[i] <> '\t' && s.[i] <> '\r' then true else go (i + 1) in
  go 0

let file_loc path =
  if not (Sys.file_exists path) then None
  else begin
    let ic = open_in path in
    let st = ref Normal in let raw = ref 0 in let code = ref 0 in
    (try while true do
       let l = input_line ic in
       incr raw;
       let s, st' = strip_line l !st in
       st := st';
       if has_code s then incr code
     done with End_of_file -> ());
    close_in ic; Some (!raw, !code)
  end

let tiers = [
  ("kernel", [ "kernel/kernel.ml" ]);
  ("bean tier", [ "bean/bean_backend.ml"; "bean/bean_scanner.ml"; "bean/bean.ml" ]);
  ("mean tier", [ "mean/mean_backend.ml"; "mean/mean.ml"; "mean/mean_scanner.ml"; "mean/mean_shared.ml" ]);
]

let () =
  let root = if Array.length Sys.argv > 1 then Sys.argv.(1) else "." in
  List.iter (fun (tier, fs) ->
    let tot = List.fold_left (fun (r, c) f ->
      match file_loc (Filename.concat root f) with
      | None -> Printf.printf "  %-28s MISSING\n" f; (r, c)
      | Some (fr, fc) -> Printf.printf "  %-28s raw %4d  code %4d\n" f fr fc; (r + fr, c + fc))
      (0, 0) fs in
    Printf.printf "%s: raw %d code %d\n\n" tier (fst tot) (snd tot)) tiers
