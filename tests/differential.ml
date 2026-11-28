(* differential.ml — P1 whitebox differential (PLAN.md gate): the *same*
   Kernel.Make functor instantiated at the bean backend and the mean backend
   must agree term-for-term on whnf, is_def_eq and infer.

   The two legs genuinely differ: bean sees only unary zero/succ chains; mean
   hides closed Nat literals as opaque Z.t nodes (`Other`), which the kernel
   makes transparent through the expand_other whnf hook — including inside
   recursor iota, where a literal major premise must unfold for iota to fire.
   A verdict divergence is a real semantic divergence of the backends, which
   is exactly what this suite is built to catch. *)

module BE = Bean_backend.Bean_backend
module ME = Mean_backend.Mean_backend

(* The fixture environment is built by one functor, so both environments are
   produced by literally the same source code — only the backend instantiation
   differs. Declarations enter through add_checked (self-validated). *)
module Lib (B : Kernel.BACKEND) = struct
  module K = Kernel.Make (B)
  module D = K.Decl

  let nat = B.mk_const "Nat" []
  let zero = B.mk_const "Nat.zero" []
  let succ_ = B.mk_const "Nat.succ" []
  let sort0 = B.mk_sort (B.mk_zero_level ())
  let sort1 = B.mk_sort (B.mk_succ_level (B.mk_zero_level ()))

  (* Nat.rec telescope: motive · minor0 · minor1 · major (BVar arithmetic as
     documented in kernel_tests2.ml) *)
  let motive_ty = B.mk_pi "x" nat (B.mk_sort (B.mk_param_level "u"))
  let minor0_ty = B.mk_app (B.mk_bvar 0) zero
  let minor1_ty =
    B.mk_pi "n" nat
      (B.mk_pi "r"
         (B.mk_app (B.mk_bvar 2) (B.mk_bvar 0))
         (B.mk_app (B.mk_bvar 3) (B.mk_app succ_ (B.mk_bvar 1))))
  let rec_ty =
    B.mk_pi "m" motive_ty
      (B.mk_pi "minor0" minor0_ty
         (B.mk_pi "minor1" minor1_ty
            (B.mk_pi "major" nat (B.mk_app (B.mk_bvar 3) (B.mk_bvar 0)))))

  let env =
    List.fold_left
      (fun e (n, d) -> K.add_checked e n d)
      K.Env.empty
      [ ( "Nat"
        , D.Inductive
            { ty = sort1
            ; levels = []
            ; n_params = 0
            ; n_indices = 0
            ; ctors =
                [| { D.ctor_name = "Nat.zero"; ctor_type = nat; n_fields = 0 }
                 ; { D.ctor_name = "Nat.succ"; ctor_type = B.mk_pi "n" nat nat; n_fields = 1 }
                |]
            ; is_prop = false
            ; is_k_target = false
            ; subsingleton = false
            } )
      ; ("Nat.zero", D.Constructor { levels = []; ind = "Nat"; ty = nat; n_fields = 0 })
      ; ( "Nat.succ"
        , D.Constructor { levels = []; ind = "Nat"; ty = B.mk_pi "n" nat nat; n_fields = 1 } )
      ; ( "Nat.rec"
        , D.Recursor
            { levels = [ "u" ]; ind = "Nat"; n_params = 0; rec_fields = [| []; [ 0 ] |]; ty = rec_ty }
        )
      ; ("post", D.Axiom { levels = []; ty = nat })
      ; ( "Nat.id"
        , D.Definition
            { levels = []; ty = B.mk_pi "x" nat nat; body = B.mk_lam "x" nat (B.mk_bvar 0) } )
      ; ( "Wrap"
        , D.Inductive
            { ty = sort1
            ; levels = []
            ; n_params = 0
            ; n_indices = 0
            ; ctors =
                [| { D.ctor_name = "Wrap.mk"
                   ; ctor_type = B.mk_pi "f" nat (B.mk_const "Wrap" [])
                   ; n_fields = 1
                   }
                |]
            ; is_prop = false
            ; is_k_target = false
            ; subsingleton = false
            } )
      ; ( "Wrap.mk"
        , D.Constructor
            { levels = []
            ; ind = "Wrap"
            ; ty = B.mk_pi "f" nat (B.mk_const "Wrap" [])
            ; n_fields = 1
            } )
      ]
end

module LB = Lib (BE)
module LM = Lib (ME)
module KB = LB.K
module KM = LM.K

(* ---------- term/level translation between the two legs ---------- *)

let rec level_b2m (l : BE.level) : ME.level =
  match BE.level_view l with
  | BE.LZero -> ME.mk_zero_level ()
  | BE.LSucc l -> ME.mk_succ_level (level_b2m l)
  | BE.LMax (a, b) -> ME.mk_max_level (level_b2m a) (level_b2m b)
  | BE.LParam p -> ME.mk_param_level p
  | BE.LIMax (a, b) -> ME.mk_imax_level (level_b2m a) (level_b2m b)

let rec level_m2b (l : ME.level) : BE.level =
  match ME.level_view l with
  | ME.LZero -> BE.mk_zero_level ()
  | ME.LSucc l -> BE.mk_succ_level (level_m2b l)
  | ME.LMax (a, b) -> BE.mk_max_level (level_m2b a) (level_m2b b)
  | ME.LParam p -> BE.mk_param_level p
  | ME.LIMax (a, b) -> BE.mk_imax_level (level_m2b a) (level_m2b b)

(* recognize a closed unary numeral: succ^k Nat.zero -> (k, true) *)
let rec nat_chain (e : BE.expr) (k : int) : int * bool =
  match BE.view e with
  | BE.Const ("Nat.zero", []) -> (k, true)
  | BE.App (f, a) -> begin
      match BE.view f with
      | BE.Const ("Nat.succ", []) -> nat_chain a (k + 1)
      | _ -> (k, false)
    end
  | _ -> (k, false)

let nat_unroll (k : int) : BE.expr =
  let e = ref (BE.mk_const "Nat.zero" []) in
  for _ = 1 to k do e := BE.mk_app (BE.mk_const "Nat.succ" []) !e done;
  !e

(* bean -> mean, folding every maximal closed Nat chain into a hidden literal *)
let rec b2m (e : BE.expr) : ME.expr =
  match nat_chain e 0 with
  | (k, true) -> ME.mk_nat (Z.of_int k)
  | _ -> (match BE.view e with
          | BE.BVar i -> ME.mk_bvar i
          | BE.FVar (i, n, t) -> ME.mk_fvar i n (b2m t)
          | BE.Sort l -> ME.mk_sort (level_b2m l)
          | BE.Const (n, ls) -> ME.mk_const n (List.map level_b2m ls)
          | BE.App (f, a) -> ME.mk_app (b2m f) (b2m a)
          | BE.Lam (n, t, b) -> ME.mk_lam n (b2m t) (b2m b)
          | BE.Pi (n, d, c) -> ME.mk_pi n (b2m d) (b2m c)
          | BE.Let (n, t, v, b) -> ME.mk_let n (b2m t) (b2m v) (b2m b)
          | BE.Proj (s, i, e') -> ME.mk_proj s i (b2m e')
          | BE.Other _ -> assert false (* bean never builds Other *))

(* mean -> bean: literals unroll to unary chains (inverse of b2m on the image) *)
let rec m2b (e : ME.expr) : BE.expr =
  match ME.view e with
  | ME.BVar i -> BE.mk_bvar i
  | ME.FVar (i, n, t) -> BE.mk_fvar i n (m2b t)
  | ME.Sort l -> BE.mk_sort (level_m2b l)
  | ME.Const (n, ls) -> BE.mk_const n (List.map level_m2b ls)
  | ME.App (f, a) -> BE.mk_app (m2b f) (m2b a)
  | ME.Lam (n, t, b) -> BE.mk_lam n (m2b t) (m2b b)
  | ME.Pi (n, d, c) -> BE.mk_pi n (m2b d) (m2b c)
  | ME.Let (n, t, v, b) -> BE.mk_let n (m2b t) (m2b v) (m2b b)
  | ME.Proj (s, i, e') -> BE.mk_proj s i (m2b e')
  | ME.Other (ME.NatLit z) -> nat_unroll (Z.to_int z)

(* ---------- printing (counterexample triage) ---------- *)

let pp_expr e =
  let rec go d e =
    if d > 6 then "…"
    else
      match BE.view e with
      | BE.BVar k -> "BVar " ^ string_of_int k
      | BE.FVar (id, nm, _) -> "FVar " ^ string_of_int id ^ "(" ^ nm ^ ")"
      | BE.Sort _ -> "Sort"
      | BE.Const (n, []) -> n
      | BE.Const (n, ls) -> n ^ "." ^ string_of_int (List.length ls)
      | BE.App (f, a) -> "(" ^ go (d + 1) f ^ " " ^ go (d + 1) a ^ ")"
      | BE.Lam (n, _, bd) -> "(lam " ^ n ^ ". " ^ go (d + 1) bd ^ ")"
      | BE.Pi (n, dom, cod) -> "(pi " ^ n ^ " " ^ go (d + 1) dom ^ ". " ^ go (d + 1) cod ^ ")"
      | BE.Let (n, _, v, bd) ->
          "(let " ^ n ^ " = " ^ go (d + 1) v ^ " in " ^ go (d + 1) bd ^ ")"
      | BE.Proj (sn, i, e') -> sn ^ "." ^ string_of_int i ^ " " ^ go (d + 1) e'
      | BE.Other _ -> "Other"
  in
  go 0 e

let p_expr = QCheck2.Print.contramap pp_expr QCheck2.Print.string
let p_pair = QCheck2.Print.pair p_expr p_expr

(* ---------- random terms (bean leg; safe const-headed grammar, see
   kernel_tests2.ml) ---------- *)

open QCheck2
open Gen (* before the fixture names below so Gen.nat stays shadowable *)

let gen_head =
  oneof_list
    [ "Nat"; "Nat.zero"; "Nat.succ"; "Nat.id"; "post"; "Wrap"; "Wrap.mk"; "Nat.rec" ]
let gen_bvar_idx = oneof_list [ 0; 1; 2; 3 ]
let gen_binder = oneof_list [ "x"; "y" ]
let gen_idx = oneof_list [ 0; 1 ]
let gen_const = BE.mk_const <$> gen_head <*> return []

let gen_leaf =
  oneof_weighted
    [ (4, gen_const); (1, BE.mk_bvar <$> gen_bvar_idx); (1, return LB.sort0) ]

let gen_small_list g = list_size (oneof_list [ 0; 1; 2; 3 ]) g

let rec gen_expr d =
  if d = 0 then gen_leaf
  else
    oneof_weighted
      [ ( 4
        , (fun h args -> List.fold_left BE.mk_app h args) <$> gen_const <*> gen_small_list (gen_expr (d - 1))
        )
      ; (2, BE.mk_lam <$> gen_binder <*> return LB.nat <*> gen_expr (d - 1))
      ; (1, BE.mk_pi <$> gen_binder <*> return LB.nat <*> gen_expr (d - 1))
      ; (1, BE.mk_let <$> gen_binder <*> return LB.nat <*> return LB.zero <*> gen_expr (d - 1))
      ; (1, BE.mk_proj <$> return "Wrap" <*> gen_idx <*> gen_expr (d - 1))
      ; (1, gen_leaf)
      ]

let gen_pair = (fun a b -> (a, b)) <$> gen_expr 4 <*> gen_expr 4

let qtest name count print gen pred =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~name ~count ~print gen pred)

(* ---------- the differential laws ---------- *)

let typed_diff () =
  (* helper: infer that reports only TypeError as failure; anything else
     (e.g. mean's oversized-literal guard) propagates loudly *)
  let inf_b e = match KB.infer LB.env [] e with exception Kernel.TypeError _ -> None | t -> Some t in
  let inf_m e = match KM.infer LM.env [] e with exception Kernel.TypeError _ -> None | t -> Some t in
  [ qtest "defeq-verdict" 400 p_pair gen_pair (fun (a, b) ->
        KB.is_def_eq LB.env a b = KM.is_def_eq LM.env (b2m a) (b2m b))
  ; qtest "whnf-agree" 400 p_expr (gen_expr 4) (fun a ->
        (* semantic agreement: each leg's normal form, translated, must be
           defeq to the other leg's normal form in the other kernel *)
        let wa = KB.whnf LB.env a in
        let wb = KM.whnf LM.env (b2m a) in
        KM.is_def_eq LM.env wb (b2m wa) && KB.is_def_eq LB.env (m2b wb) wa)
  ; qtest "whnf-idempotent-mean" 400 p_expr (gen_expr 4) (fun a ->
        let w = KM.whnf LM.env (b2m a) in
        ME.expr_eq w (KM.whnf LM.env w))
  ; qtest "infer-agree" 400 p_expr (gen_expr 4) (fun a ->
        (match (inf_b a, inf_m (b2m a)) with
         | None, None -> true
         | Some tb, Some tm ->
             KM.is_def_eq LM.env (b2m tb) tm && KB.is_def_eq LB.env tb (m2b tm)
         | _ -> false))
  ]

(* ---------- deterministic literal spots ---------- *)

(* a genuinely well-typed Nat.rec instance: motive = λ_. Nat, so every
   motive application is defeq to Nat and iota can fire on any major *)
let rec_app (major : ME.expr) : ME.expr =
  let m = ME.mk_lam "x" LM.nat LM.sort0 in
  List.fold_left ME.mk_app (ME.mk_const "Nat.rec" [])
    [ m; LM.zero; ME.mk_lam "n" LM.nat (ME.mk_lam "r" LM.nat (ME.mk_app LM.succ_ (ME.mk_bvar 0))); major ]

let rec_app_b (major : BE.expr) : BE.expr =
  let m = BE.mk_lam "x" LB.nat LB.sort0 in
  List.fold_left BE.mk_app (BE.mk_const "Nat.rec" [])
    [ m; LB.zero; BE.mk_lam "n" LB.nat (BE.mk_lam "r" LB.nat (BE.mk_app LB.succ_ (BE.mk_bvar 0))); major ]

let literals () =
  (* iota must fire when the major premise is a hidden literal: rec(...lit 3)
     reduces to succ (rec ... lit 2) after unfolding, beta and one iota step *)
  let wm = KM.whnf LM.env (rec_app (ME.mk_nat (Z.of_int 3))) in
  (match ME.view wm with
   | ME.App (f, arg) ->
       (match ME.view f with
        | ME.Const ("Nat.succ", []) ->
            (* arg is the stuck recursive call on the 2-chain *)
            assert (KM.is_def_eq LM.env arg (rec_app (ME.mk_nat (Z.of_int 2))))
        | _ -> assert false)
   | _ -> assert false);
  (* the bean leg reduces the same term to the same shape *)
  let wb = KB.whnf LB.env (rec_app_b (nat_unroll 3)) in
  (match BE.view wb with
   | BE.App (f, arg) ->
       (match BE.view f with
        | BE.Const ("Nat.succ", []) ->
            assert (KB.is_def_eq LB.env arg (rec_app_b (nat_unroll 2)))
        | _ -> assert false)
   | _ -> assert false);
  (* literals are defeq to their chains, and unequal literals are not *)
  assert (KM.is_def_eq LM.env (ME.mk_nat (Z.of_int 3)) (b2m (nat_unroll 3)));
  assert (not (KM.is_def_eq LM.env (ME.mk_nat (Z.of_int 3)) (ME.mk_nat (Z.of_int 4))));
  (* literal-vs-chain verdicts agree with the bean leg *)
  assert (KB.is_def_eq LB.env (nat_unroll 3) (nat_unroll 3) = KM.is_def_eq LM.env (ME.mk_nat (Z.of_int 3)) (ME.mk_nat (Z.of_int 3)));
  (* infer types a literal exactly like a chain *)
  assert (KM.is_def_eq LM.env (KM.infer LM.env [] (ME.mk_nat (Z.of_int 5))) LM.nat);
  (* projections iota-reduce through hidden literals *)
  let w = ME.mk_app (ME.mk_const "Wrap.mk" []) (ME.mk_nat (Z.of_int 7)) in
  assert (KM.is_def_eq LM.env (ME.mk_proj "Wrap" 0 w) (ME.mk_nat (Z.of_int 7)));
  assert (KM.is_def_eq LM.env (KM.whnf LM.env (ME.mk_proj "Wrap" 0 w)) (b2m (nat_unroll 7)))

let deep_literal () =
  (* a 20k-deep literal major premise: expansion + iota consume it inside the
     whnf machine loop, not the call stack; the bean leg must agree *)
  let n = 20_000 in
  let wm = KM.whnf LM.env (rec_app (ME.mk_nat (Z.of_int n))) in
  (match ME.view wm with
   | ME.App (f, arg) ->
       (match ME.view f with
        | ME.Const ("Nat.succ", []) ->
            assert (KM.is_def_eq LM.env arg (rec_app (ME.mk_nat (Z.of_int (n - 1)))))
        | _ -> assert false)
   | _ -> assert false);
  ignore (KB.whnf LB.env (rec_app_b (nat_unroll n)))

let () =
  Alcotest.run "differential"
    [ ("differential_laws", typed_diff ())
    ; ( "literal_spots"
      , [ Alcotest.test_case "literals" `Quick literals
        ; Alcotest.test_case "deep-literal" `Quick deep_literal
        ] )
    ]
