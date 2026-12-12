(* bean.ml — the Stdlib-only Lean 4 verifier driver; bean's audited footprint is
   kernel.ml + bean_backend.ml + bean_scanner.ml + this file; declarations enter
   the environment only through the kernel's checked-add entry points.
   Exit codes (Lean Kernel Arena convention): 0 accepted | 1 rejected (invalid)
   | 2 declined (outside bean's claims) | >=3/crash: checker bug. A raised
   Out_of_memory exits 3: an OOM is never reported as a verdict (exit 2). *)

module S = Bean_scanner.Scan (Bean_backend.Bean_backend)

let () =
  if Array.length Sys.argv <> 2 then begin
    Printf.eprintf "usage: bean FILE|-   (exit 0 accept, 1 reject, 2 declined)\n";
    exit 2
  end;
  let file = Sys.argv.(1) in let ic = if file = "-" then stdin
    else (try open_in file with Sys_error e -> Printf.eprintf "bean: %s\n" e; exit 2) in let sc = S.create () in
  let lineno = ref 0 in let rec loop () = (* tail-recursive: no stack growth on 17M-line exports *)
    match input_line ic with
    | line -> incr lineno;
        if line <> "" then S.process sc line; loop () | exception End_of_file -> () in (try
     loop ();
     exit 0
   with
   | Bean_scanner.Scan m -> Printf.eprintf "bean: declined: %s (at line %d)\n" m !lineno; exit 2
   | Bean_scanner.Bad m -> Printf.eprintf "bean: rejected: %s (at line %d)\n" m !lineno; exit 1
   | Kernel.TypeError m -> Printf.eprintf "bean: rejected: %s (at line %d)\n" m !lineno; exit 1
   | Kernel.Declined m -> Printf.eprintf "bean: declined: %s (at line %d)\n" m !lineno; exit 2
   | Out_of_memory -> Printf.eprintf "bean: out of memory (crash class, not a verdict)\n"; exit 3
   | Stack_overflow -> Printf.eprintf "bean: stack exhausted (crash class, not a verdict)\n"; exit 3)
