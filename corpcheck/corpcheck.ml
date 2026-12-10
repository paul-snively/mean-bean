(* corpcheck.ml — the corpora gate as an OCaml binary (owner ruling 2026-12-10: retire
   scripts/corpora-check.sh; gate-safe landing, sequenced after locgate). Tooling-only:
   like tests/ and locgate/, NOT part of either verifier's audited footprint.

   Semantics mirrored from scripts/corpora-check.sh (92 lines, read 2026-12-10):
   1. Table tests/corpora/expected.tsv rows (rel, want, tag), tab-separated; a row with an
      EMPTY rel is skipped for execution (shell `[ -n "$rel" ]`); every non-empty row is policed.
   2. Fixture resolution: rel starting "local/" -> tests/corpora/<rel>; else tests/corpora/arena/<rel>.
      A missing fixture is a gate failure, never a skip.
   3. Lanes (owner 2026-11-30 / 2026-12-01 / 2026-12-09): tag containing "slow-ok" -> RLIMIT_AS
      6,000,000 kB / 600 s; else 2,000,000 kB / 30 s.
   4. Envelope: the cap is set in the forked CHILD between fork and execv (binds the checker,
      never the harness; rlim_max set too). Verdicts from the wait4 status only: 0 accept,
      1 reject, 2 decline; ANY other exit, signal, or wall kill -> timeout. A pinned timeout row
      means exactly "no verdict inside the envelope".
   5. Safety law: a bad/ fixture exiting 0 with an EMPTY tag column is the failure line
      "BAD fixture accepted without gap tag" (shell `[ -z "$tag" ]`, no trimming).
   6. slow-ok rows print measured wall and peak RSS in gate output (wait4 rusage, not
      /usr/bin/time).
   7. Cross-check: sorted FIRST FIELDS of every table line (mirrors `cut -f1`, including empty
      fields from blank lines) == sorted .ndjson set under tests/corpora/arena (arena-relative)
      plus tests/corpora/local files prefixed "local/".
   8. Exit: 0 all match; 1 >=1 failure (count printed); 2 missing precondition (bean or table).
      Deliberate delta from the shell (which used 1 for preconditions): the carrier and CI treat
      any nonzero as failure; 2 keeps "build first" distinguishable. Same convention as locgate.
   Other deliberate deltas, recorded in PLAN: wall measured on CLOCK_MONOTONIC (ms) instead of
   the shell's coarse SECONDS; the wall kill is SIGKILL (verdict unchanged — timeout either
   way); stdout+stderr both captured to one temp file. *)

external setrlimit_as_kb : int64 -> unit = "caml_setrlimit_as_kb"
external monotonic_ms : unit -> int = "caml_monotonic_ms"
external nap : float -> unit = "caml_nap"
external wait4_nb : int -> int array = "caml_wait4_nb"   (* [| kind; code; maxrss_kB; cpu_ms |] *)

open Unix

let read_lines path =
  let ic = open_in path in
  let rec go acc = match input_line ic with l -> go (l :: acc) | exception End_of_file -> close_in ic; List.rev acc
  in go []

let has_needle needle s =
  let n = String.length needle and m = String.length s in
  let rec go i = i + n <= m && (String.sub s i n = needle || go (i + 1)) in
  go 0

let is_local rel = String.starts_with ~prefix:"local/" rel

(* mirrors find -name '*.ndjson': any name ending in ".ndjson" *)
let ends_ndjson name =
  let n = String.length name in
  n >= 7 && String.sub name (n - 7) 7 = ".ndjson"

(* recursive .ndjson walk, like the shell's find pair *)
let rec walk dir acc =
  if not (Sys.file_exists dir) then acc
  else
    Array.fold_left
      (fun acc name ->
        let p = Filename.concat dir name in
        if Sys.is_directory p then walk p acc
        else if ends_ndjson name then p :: acc else acc)
      acc (Sys.readdir dir)

type row = { rel : string; want : string; tag : string; path : string; slow : bool }

(* ---- the run: child applies RLIMIT_AS after fork, before exec; parent polls wait4 ---- *)
let run bean path ulimit_kb wall_s =
  let errp = Filename.temp_file "corpcheck" ".err" in
  let errfd = openfile errp [O_WRONLY; O_CREAT; O_TRUNC] 0o644 in
  match fork () with
  | 0 ->
      (try
         dup2 errfd Unix.stdout; dup2 errfd Unix.stderr;
         setrlimit_as_kb (Int64.of_int ulimit_kb);
         execv bean [| bean; path |]
       with e -> (Printf.eprintf "corpcheck child: %s\n" (Printexc.to_string e); exit 127))
  | pid ->
      close errfd;
      let t0 = monotonic_ms () in
      let wall_ms = int_of_float (wall_s *. 1000.) in
      let rec poll () =
        let w = wait4_nb pid in
        if w.(0) <> 0 then (w, false)
        else if monotonic_ms () - t0 > wall_ms then begin
          (try kill pid Sys.sigkill with _ -> ());
          let rec reap () = let w = wait4_nb pid in if w.(0) = 0 then (nap 0.01; reap ()) else w in
          (reap (), true)
        end
        else begin nap 0.02; poll () end
      in
      let w, killed = poll () in
      let wall = float_of_int (monotonic_ms () - t0) /. 1000. in
      let peak = w.(2) in
      (try Sys.remove errp with _ -> ());
      let got =
        if killed then "timeout"
        else match w.(0), w.(1) with
        | 1, 0 -> "accept" | 1, 1 -> "reject" | 1, 2 -> "decline" | _, _ -> "timeout"
      in
      (got, wall, peak)

let () =
  (* CLI: corpcheck [ROOT] [--ledger FILE]. The ledger is DIFFERENTIAL INSTRUMENTATION only: one row per
     policed pin (rel, expected, got, lane, wall, peak). The gate surface (slow-row prints, mismatches,
     "all N match", exit 0/1/2) is untouched — verdicts remain exit-code-only. *)
  let root = ref "." in
  let ledger = ref "" in
  let rec argp i =
    if i >= Array.length Sys.argv then ()
    else
      let a = Sys.argv.(i) in
      if a = "--ledger" then
        if i + 1 < Array.length Sys.argv then (ledger := Sys.argv.(i + 1); argp (i + 2))
        else (prerr_endline "corpcheck: --ledger needs a file"; exit 2)
      else if i = 1 && not (String.starts_with ~prefix:"--" a) then (root := a; argp (i + 1))
      else (Printf.eprintf "corpcheck: usage: corpcheck [ROOT] [--ledger FILE]\n"; exit 2)
  in
  argp 1;
  let root = !root in
  let bean = Filename.concat root "_build/default/bean/bean.exe" in
  let table = Filename.concat root "tests/corpora/expected.tsv" in
  if not (Sys.file_exists bean) then (Printf.eprintf "corpcheck: build bean first (dune build)\n"; exit 2);
  if not (Sys.file_exists table) then (Printf.eprintf "corpcheck: missing %s\n" table; exit 2);
  let lines = read_lines table in
  let rows =
    List.filter_map
      (fun l ->
        match String.split_on_char '\t' l with
        | rel :: rest when rel <> "" ->
            let want = match rest with w :: _ -> w | [] -> "" in
            let tag = match rest with _ :: t :: _ -> t | _ -> "" in
            let path =
              if is_local rel then Filename.concat root ("tests/corpora/" ^ rel)
              else Filename.concat root ("tests/corpora/arena/" ^ rel)
            in
            Some { rel; want; tag; path; slow = has_needle "slow-ok" tag }
        | _ -> None)
      lines
  in
  let lod =
    if !ledger <> "" then begin
      let oc = open_out !ledger in
      Printf.fprintf oc "rel\twant\tgot\tlane\twall_s\tpeak_kB\n";
      oc
    end
    else Stdlib.stdout
  in
  let fails = ref 0 in
  List.iter
    (fun r ->
      if not (Sys.file_exists r.path) then begin
        Printf.printf "corpcheck: MISSING fixture %s\n" r.rel; incr fails
      end
      else begin
        let (ulimit_kb, wall) = if r.slow then (6000000, 600.) else (2000000, 30.) in
        let got, w, peak = run bean r.path ulimit_kb wall in
        if !ledger <> "" then
          Printf.fprintf lod "%s\t%s\t%s\t%s\t%.2f\t%d\n" r.rel r.want got
            (if r.slow then "slow" else "default") w peak;
        if got <> r.want then begin
          Printf.printf "corpcheck: %s expected=%s got=%s\n" r.rel r.want got; incr fails
        end;
        let stem = if is_local r.rel then String.sub r.rel 6 (String.length r.rel - 6) else r.rel in
        if got = "accept" && String.starts_with ~prefix:"bad/" stem && r.tag = "" then begin
          Printf.printf "corpcheck: BAD fixture accepted without gap tag: %s\n" r.rel; incr fails
        end;
        if r.slow then Printf.printf "corpcheck: %s got=%s %.2fs peak=%dkB\n" r.rel got w peak
      end)
    rows;
  (* table/tree cross-check: FIRST FIELD of EVERY table line, mirroring `cut -f1 | sort` *)
  let field1 l = match String.split_on_char '\t' l with x :: _ -> x | [] -> "" in
  let listed = List.sort String.compare (List.map field1 lines) in
  let arena_base = Filename.concat root "tests/corpora/arena" in
  let local_base = Filename.concat root "tests/corpora/local" in
  let strip p base = String.sub p (String.length base + 1) (String.length p - String.length base - 1) in
  let actual =
    List.sort String.compare
      (List.map (fun p -> strip p arena_base) (walk arena_base [])
      @ List.map (fun p -> "local/" ^ strip p local_base) (walk local_base []))
  in
  if listed <> actual then begin
    Printf.printf "corpcheck: table/fixture-tree mismatch:\n";
    let rec show a b n =
      if n > 10 then () else match a, b with
      | x :: xs, y :: ys -> if x <> y then (Printf.printf "  only-in-table: %s   only-on-disk: %s\n" x y; show xs ys (n + 1)) else show xs ys n
      | x :: xs, [] -> Printf.printf "  only-in-table: %s\n" x; show xs [] (n + 1)
      | [], y :: ys -> Printf.printf "  only-on-disk: %s\n" y; show [] ys (n + 1)
      | [], [] -> ()
    in show listed actual 0;
    incr fails
  end;
  if !ledger <> "" then close_out lod;
  if !fails = 0 then begin
    Printf.printf "corpcheck: all %d pinned fixtures match\n" (List.length rows);
    exit 0
  end
  else begin
    Printf.printf "corpcheck: %d failure(s)\n" !fails;
    exit 1
  end
