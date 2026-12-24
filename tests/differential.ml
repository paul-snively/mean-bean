(* differential.ml — P1 whitebox differential (PLAN.md gate): the *same*
   Kernel.Make functor instantiated at the bean backend and the mean backend
   must agree term-for-term on whnf, is_def_eq and infer.

   The two legs genuinely differ: bean carries numerals in its Stdlib
   decimal-limb Nat module; mean carries them as Zarith Z.t `Other` nodes.
   The kernel drives both through the same nat_fold/offset/ctor_form hook
   positions, so a verdict divergence is a real semantic divergence of the
   backends — exactly what this suite is built to catch — and the decimal
   strings are the translation-free anchor: bean's schoolbook arithmetic is
   policed against GMP on every literal the suite touches. *)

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
            ; subsingleton = false; is_rec = false

            ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None
            } )
      ; ("Nat.zero", D.Constructor { levels = []; ind = "Nat"; ty = nat; n_fields = 0 })
      ; ( "Nat.succ"
        , D.Constructor { levels = []; ind = "Nat"; ty = B.mk_pi "n" nat nat; n_fields = 1 } )
      ; ( "Nat.rec"
        , D.Recursor
            { levels = [ "u" ]; ind = "Nat"; n_params = 0; rec_fields = [| []; [ 0 ] |]; ty = rec_ty
            ; n_motives = 1; n_minors = 0; n_indices = 0; flat_rules = [||] }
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
            ; subsingleton = false; is_rec = false

            ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None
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

let nat_unroll (k : int) : BE.expr =
  let e = ref (BE.mk_const "Nat.zero" []) in
  for _ = 1 to k do e := BE.mk_app (BE.mk_const "Nat.succ" []) !e done;
  !e

(* bean -> mean: representation-preserving structural translation. It must NOT
   pre-fold closed chains into literals: a bare `Nat.zero` sitting in the head
   position of a (garbage) application would become an applied Lit node only on
   the mean side, and the legs would diverge for harness reasons rather than
   kernel ones. Each leg's own whnf does Lean's folding; `other_show`/
   `mk_nat_lit` across the decimal anchor bridge the nodes the kernels built. *)
let rec b2m (e : BE.expr) : ME.expr =
  match BE.view e with
  | BE.BVar i -> ME.mk_bvar i
  | BE.FVar (i, n, t) -> ME.mk_fvar i n (b2m t)
  | BE.Sort l -> ME.mk_sort (level_b2m l)
  | BE.Const (n, ls) -> ME.mk_const n (List.map level_b2m ls)
  | BE.App (f, a) -> ME.mk_app (b2m f) (b2m a)
  | BE.Lam (n, t, b) -> ME.mk_lam n (b2m t) (b2m b)
  | BE.Pi (n, d, c) -> ME.mk_pi n (b2m d) (b2m c)
  | BE.Let (n, t, v, b) -> ME.mk_let n (b2m t) (b2m v) (b2m b)
  | BE.Proj (s, i, e') -> ME.mk_proj s i (b2m e')
  | BE.Other o -> begin
      match BE.other_show o with
      | Some `Nat d -> ME.mk_nat (Z.of_string d)
      | Some `Str s -> Option.get (ME.mk_str_lit s)
      | None -> assert false
    end

(* mean -> bean: literals translate across the decimal anchor (inverse of b2m
   on the image); chains stay chains; BA literals across the lowercase-hex anchor *)
let ba_hex s = let n = String.length s in let o = Bytes.make (2 * n) '0' in
  String.iteri (fun i c -> let v = Char.code c in let d x = if x < 10 then 48 + x else 87 + x in
    Bytes.set o (2 * i) (Char.chr (d (v / 16))); Bytes.set o (2 * i + 1) (Char.chr (d (v land 15)))) s;
  Bytes.to_string o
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
  | ME.Other (ME.NatLit z) -> Option.get (BE.mk_nat_lit (Z.to_string z))
  | ME.Other (ME.StrLit s) -> Option.get (BE.mk_str_lit s)
  | ME.Other (ME.BALit s) -> Option.get (BE.mk_ba_lit (ba_hex s))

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
      | BE.Other o -> begin
          match BE.other_show o with
          | Some `Nat d -> "lit " ^ d
          | Some `Str s -> "str " ^ s
          | None -> "Other"
        end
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

(* nonneg ints concatenated: literals up to ~38 digits, well inside bean's cap *)
let gen_nat_lit =
  QCheck2.Gen.map2
    (fun a b -> Option.get (BE.mk_nat_lit (string_of_int a ^ string_of_int b)))
    QCheck2.Gen.nat QCheck2.Gen.nat

let gen_leaf =
  oneof_weighted
    [ (4, gen_const); (1, BE.mk_bvar <$> gen_bvar_idx); (1, return LB.sort0); (2, gen_nat_lit) ]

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
  let inf_b e = match KB.infer LB.env false [] e with exception Kernel.TypeError _ -> None | t -> Some t in
  let inf_m e = match KM.infer LM.env false [] e with exception Kernel.TypeError _ -> None | t -> Some t in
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

(* motive = λ_. Wrap with Wrap.mk-valued cases: iota still fires on a literal
   major, but the recursive result is a constructor application, so reduce_nat
   has nothing to fold and the whnf stops at `Wrap.mk` over the stuck call *)
let wrap_app_m (major : ME.expr) : ME.expr =
  let m = ME.mk_lam "x" LM.nat (ME.mk_const "Wrap" []) in
  let step =
    ME.mk_lam "n" LM.nat
      (ME.mk_lam "r" (ME.mk_const "Wrap" []) (ME.mk_app (ME.mk_const "Wrap.mk" []) (ME.mk_bvar 0)))
  in
  List.fold_left ME.mk_app (ME.mk_const "Nat.rec" [])
    [ m; ME.mk_app (ME.mk_const "Wrap.mk" []) LM.zero; step; major ]

let wrap_app_b (major : BE.expr) : BE.expr =
  let m = BE.mk_lam "x" LB.nat (BE.mk_const "Wrap" []) in
  let step =
    BE.mk_lam "n" LB.nat
      (BE.mk_lam "r" (BE.mk_const "Wrap" []) (BE.mk_app (BE.mk_const "Wrap.mk" []) (BE.mk_bvar 0)))
  in
  List.fold_left BE.mk_app (BE.mk_const "Nat.rec" [])
    [ m; BE.mk_app (BE.mk_const "Wrap.mk" []) LB.zero; step; major ]

let nat_value_m (e : ME.expr) : Z.t =
  match ME.view e with ME.Other (ME.NatLit z) -> z | _ -> assert false

(* a bean literal as its decimal string — the translation-free anchor *)
let dec_of_b (e : BE.expr) : string =
  match BE.view e with
  | BE.Other o -> (match BE.other_show o with Some `Nat d -> d | _ -> assert false)
  | _ -> assert false

let literals () =
  (* Lean tc436 reduce_nat WHNFS the succ argument before folding, so the
     iota+fold cascade on `lit 3` collapses into a single literal: the
     Lean-faithful whnf of that recursion is `lit 3`, in both legs *)
  assert (Z.equal (nat_value_m (KM.whnf LM.env (rec_app (ME.mk_nat (Z.of_int 3))))) (Z.of_int 3));
  assert (dec_of_b (KB.whnf LB.env (rec_app_b (nat_unroll 3))) = "3");
  assert (dec_of_b (KB.whnf LB.env (rec_app_b (Option.get (BE.mk_nat_lit "3")))) = "3");
  (* iota genuinely fired on the literal major: with the constructor-valued
     motive there is nothing to fold, and reaching `Wrap.mk stuck-call` at all
     requires the literal major to convert through ctor_form *)
  let wm = KM.whnf LM.env (wrap_app_m (ME.mk_nat (Z.of_int 3))) in
  let wb = KB.whnf LB.env (wrap_app_b (Option.get (BE.mk_nat_lit "3"))) in
  (match ME.view wm with
   | ME.App (f, _) -> (match ME.view f with ME.Const ("Wrap.mk", []) -> () | _ -> assert false)
   | _ -> assert false);
  (match BE.view wb with
   | BE.App (f, _) -> (match BE.view f with BE.Const ("Wrap.mk", []) -> () | _ -> assert false)
   | _ -> assert false);
  (* the two normal forms agree across the backends *)
  assert (KM.is_def_eq LM.env wm (b2m wb));
  assert (KB.is_def_eq LB.env wb (m2b wm));
  (* literals are defeq to their chains, and unequal literals are not *)
  assert (KM.is_def_eq LM.env (ME.mk_nat (Z.of_int 3)) (b2m (nat_unroll 3)));
  assert (not (KM.is_def_eq LM.env (ME.mk_nat (Z.of_int 3)) (ME.mk_nat (Z.of_int 4))));
  (* infer types a literal exactly like a chain *)
  assert (KM.is_def_eq LM.env (KM.infer LM.env false [] (ME.mk_nat (Z.of_int 5))) LM.nat);
  assert (KB.is_def_eq LB.env (KB.infer LB.env false [] (Option.get (BE.mk_nat_lit "5"))) LB.nat);
  (* projections iota-reduce through hidden literals *)
  let w = ME.mk_app (ME.mk_const "Wrap.mk" []) (ME.mk_nat (Z.of_int 7)) in
  assert (KM.is_def_eq LM.env (ME.mk_proj "Wrap" 0 w) (ME.mk_nat (Z.of_int 7)));
  assert (KM.is_def_eq LM.env (KM.whnf LM.env (ME.mk_proj "Wrap" 0 w)) (b2m (nat_unroll 7)));
  (* bean's NATIVE literal path: literals are defeq to (unequal to) the chains *)
  assert (KB.is_def_eq LB.env (Option.get (BE.mk_nat_lit "3")) (nat_unroll 3));
  assert (KB.is_def_eq LB.env (nat_unroll 4) (Option.get (BE.mk_nat_lit "4")));
  assert (not (KB.is_def_eq LB.env (Option.get (BE.mk_nat_lit "3")) (nat_unroll 4)))

let deep_literal () =
  (* a 20k-deep literal major: iota+fold consume it inside the whnf machine
     loop; the bean leg never materialises the unary chain, and both legs land
     on the same decimal value *)
  let n = 20_000 in
  assert (Z.equal (nat_value_m (KM.whnf LM.env (rec_app (ME.mk_nat (Z.of_int n))))) (Z.of_int n));
  let wb = KB.whnf LB.env (rec_app_b (Option.get (BE.mk_nat_lit (string_of_int n)))) in
  assert (dec_of_b wb = string_of_int n);
  assert (KB.is_def_eq LB.env wb (KB.whnf LB.env (rec_app_b (nat_unroll n))));
  assert (KB.is_def_eq LB.env (Option.get (BE.mk_nat_lit (string_of_int n))) (nat_unroll n));
  assert (not (KB.is_def_eq LB.env (Option.get (BE.mk_nat_lit (string_of_int n))) (nat_unroll (n + 1))))

(* whnf-fold of literal arithmetic: bean's decimal limbs vs mean's Zarith vs
   the expected value computed OUTSIDE the kernels; per ruling 2026-12-12a every
   feasible fold AGREES in both kernels (the pre-12a "claim gap" declines are retired) *)
let arith_spot () =
  let cases =
    [ ( "Nat.add", "999999999", "1", `Nat "1000000000" )
    ; ( "Nat.add", "18446744073709551615", "1", `Nat "18446744073709551616" )
    ; ( "Nat.sub", "5", "9", `Nat "0" )
    ; ( "Nat.sub", "100000000000000000000", "99999999999999999999", `Nat "1" )
    ; ( "Nat.mul", "4294967296", "4294967296", `Nat "18446744073709551616" )
    ; ( "Nat.mul", "99999999999", "99999999999", `Nat "9999999999800000000001" )
    ; ( "Nat.succ", "18446744073709551615", "", `Nat "18446744073709551616" )
    ; ( "Nat.beq", "10000000000000000000", "10000000000000000001", `Bool false )
    ; ( "Nat.ble", "10000000000000000001", "10000000000000000000", `Bool false )
    ; ( "Nat.ble", "10000000000000000000", "10000000000000000001", `Bool true )
    ]
  in
  List.iter
    (fun (op, x, y, expect) ->
      let xs = List.filter_map (fun s -> if s = "" then None else Some s) [ x; y ] in
      let wb =
        KB.whnf LB.env (List.fold_left BE.mk_app (BE.mk_const op [])
          (List.map (fun s -> Option.get (BE.mk_nat_lit s)) xs))
      in
      let wm =
        KM.whnf LM.env (List.fold_left ME.mk_app (ME.mk_const op [])
          (List.map (fun s -> Option.get (ME.mk_nat_lit s)) xs))
      in
      match expect with
      | `Nat d ->
          let a = Z.of_string x in
          let ez =
            match op with
            | "Nat.add" -> Z.add a (Z.of_string y)
            | "Nat.sub" -> let r = Z.sub a (Z.of_string y) in if Z.sign r < 0 then Z.zero else r
            | "Nat.mul" -> Z.mul a (Z.of_string y)
            | _ -> Z.succ a
          in
          assert (Z.equal (Z.of_string d) ez);
          assert (KB.is_def_eq LB.env wb (Option.get (BE.mk_nat_lit d)));
          assert (KM.is_def_eq LM.env wm (Option.get (ME.mk_nat_lit d)))
      | `Bool b ->
          assert (KB.is_def_eq LB.env wb (BE.mk_const (if b then "Bool.true" else "Bool.false") []));
          assert (KM.is_def_eq LM.env wm (ME.mk_const (if b then "Bool.true" else "Bool.false") [])))
    cases;
  (* Ruling 2026-12-12a (PLAN 347): the "claim gap" is RETIRED — bean never declines pow. A feasible
     exponent must now COMPUTE in both kernels and agree with the external value; exponents whose
     result exceeds a machine are resource-class outcomes (bean's schoolbook grind), never asserted
     in a unit test (see tests/nat_props.ml grind_note; witnessed at the P9 torture legs instead). *)
  let p2b =
    KB.whnf LB.env (List.fold_left BE.mk_app (BE.mk_const "Nat.pow" [])
      [ Option.get (BE.mk_nat_lit "2"); Option.get (BE.mk_nat_lit "100001") ])
  in
  assert (KB.is_def_eq LB.env p2b (Option.get (BE.mk_nat_lit (Z.to_string (Z.pow (Z.of_int 2) 100001)))));
  let p2m =
    KM.whnf LM.env (List.fold_left ME.mk_app (ME.mk_const "Nat.pow" [])
      [ Option.get (ME.mk_nat_lit "2"); Option.get (ME.mk_nat_lit "100001") ])
  in
  assert (KM.is_def_eq LM.env p2m (Option.get (ME.mk_nat_lit (Z.to_string (Z.pow (Z.of_int 2) 100001)))));
  (* bean now verifies Nat.div with its own long division: agree, not decline *)
  let a = Z.of_string "100000000000000000000" and b = Z.of_string "1000000007" in
  let pb =
    KB.whnf LB.env (List.fold_left BE.mk_app (BE.mk_const "Nat.div" [])
      [ Option.get (BE.mk_nat_lit "100000000000000000000"); Option.get (BE.mk_nat_lit "1000000007") ])
  in
  assert (KB.is_def_eq LB.env pb (Option.get (BE.mk_nat_lit (Z.to_string (Z.div a b)))));
  let pm =
    KM.whnf LM.env (List.fold_left ME.mk_app (ME.mk_const "Nat.div" [])
      [ Option.get (ME.mk_nat_lit "100000000000000000000"); Option.get (ME.mk_nat_lit "1000000007") ])
  in
  assert (KM.is_def_eq LM.env pm (Option.get (ME.mk_nat_lit (Z.to_string (Z.div a b)))))

let () =
  Alcotest.run "differential"
    [ ("differential_laws", typed_diff ())
    ; ( "literal_spots"
      , [ Alcotest.test_case "literals" `Quick literals
        ; Alcotest.test_case "deep-literal" `Quick deep_literal
        ; Alcotest.test_case "arith-anchor" `Quick arith_spot
        ] )
    ]
