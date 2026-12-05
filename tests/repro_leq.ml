(* Deterministic repro of the CI leq-trans counterexample:
   a = 0 | v   b = S^1 v | S^1 0   c = S^1 imax(u, v) *)
module TB = Bean_backend.Bean_backend
module K = Kernel.Make (TB)
module L = K.Level

let () =
  let p u = L.param u in
  let a = L.max (L.zero) (p "v") in
  let b = L.max (L.succ (p "v")) (L.succ L.zero) in
  let c = L.succ (L.imax (p "u") (p "v")) in
  let go x y xn yn =
    try Printf.printf "leq %s %s -> %b\n" xn yn (L.leq x y)
    with e -> Printf.printf "EXN on leq %s %s: %s\n" xn yn (Printexc.to_string e)
  in
  go a b "a" "b"; go b c "b" "c"; go a c "a" "c";
  (* also the exact generator route: raw TB construction then the same leq *)
  let ra = TB.mk_max_level (TB.mk_zero_level ()) (TB.mk_param_level "v") in
  let rb = TB.mk_max_level (TB.mk_succ_level (TB.mk_param_level "v"))
             (TB.mk_succ_level (TB.mk_zero_level ())) in
  let rc = TB.mk_succ_level (TB.mk_imax_level (TB.mk_param_level "u") (TB.mk_param_level "v")) in
  let go2 x y xn yn =
    try (try Printf.printf "raw leq %s %s -> %b\n" xn yn (L.leq x y)
         with e -> Printf.printf "EXN on raw leq %s %s: %s\n" xn yn (Printexc.to_string e))
    with e -> Printf.printf "CTOR EXN %s %s: %s\n" xn yn (Printexc.to_string e)
  in
  go2 ra rb "ra" "rb"; go2 rb rc "rb" "rc"; go2 ra rc "ra" "rc"
