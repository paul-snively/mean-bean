(* kernel_tests.ml — P1 law suite for the shared kernel: universe-level
   algebra and the substitution engine, checked by QCheck2 properties over
   the bean backend instance of Kernel.Make, plus deep-term stack-safety
   unit tests (chasing-tail.md contract: no call-stack growth on deep
   spines). *)

module TB = Bean_backend.Bean_backend
module K = Kernel.Make (TB)

open QCheck2

(* ---------- printing (for counterexample triage) ---------- *)

let rec string_of_level l =
  let open K.Level in
  match view l with
  | TB.LZero -> "0" | TB.LParam p -> p
  | TB.LSucc x -> "S(" ^ string_of_level x ^ ")"
  | TB.LMax (a, b) -> "max(" ^ string_of_level a ^ ", " ^ string_of_level b ^ ")"
  | TB.LIMax (u, v) -> "imax(" ^ string_of_level u ^ ", " ^ string_of_level v ^ ")"

let pp_expr e =
  let rec go d e =
    if d > 6 then "…"
    else
      match TB.view e with
      | TB.BVar k -> "BVar " ^ string_of_int k
      | TB.FVar (id, nm, _) -> "FVar " ^ string_of_int id ^ "(" ^ nm ^ ")"
      | TB.Sort l -> "Sort (" ^ string_of_level l ^ ")"
      | TB.Const (n, ls) ->
          "Const " ^ n ^ "(" ^ String.concat "," (List.map string_of_level ls) ^ ")"
      | TB.App (f, a) -> "(" ^ go (d + 1) f ^ " " ^ go (d + 1) a ^ ")"
      | TB.Lam (n, ty, bd) -> "(lam " ^ n ^ " : " ^ go (d + 1) ty ^ ". " ^ go (d + 1) bd ^ ")"
      | TB.Pi (n, dom, cod) -> "(pi " ^ n ^ " : " ^ go (d + 1) dom ^ ". " ^ go (d + 1) cod ^ ")"
      | TB.Let (n, ty, v, bd) ->
          "(let " ^ n ^ " : " ^ go (d + 1) ty ^ " = " ^ go (d + 1) v ^ " in "
          ^ go (d + 1) bd ^ ")"
      | TB.Proj (n, i, e') -> "Proj " ^ n ^ "." ^ string_of_int i ^ " " ^ go (d + 1) e'
      | TB.Other _ -> "Other"
  in
  go 0 e

(* ---------- generators (raw, unnormalized inputs) ---------- *)

open Gen

let gen_lvl_name = oneof_list [ "u"; "v"; "w" ]
let gen_bvar_idx = oneof_list [ 0; 1; 2; 3 ]
let gen_fvar_id = oneof_list [ 1; 2; 3 ]
let gen_binder_name = oneof_list [ "x"; "y" ]
let gen_const_name = oneof_list [ "c"; "Nat"; "Nat.add" ]

let rec gen_level d =
  oneof_weighted
    ((3, return (TB.mk_zero_level ()))
    :: (2, TB.mk_param_level <$> gen_lvl_name)
    :: if d > 0 then
         [ (2, TB.mk_succ_level <$> gen_level (d - 1))
         ; (2, TB.mk_max_level <$> gen_level (d - 1) <*> gen_level (d - 1))
         ; (1, TB.mk_imax_level <$> gen_level (d - 1) <*> gen_level (d - 1))
         ]
       else [])

(* imax-free fragment: Lean's is_geq (level.cpp v4.36.0) is a COMPLETE decision
   procedure here (the kernel's known incompleteness lives entirely in the imax
   rules — the reason lean4lean/nanoda implement fuller procedures). Level laws
   that are theorems of full level arithmetic (antisymmetry, transitivity) are
   quantified over this fragment; a kernel-measured counterexample disproves
   them when raw imax nodes are in scope: (0|v) leq (S v | 1) leq (S imax u v)
   with the composite non-leq — leanchecker's ctor-universe check (the kernel's
   is_geq call site) computes the same three verdicts (controls k2/k3/k5 in
   /tmp/opencode/leqctl, CI run 47511895828 found this organically). *)
let rec gen_level_imaxfree d =
  oneof_weighted
    ((3, return (TB.mk_zero_level ()))
    :: (2, TB.mk_param_level <$> gen_lvl_name)
    :: if d > 0 then
         [ (2, TB.mk_succ_level <$> gen_level_imaxfree (d - 1))
         ; (2, TB.mk_max_level <$> gen_level_imaxfree (d - 1) <*> gen_level_imaxfree (d - 1)) ]
       else [])

let rec gen_expr ?(allow_fvar = true) d =
  if d = 0 then
    oneof_weighted
      ((3, TB.mk_bvar <$> gen_bvar_idx)
      :: (2, TB.mk_sort <$> gen_level 2)
      :: (2, TB.mk_const <$> gen_const_name <*> list (gen_level 1))
      :: if allow_fvar then
           [ ( 1
             , TB.mk_fvar <$> gen_fvar_id <*> gen_binder_name
               <*> return (TB.mk_sort (TB.mk_zero_level ())) ) ]
         else [ (1, TB.mk_const <$> gen_const_name <*> list (gen_level 1)) ])
  else
    oneof_weighted
      ((2, TB.mk_bvar <$> gen_bvar_idx)
      :: (1, TB.mk_sort <$> gen_level 2)
      :: (1, TB.mk_const <$> gen_const_name <*> list (gen_level 1))
      :: (if allow_fvar then
            [ (1, TB.mk_fvar <$> gen_fvar_id <*> gen_binder_name
               <*> gen_expr ~allow_fvar (d - 1)) ]
          else [])
      @ [ (2, TB.mk_app <$> gen_expr ~allow_fvar (d - 1) <*> gen_expr ~allow_fvar (d - 1))
        ; ( 2
          , TB.mk_lam <$> gen_binder_name <*> gen_expr ~allow_fvar (d - 1)
            <*> gen_expr ~allow_fvar (d - 1) )
        ; ( 2
          , TB.mk_pi <$> gen_binder_name <*> gen_expr ~allow_fvar (d - 1)
            <*> gen_expr ~allow_fvar (d - 1) )
        ; ( 1
          , TB.mk_let <$> gen_binder_name <*> gen_expr ~allow_fvar (d - 1)
            <*> gen_expr ~allow_fvar (d - 1)
            <*> gen_expr ~allow_fvar (d - 1) )
        ; (1, TB.mk_proj <$> gen_const_name <*> oneof_list [ 0; 1 ]
           <*> gen_expr ~allow_fvar (d - 1))
        ])

let pair ga gb = (fun a b -> (a, b)) <$> ga <*> gb
let triple ga gb gc = (fun a b c -> (a, b, c)) <$> ga <*> gb <*> gc

(* ---------- QCheck2 test wiring ---------- *)

let p_level = Print.contramap string_of_level Print.string
let p_expr = Print.contramap pp_expr Print.string
let p_level2 = Print.pair p_level p_level
let p_level3 = Print.triple p_level p_level p_level
let p_name_level =
  Print.contramap (fun (p, l) -> p ^ " := " ^ string_of_level l) Print.string

let qtest name count print gen pred =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (Test.make ~name ~count ~print gen pred)

(* ---------- level laws ---------- *)

module L = K.Level

let lv = gen_level 4
let lv_if = gen_level_imaxfree 4

let level_tests =
  [ qtest "norm-idempotent" 400 p_level lv (fun l -> L.eq (L.norm (L.norm l)) (L.norm l))
  ; qtest "max-comm" 400 p_level2 (pair lv lv) (fun (a, b) -> L.eq (L.max a b) (L.max b a))
  ; qtest "max-assoc" 400 p_level3 (triple lv lv lv) (fun (a, b, c) ->
      L.eq (L.max (L.max a b) c) (L.max a (L.max b c)))
  ; qtest "zero-absorb" 400 p_level lv (fun l -> L.eq (L.max L.zero l) (L.norm l))
  ; qtest "succ-max-swap" 400 p_level2 (pair lv lv) (fun (a, b) ->
      L.eq (L.max (L.succ a) (L.succ b)) (L.succ (L.max a b)))
  ; qtest "imax-zero-is-zero" 400 p_level lv (fun a -> L.eq (L.imax a L.zero) L.zero) (* #14613 *)
  ; qtest "imax-succ-is-max" 400 p_level2 (pair lv lv) (fun (a, b) ->
      let lhs = L.imax a (L.succ b) in
      let rhs = L.max (L.norm a) (L.succ (L.norm b)) in
      L.leq lhs rhs && L.leq rhs lhs)
  ; qtest "leq-refl" 400 p_level lv (fun l -> L.leq l l)
  ; qtest "leq-zero" 400 p_level lv (fun l -> L.leq L.zero (L.norm l))
  ; qtest "leq-max-left" 400 p_level2 (pair lv lv) (fun (a, b) -> L.leq (L.norm a) (L.max a b))
  ; qtest "leq-antisym" 400 p_level2 (pair lv_if lv_if) (fun (a, b) ->
      not (L.leq a b && L.leq b a) || L.eq (L.norm a) (L.norm b))
  (* transitivity is quantified imax-free — see the gen_level_imaxfree note; kept for the
     historical 4.36 incompleteness coverage (4.38's geq is complete on imax). *)
  ; qtest "leq-trans" 400 p_level3 (triple lv_if lv_if lv_if)
      (fun (a, b, c) -> not (L.leq a b && L.leq b c) || L.leq a c)
  ; qtest "subst-param-atom" 400 p_name_level (pair gen_lvl_name lv) (fun (p, l) ->
      L.eq (L.subst_param (L.param p) p l) (L.norm l))
  (* kernel geq ground truth on raw imax nodes — every verdict below is a pinned-4.38 control
     (ctor universe check = the kernel's only is_geq call site; battery records/446/captures/
     leqctl446/k*.lean measured 2026-12-23: k1 ACCEPT, k2-k5 REJECT, k6 ACCEPT, k7 REJECT).
     4.38's canonical decision proves the imax laws 4.36 could not: v ≤ succ (imax u v) now
     HOLDS (k6), where 4.36's RHS-only incompleteness rejected. *)
  ; Alcotest.test_case "geq-kernel-spots" `Quick (fun () ->
      let u = L.param "u" and v = L.param "v" in
      let r = L.imax (L.imax u v) (L.succ L.zero) in
      (L.geq r L.zero && L.geq r (L.succ L.zero)
      && not (L.geq r (L.succ u)) && not (L.geq r (L.succ v))
      && not (L.geq r (L.max (L.succ v) (L.succ L.zero)))
      && L.leq (L.max L.zero v) (L.succ (L.imax u v)))
      |> Alcotest.check Alcotest.bool "kernel geq spots" true) ]

(* ---------- substitution engine ---------- *)

(* gen bodies contain FVar ids 1..3; park the kernel's fresh counter above
   them so fresh ids never collide with generated ones *)
let () = for _ = 1 to 1000 do ignore (K.fresh_id ()) done

let fresh_fv () =
  let id = K.fresh_id () in
  (id, TB.mk_fvar id "x" (TB.mk_sort (TB.mk_zero_level ())))

let subst_tests =
  [ qtest "open-then-abstract-identity" 500 p_expr (gen_expr ~allow_fvar:true 4)
      (fun body ->
        (* opening removes the binder, re-anchoring the body (outer refs
           decrement); abstracting rebinds the FVar to its depth. The round
           trip is the body re-anchored — exactly `body[BVar 0 / binder]`. *)
        let id, fv = fresh_fv () in
        let opened = K.subst_bvar0 body fv in
        let closed = K.abstract_fvar opened id in
        TB.expr_eq closed (K.subst_bvar0 body (TB.mk_bvar 0)))
  ; qtest "abstract-kills-fresh-fvar" 500 p_expr (gen_expr ~allow_fvar:false 4)
      (fun body ->
        let id, fv = fresh_fv () in
        let closed = K.abstract_fvar (K.subst_bvar0 body fv) id in
        not (K.has_fvar closed))
  ; qtest "open-replaces-outer-bvar" 500 p_expr (gen_expr ~allow_fvar:false 4)
      (fun body ->
        (* wrap in a lam; opening it must replace exactly the occurrences
           that referred to the new outer binder *)
        let body' = TB.mk_lam "z" (TB.mk_sort (TB.mk_zero_level ())) body in
        let id, fv = fresh_fv () in
        let opened = K.subst_bvar0 body' fv in
        match TB.view opened with
        | TB.Lam (_, _, bd) -> not (K.has_fvar (K.abstract_fvar bd id))
        | _ -> assert false)
  ]

(* ---------- deterministic level arithmetic spot checks ---------- *)

let level_spot () =
  let open K.Level in
  let u = param "u" and v = param "v" in
  assert (leq (succ zero) (succ u));
  assert (not (leq (succ u) zero));
  assert (leq u (max u v));
  assert (not (leq (max u v) u)); (* v is not covered by u *)
  (* Max(u, S v) does not normalize to a succ: v may be zero *)
  assert (not (is_zero (max u (succ v))));
  (* substitution making imax collapse: IMax(u, S v) with the param "u" := 0 *)
  assert (eq (subst_param (imax u (succ v)) "u" zero) (max zero (succ v)))

(* ---------- deep structures: the no-stack-overflow contract ---------- *)

let deep_apps () =
  let n = 200_000 in
  let spine = ref (TB.mk_const "f" []) in
  for _ = 1 to n do spine := TB.mk_app !spine (TB.mk_bvar 0) done;
  let id, fv = fresh_fv () in
  let opened = K.subst_bvar0 !spine fv in
  let head, elims = K.peel opened in
  (match TB.view head with TB.Const ("f", []) -> () | _ -> assert false);
  assert (List.length elims = n);
  assert (List.for_all
            (fun k -> match k with K.SArg a -> (match TB.view a with TB.FVar (i, _, _) -> i = id | _ -> false) | _ -> false)
            elims)

let deep_lam_telescope () =
  let n = 100_000 in
  let body = ref (TB.mk_bvar (n - 1)) in
  for _ = n - 2 downto 0 do body := TB.mk_lam "x" (TB.mk_sort (TB.mk_zero_level ())) !body done;
  (* opening the outermost binder must not touch the call stack *)
  let id, fv = fresh_fv () in
  ignore (K.subst_bvar0 !body fv);
  assert (id > 0)

let deep_levels () =
  let n = 200_000 in
  let l = ref (TB.mk_zero_level ()) in
  for _ = 1 to n do l := TB.mk_succ_level !l done;
  let ln = K.Level.norm !l in
  assert (K.Level.leq ln ln);
  assert (K.Level.leq (TB.mk_zero_level ()) ln);
  assert (not (K.Level.leq ln (TB.mk_zero_level ())));
  assert (K.Level.eq (K.Level.norm !l) ln);
  (* deep Max nesting with few distinct params: 100k raw nesting stresses the
     recursive 4.38 normalize/Canonical path; equality of the flattened form is
     decided by the Canonical branch (nesting order is canonicalisation-internal) *)
  let m = ref (TB.mk_param_level "p0") in
  for i = 1 to 100_000 do
    m := TB.mk_max_level !m (TB.mk_param_level ("p" ^ string_of_int (i mod 4)))
  done;
  let mn = K.Level.norm !m in
  assert (K.Level.leq !m mn && K.Level.leq mn !m);
  assert (K.Level.eq mn (K.Level.norm mn));
  let m4 = K.Level.(max (max (param "p0") (param "p1")) (max (param "p2") (param "p3"))) in
  assert (K.Level.eq mn m4)

let () =
  Alcotest.run "kernel"
    [ ("level_laws", level_tests)
    ; ("level_spot", [ Alcotest.test_case "spot" `Quick level_spot ])
    ; ("subst_laws", subst_tests)
    ; ( "deep_terms"
      , [ Alcotest.test_case "apps-200k" `Quick deep_apps
        ; Alcotest.test_case "lam-telescope-100k" `Quick deep_lam_telescope
        ; Alcotest.test_case "levels-200k" `Quick deep_levels
        ] )
    ]
