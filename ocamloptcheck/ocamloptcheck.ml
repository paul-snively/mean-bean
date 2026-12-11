(* ocamloptcheck — the bare-ocamlopt firewall as an audited OCaml gate binary (retirement port
   of scripts/ocamlopt-check.sh, owner infrastructure order 2026-12-10; PLAN part 299 ladder).
   Tooling-only, NOT part of either verifier's audited footprint (like tests/, locgate/, corpcheck/).
   Semantics mirrored line by line from the shell leg:
   1. the four audited sources must exist (kernel/kernel.ml, bean/bean_backend.ml,
      bean/bean_scanner.ml, bean/bean.ml); a MISSING audited source is a VIOLATION (exit 1),
      never a skip - the shell's rule ("a firewall that passes when the audited artifact is
      absent is worse than no firewall").
   2. copy the four files to a fresh tmp dir; compile them there with
      ocamlopt -O2 -o bean kernel.ml bean_backend.ml bean_scanner.ml bean.ml
      via Unix.create_process (PATH ocamlopt = the opam switch env; NO -I, NO findlib, NO shell).
   3. the wait status must be WEXITED with code 0; the produced bean must exist and be non-empty.
   4. tmp dir removed either way; green line printed.
   5.4 Unix facts learned this session: Unix.create_process takes FILE_DESCRIPTORS and returns
   the pid (int); reap with Unix.wait (); Unix also shadows stdin/stdout/stderr - this tool
   deliberately does NOT `open Unix` and qualifies every Unix reference explicitly.
   Exit codes: 0 green, 1 violation (missing source / compile failure / missing output),
   2 usage/precondition tool error (fail closed, locgate/corpcheck convention). Stdlib + Unix. *)

let violation msg = (Printf.eprintf "ocamlopt-check: %s\n" msg; exit 1)
let usage_err msg = (Printf.eprintf "ocamlopt-check: %s\n" msg; exit 2)

let sources = ["kernel/kernel.ml"; "bean/bean_backend.ml"; "bean/bean_scanner.ml"; "bean/bean.ml"]

let read_lines path =
  let ic = open_in path in
  let rec go acc =
    match input_line ic with l -> go (l :: acc) | exception End_of_file -> (close_in ic; List.rev acc)
  in
  go []

let copy_file src dst =
  let ic = open_in_bin src in
  let n = in_channel_length ic in
  let s = really_input_string ic n in
  close_in ic;
  let oc = open_out_bin dst in
  output_string oc s;
  close_out oc

let rec rm_dir dir =
  Array.iter
    (fun name ->
      let p = Filename.concat dir name in
      if Sys.is_directory p then (rm_dir p; Unix.rmdir p) else Unix.unlink p)
    (Sys.readdir dir);
  Unix.rmdir dir

let () =
  if Array.length Sys.argv > 2 then usage_err "usage: ocamloptcheck [ROOT]";
  let root = if Array.length Sys.argv = 2 then Sys.argv.(1) else "." in
  let missing =
    List.filter (fun s -> not (Sys.file_exists (Filename.concat root s))) sources
  in
  if missing <> [] then
    violation
      "kernel/kernel.ml, bean/bean_backend.ml, bean/bean_scanner.ml and/or bean/bean.ml MISSING (missing audited source is a violation, not a skip)";
  let tmp = Filename.temp_dir "ocamloptcheck" "" in
  (try
     (* copy FLAT, exactly like the shell leg (cp ... "$tmp"/): the ocamlopt command below
        references the basenames kernel.ml / bean_backend.ml / ... — the repo-relative
        subdirectories must NOT be recreated in tmp (that was the real bug: ENOENT). *)
     List.iter (fun s -> copy_file (Filename.concat root s) (Filename.concat tmp (Filename.basename s))) sources;
     (* Unix.create_process closes the descriptors it is handed - NEVER pass the tool's own
        stdin/stdout/stderr (that silently kills the gate's stdout; learned the hard way).
        The child gets its own fds: /dev/null for stdin, a dedicated error log for output. *)
     let devnull = Unix.openfile "/dev/null" [Unix.O_RDWR] 0 in
     let errp = Filename.temp_file "ocamloptcheck" ".err" in
     let errfd = Unix.openfile errp [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] 0o644 in
     (* mirror the shell leg's `( cd "$tmp" && ocamlopt ... )`: the child inherits our CWD *)
     Sys.chdir tmp;
     let _pid =
       Unix.create_process "ocamlopt"
         [|"ocamlopt"; "-O2"; "-o"; "bean"; "kernel.ml"; "bean_backend.ml"; "bean_scanner.ml"; "bean.ml"|]
         devnull errfd errfd
     in
     let status = snd (Unix.wait ()) in
     (try Unix.close devnull with _ -> ());
     (try Unix.close errfd with _ -> ());
     let dump_err_and_fail msg =
       (try
          List.iter print_endline (read_lines errp)
        with _ -> ());
       (try Sys.remove errp with _ -> ());
       rm_dir tmp;
       violation msg
     in
     (match status with
      | Unix.WEXITED 0 -> ()
      | Unix.WEXITED c -> dump_err_and_fail (Printf.sprintf "bare ocamlopt exited with code %d" c)
      | Unix.WSIGNALED s -> dump_err_and_fail (Printf.sprintf "bare ocamlopt killed by signal %d" s)
      | Unix.WSTOPPED s -> dump_err_and_fail (Printf.sprintf "bare ocamlopt stopped by signal %d" s));
     (try Sys.remove errp with _ -> ());
     let bean = Filename.concat tmp "bean" in
     if not (Sys.file_exists bean) then (rm_dir tmp; violation "bare ocamlopt produced no bean binary");
     let sz = (Unix.stat bean).st_size in
     if sz <= 0 then (rm_dir tmp; violation "bare ocamlopt produced an empty bean binary");
     rm_dir tmp;
     Printf.printf "ocamlopt-check: bean built with bare ocamlopt (no -I flags, no findlib; binary %d bytes)\n" sz
   with e -> (try rm_dir tmp with _ -> (); usage_err (Printf.sprintf "tool error: %s" (Printexc.to_string e))))
