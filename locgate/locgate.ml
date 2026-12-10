(* locgate.ml — the LOC firewall as an audited OCaml binary (replaces scripts/loc-check.sh,
   a shell script with loops/wc/arithmetic — banned by the owner's infrastructure law:
   "stop using Python and Shell, never again"; shell may only carry one binary).
   Owner ruling 2026-12-10 (PLAN part 291): the LOC walls measure CODE-ONLY text — lines after
   blanking comments and string/char literals. Raw physical counts are reported as secondary
   information only. Wall NUMBERS are unchanged (never renegotiated):
       bean tier (bean_backend + bean_scanner + bean) <= 760
       kernel (shared functor)                          <= 1550
       bean footprint (kernel + bean)                   <= 2000
       mean footprint (kernel + mean tier)              <= 2000
   A missing audited source is a violation in itself: a firewall that certifies nothing when
   the audited artifact is absent is worse than no firewall.
   Exit codes: 0 = all walls hold, 1 = a wall is exceeded or an audited source is missing,
   2 = usage error. Stdlib only; built by dune, runnable standalone. *)

let ident_char c =
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' || c = '\''

type st = Normal | Comment of int | InString

let blank out a b = for k = a to b do Bytes.set out k ' ' done

(* one line in, one line out (same length, same line count): comment/string/char-literal
   text becomes spaces; code text is preserved verbatim *)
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
  let rec go i =
    if i >= n then false
    else if s.[i] <> ' ' && s.[i] <> '\t' && s.[i] <> '\r' then true
    else go (i + 1)
  in
  go 0

(* (raw_lines, code_only_lines) for a file; None when the source is missing *)
let file_loc path =
  if not (Sys.file_exists path) then None
  else begin
    let ic = open_in path in
    let st = ref Normal in
    let raw = ref 0 in
    let code = ref 0 in
    (try
       while true do
         let l = input_line ic in
         incr raw;
         let s, st' = strip_line l !st in
         st := st';
         if has_code s then incr code
       done
     with End_of_file -> ());
    close_in ic;
    Some (!raw, !code)
  end

let sum paths =
  List.fold_left
    (fun (acc_r, acc_c, missing) p ->
      match file_loc p with
      | None -> (acc_r, acc_c, missing + 1)
      | Some (r, c) -> (acc_r + r, acc_c + c, missing))
    (0, 0, 0) paths

let fail = ref 0

let check root label cap paths =
  let r, c, missing = sum (List.map (Filename.concat root) paths) in
  if missing > 0 then begin
    Printf.eprintf "locgate: %s — %d audited source(s) MISSING (a missing source certifies nothing)\n"
      label missing;
    fail := 1
  end
  else if c <= cap then
    Printf.printf "locgate: %s = %d code-only lines (budget %d) OK [raw %d]\n" label c cap r
  else begin
    Printf.eprintf "locgate: %s = %d code-only lines (budget %d) EXCEEDED [raw %d]\n" label c cap r;
    fail := 1
  end

let bean_tier = [ "bean/bean_backend.ml"; "bean/bean_scanner.ml"; "bean/bean.ml" ]
let kernel_src = [ "kernel/kernel.ml" ]
let mean_tier =
  [ "mean/mean_backend.ml"; "mean/mean.ml"; "mean/mean_scanner.ml"; "mean/mean_shared.ml" ]

let () =
  if Array.length Sys.argv > 2 then begin
    prerr_endline "usage: locgate [ROOT]  (ROOT defaults to .)";
    exit 2
  end;
  let root = if Array.length Sys.argv = 2 then Sys.argv.(1) else "." in
  check root "bean tier (bean_backend+bean_scanner+bean)" 760 bean_tier;
  check root "kernel (shared functor)" 1550 kernel_src;
  check root "bean footprint (kernel+bean)" 2000 (kernel_src @ bean_tier);
  check root "mean footprint (kernel+mean)" 2000 (kernel_src @ mean_tier);
  if !fail = 0 then begin
    print_string "locgate: GREEN (metric: code-only per owner ruling 2026-12-10; raw reported only)\n";
    exit 0
  end
  else exit 1
