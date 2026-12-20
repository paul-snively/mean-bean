module B = Bean_backend.Bean_backend
module K = Kernel.Make (B)

let dump e =
  let rec go e =
    match B.view e with
    | B.BVar k -> Printf.sprintf "BVar %d" k
    | B.FVar (i, n, _) -> Printf.sprintf "FVar %d %s" i n
    | B.Sort _ -> "Sort0"
    | B.Const (n, _) -> n
    | B.App (f, a) -> Printf.sprintf "(%s %s)" (go f) (go a)
    | B.Lam (n, d, b) -> Printf.sprintf "lam %s : %s. %s" n (go d) (go b)
    | B.Pi (n, d, c) -> Printf.sprintf "pi %s : %s. %s" n (go d) (go c)
    | B.Let _ -> "let" | B.Proj _ -> "proj" | B.Other _ -> "other"
  in
  go e

let try_add env name d label =
  try
    let env = K.add_checked env name d in
    Printf.printf "accepted %s\n%!" label;
    env
  with Kernel.TypeError m ->
    Printf.printf "rejected %s: %s\n%!" label m;
    env

let () =
  let s0 = B.mk_sort K.Level.zero in
  let ty = B.mk_pi "p" s0 (B.mk_pi "h" (B.mk_bvar 0) (B.mk_bvar 1)) in
  let body = B.mk_lam "p" s0 (B.mk_lam "h" (B.mk_bvar 0) (B.mk_bvar 0)) in
  let tb = K.infer K.Env.empty false [] body in
  Printf.printf "ty = %s\n%!" (dump ty);
  Printf.printf "tb = %s\n%!" (dump tb);
  Printf.printf "expr_eq = %b\n%!" (B.expr_eq tb ty);
  Printf.printf "defeq = %b\n%!" (K.is_def_eq K.Env.empty tb ty);
  let _ = try_add K.Env.empty "pImp" (K.Decl.Theorem { levels = []; ty; body }) "pImp" in
  ()
