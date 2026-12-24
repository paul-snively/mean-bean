(* kernel_tests2.ml — P1 increment 2 suite: the whnf machine, the is_def_eq
   worklist, bidirectional inference and declaration checking.

   The fixture is a tiny "Nat library" environment whose declarations enter
   the Env only through Kernel.add_checked — so the environment itself is
   validated by the kernel under test (self-bootstrapping trust). Reduction
   laws run as QCheck2 properties over random terms; typing rules as
   accept/reject batteries on hand-built terms. *)

module TB = Bean_backend.Bean_backend
module K = Kernel.Make (TB)

open QCheck2
open Gen (* before the fixture names below: our `nat` must shadow Gen.nat *)

(* ---------- printing (counterexample triage) ---------- *)

let pp_expr e =
  let rec go d e =
    if d > 6 then "…"
    else
      match TB.view e with
      | TB.BVar k -> "BVar " ^ string_of_int k
      | TB.FVar (id, nm, _) -> "FVar " ^ string_of_int id ^ "(" ^ nm ^ ")"
      | TB.Sort _ -> "Sort"
      | TB.Const (n, []) -> n
      | TB.Const (n, ls) -> n ^ "." ^ string_of_int (List.length ls)
      | TB.App (f, a) -> "(" ^ go (d + 1) f ^ " " ^ go (d + 1) a ^ ")"
      | TB.Lam (n, _, bd) -> "(lam " ^ n ^ ". " ^ go (d + 1) bd ^ ")"
      | TB.Pi (n, dom, cod) -> "(pi " ^ n ^ " " ^ go (d + 1) dom ^ ". " ^ go (d + 1) cod ^ ")"
      | TB.Let (n, _, v, bd) ->
          "(let " ^ n ^ " = " ^ go (d + 1) v ^ " in " ^ go (d + 1) bd ^ ")"
      | TB.Proj (sn, i, e') -> sn ^ "." ^ string_of_int i ^ " " ^ go (d + 1) e'
      | TB.Other _ -> "Other"
  in
  go 0 e

let p_expr = QCheck2.Print.contramap pp_expr QCheck2.Print.string

(* ---------- fixture environment (self-validated via add_checked) ---------- *)

module D = K.Decl
module E = K.Env

let nat = TB.mk_const "Nat" []
let zero = TB.mk_const "Nat.zero" []
let succ_ = TB.mk_const "Nat.succ" []
let sort0 = TB.mk_sort (TB.mk_zero_level ())
let sort1 = TB.mk_sort (TB.mk_succ_level (TB.mk_zero_level ()))

(* Nat.rec telescope for the *universe-polymorphic* Lean recursor:
   levels ["u"], motive : Nat → Sort u, then minor0 · minor1 · major.
   BVar counts (index = binders crossed, counted through minor1's own binder):
   minor0_ty at depth 1 mentions m as BVar 0. minor1_ty is the *domain* of
   Pi minor1, so minor1's own binder does not enclose it: at its r-domain
   (depth 3, path m, minor0, n) m = BVar 2, n = BVar 0; at its r-codomain
   (depth 4, + r) m = BVar 3, n = BVar 1. The result at depth 4
   (path m, minor0, minor1, major) mentions m as BVar 3, major as BVar 0. *)
let motive_ty = TB.mk_pi "x" nat (TB.mk_sort (TB.mk_param_level "u"))
let minor0_ty = TB.mk_app (TB.mk_bvar 0) zero
let minor1_ty =
  TB.mk_pi "n" nat
    (TB.mk_pi "r"
       (TB.mk_app (TB.mk_bvar 2) (TB.mk_bvar 0))
       (TB.mk_app (TB.mk_bvar 3) (TB.mk_app succ_ (TB.mk_bvar 1))))
let rec_ty =
  TB.mk_pi "m" motive_ty
    (TB.mk_pi "minor0" minor0_ty
       (TB.mk_pi "minor1" minor1_ty
          (TB.mk_pi "major" nat (TB.mk_app (TB.mk_bvar 3) (TB.mk_bvar 0)))))

let mk_nat_ind =
  D.Inductive
    { ty = sort1
    ; levels = []
    ; n_params = 0
    ; n_indices = 0
    ; ctors =
        [| { D.ctor_name = "Nat.zero"; ctor_type = nat; n_fields = 0 }
         ; { D.ctor_name = "Nat.succ"; ctor_type = TB.mk_pi "n" nat nat; n_fields = 1 }
        |]
    ; is_prop = false
    ; is_k_target = false
    ; subsingleton = false; is_rec = false

    ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None
    }

let wrap_ty = TB.mk_const "Wrap" []
let mk_wrap_ind =
  D.Inductive
    { ty = sort1
    ; levels = []
    ; n_params = 0
    ; n_indices = 0
    ; ctors =
        [| { D.ctor_name = "Wrap.mk"
           ; ctor_type = TB.mk_pi "f" nat wrap_ty
           ; n_fields = 1
           }
        |]
    ; is_prop = false
    ; is_k_target = false
    ; subsingleton = false; is_rec = false

    ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None
    }

(* Prop-valued single-ctor structure carrying a data field: legal to declare
   (small-field policing lands with P2), but projecting its field out must be
   rejected — Lean's infer_proj Prop guard. *)
let eqp_ty = TB.mk_const "Eqp" []
let mk_eqp_ind =
  D.Inductive
    { ty = sort0
    ; levels = []
    ; n_params = 0
    ; n_indices = 0
    ; ctors =
        [| { D.ctor_name = "Eqp.intro"
           ; ctor_type = TB.mk_pi "a" nat eqp_ty
           ; n_fields = 1
           }
        |]
    ; is_prop = true
    ; is_k_target = false
    ; subsingleton = false; is_rec = false

    ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None
    }

let ctor levels ind ty n_fields = D.Constructor { levels; ind; ty; n_fields }

let env0 =
  List.fold_left
    (fun e (n, d) -> K.add_checked e n d)
    E.empty
    [ ("Nat", mk_nat_ind)
    ; ("Nat.zero", ctor [] "Nat" nat 0)
    ; ("Nat.succ", ctor [] "Nat" (TB.mk_pi "n" nat nat) 1)
    ; ( "Nat.rec"
      , D.Recursor { levels = [ "u" ]; ind = "Nat"; n_params = 0; rec_fields = [| []; [ 0 ] |]; ty = rec_ty
        ; n_motives = 1; n_minors = 0; n_indices = 0; flat_rules = [||] }
      )
    ; ("post", D.Axiom { levels = []; ty = nat })
    ; ("Ax", D.Axiom { levels = [ "u" ]; ty = TB.mk_sort (TB.mk_param_level "u") })
    ; ( "Nat.id"
      , D.Definition
          { levels = []; ty = TB.mk_pi "x" nat nat; body = TB.mk_lam "x" nat (TB.mk_bvar 0) }
      )
    ; ("Wrap", mk_wrap_ind)
    ; ("Wrap.mk", ctor [] "Wrap" (TB.mk_pi "f" nat wrap_ty) 1)
    ; ("Eqp", mk_eqp_ind)
    ; ("Eqp.intro", ctor [] "Eqp" (TB.mk_pi "a" nat eqp_ty) 1)
    ]

(* park the kernel's fresh-id counter above generated FVar ids (1..3) *)
let () = for _ = 1 to 1000 do ignore (K.fresh_id ()) done

(* ---------- random terms (safe grammar: App heads are always Const-headed,
   so beta can never build a self-application; whnf terminates on every
   generated term) ---------- *)

let gen_head_name =
  oneof_list [ "Nat"; "Nat.zero"; "Nat.succ"; "Nat.id"; "post"; "Wrap"; "Wrap.mk" ]
let gen_bvar_idx = oneof_list [ 0; 1; 2; 3 ]
let gen_binder = oneof_list [ "x"; "y" ]
let gen_struct_name = oneof_list [ "Nat"; "Wrap"; "Eqp"; "bogus" ]
let gen_idx = oneof_list [ 0; 1; 2 ]

(* App heads are ALWAYS constant-headed: a variable (or a lambda produced by
   delta-unfolding) can only ever land in an argument position, so no
   generated term can build a self-application. Without this discipline the
   generator can produce Ω (e.g. via `Nat.id (λx. x x) (λx. x x)`) and whnf
   diverges. *)
let gen_const = TB.mk_const <$> gen_head_name <*> return []

let gen_leaf =
  oneof_weighted
    [ (4, gen_const)
    ; (1, TB.mk_bvar <$> gen_bvar_idx)
    ; (1, return sort0)
    ]

let gen_small_list g = list_size (oneof_list [ 0; 1; 2; 3 ]) g

let rec gen_expr d =
  if d = 0 then gen_leaf
  else
    oneof_weighted
      [ ( 4
        , (fun h args -> List.fold_left TB.mk_app h args) <$> gen_const <*> gen_small_list (gen_expr (d - 1)) )
      ; (2, TB.mk_lam <$> gen_binder <*> return nat <*> gen_expr (d - 1))
      ; (1, TB.mk_pi <$> gen_binder <*> return nat <*> gen_expr (d - 1))
      ; (1, TB.mk_let <$> gen_binder <*> return nat <*> return zero <*> gen_expr (d - 1))
      ; (1, TB.mk_proj <$> gen_struct_name <*> gen_idx <*> gen_expr (d - 1))
      ; (1, gen_leaf)
      ]

let gen_pair = (fun a b -> (a, b)) <$> gen_expr 4 <*> gen_expr 4
let gen_triple =
  (fun a b c -> (a, (b, c))) <$> gen_expr 3 <*> gen_expr 3 <*> gen_expr 3

let qtest name count print gen pred =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~name ~count ~print gen pred)

let p_pair = QCheck2.Print.pair p_expr p_expr
let p_triple = QCheck2.Print.pair p_expr p_pair

(* ---------- whnf & is_def_eq laws ---------- *)

let reduction_tests =
  [ qtest "whnf-idempotent" 400 p_expr (gen_expr 4) (fun e ->
        TB.expr_eq (K.whnf env0 e) (K.whnf env0 (K.whnf env0 e)))
  ; qtest "defeq-reflects-whnf" 400 p_pair gen_pair (fun (a, b) ->
        K.is_def_eq env0 a b = K.is_def_eq env0 (K.whnf env0 a) (K.whnf env0 b))
  ; qtest "defeq-refl" 400 p_expr (gen_expr 4) (fun e -> K.is_def_eq env0 e e)
  ; qtest "defeq-sym" 400 p_pair gen_pair (fun (a, b) ->
        K.is_def_eq env0 a b = K.is_def_eq env0 b a)
  ; qtest "defeq-cong-app" 400 p_expr (gen_expr 4) (fun a ->
        K.is_def_eq env0 (TB.mk_app (TB.mk_const "post" []) a)
          (TB.mk_app (TB.mk_const "post" []) (K.whnf env0 a)))
  ; qtest "beta-law" 400 p_expr (gen_expr 4) (fun arg ->
        let body = TB.mk_app succ_ (TB.mk_bvar 0) in
        let lam = TB.mk_lam "x" nat body in
        TB.expr_eq (K.whnf env0 (TB.mk_app lam arg)) (K.whnf env0 (K.subst_bvar0 body arg)))
  ; qtest "zeta-law" 400 p_expr (gen_expr 4) (fun body ->
        let l = TB.mk_let "x" nat zero body in
        TB.expr_eq (K.whnf env0 l) (K.whnf env0 (K.subst_bvar0 body zero)))
  ; qtest "defeq-trans" 300 p_triple gen_triple (fun (a, (b, c)) ->
        not (K.is_def_eq env0 a b && K.is_def_eq env0 b c) || K.is_def_eq env0 a c)
  ; qtest "renaming-invariance" 400 p_pair gen_pair (fun (a, b) ->
        (* opening free BVar 0 on BOTH sides with the same fresh rigid FVar:
           the verdict must not depend on which fresh id was chosen *)
        let open_with f =
          (K.subst_bvar0 a (TB.mk_fvar f "r" nat), K.subst_bvar0 b (TB.mk_fvar f "r" nat))
        in
        let p1 = open_with 100001 in
        let p2 = open_with 100002 in
        K.is_def_eq env0 (fst p1) (snd p1) = K.is_def_eq env0 (fst p2) (snd p2))
  ; qtest "infer-whnf-sort" 400 p_expr (gen_expr 4) (fun e ->
        (* kernel soundness: every inferred type is itself typeable, and its
           inferred kind whnf's to a Sort *)
        match K.infer env0 false [] e with
        | exception Kernel.TypeError _ -> true
        | t -> (match K.infer env0 false [] t with
                | exception Kernel.TypeError _ -> false
                | k -> (match TB.view (K.whnf env0 k) with TB.Sort _ -> true | _ -> false)))
  ]

(* ---------- deterministic reduction / typing spot checks ---------- *)

let whnf_spot () =
  (* delta: Nat.id unfolds to its lambda *)
  assert (K.is_def_eq env0 (TB.mk_const "Nat.id" []) (TB.mk_lam "x" nat (TB.mk_bvar 0)));
  (* delta+beta+delta chain through the identity *)
  assert (K.is_def_eq env0 (TB.mk_app (TB.mk_const "Nat.id" []) zero) zero);
  (* arity mismatch keeps a universe-polymorphic constant stuck *)
  assert (TB.expr_eq (K.whnf env0 (TB.mk_const "Ax" [])) (TB.mk_const "Ax" []));
  (* eta: λx. succ x ≡ succ *)
  assert (K.is_def_eq env0 (TB.mk_lam "x" nat (TB.mk_app succ_ (TB.mk_bvar 0))) succ_);
  (* alpha via the same fresh id on both sides *)
  assert (K.is_def_eq env0 (TB.mk_lam "x" nat (TB.mk_bvar 0)) (TB.mk_lam "y" nat (TB.mk_bvar 0)));
  (* rigid locally-nameless vars: distinct ids are never equal *)
  let fv ty = TB.mk_fvar ty "e" nat in
  assert (not (K.is_def_eq env0 (fv 1001) (fv 1002)));
  (* universe params are rigid *)
  let lu = TB.mk_sort (TB.mk_param_level "u") and lv = TB.mk_sort (TB.mk_param_level "v") in
  assert (K.is_def_eq env0 lu lu);
  assert (not (K.is_def_eq env0 lu lv))

let iota_spot () =
  (* A well-typed Nat.rec instance at the Prop level:
     motive : Nat → Sort 0 with m n = Eqp; zcase : Eqp; scase : Nat → Eqp → Eqp.
     Nat.rec m z s (succ zero) ~> s zero (Nat.rec m z s zero) *)
  let motive = TB.mk_lam "x" nat eqp_ty in
  let zcase = TB.mk_app (TB.mk_const "Eqp.intro" []) zero in
  let scase = TB.mk_lam "n" nat (TB.mk_lam "h" eqp_ty (TB.mk_bvar 0)) in
  let major = TB.mk_app succ_ zero in
  let rec_app args =
    List.fold_left TB.mk_app (TB.mk_const "Nat.rec" [ TB.mk_zero_level () ])
      (motive :: zcase :: scase :: args)
  in
  (* typing: infer accepts the whole application with type (m major) = Eqp *)
  assert (K.is_def_eq env0 (K.infer env0 false [] (rec_app [ major ])) eqp_ty);
  let r1 = K.whnf env0 (rec_app [ major ]) in
  let expected = TB.mk_app (TB.mk_app scase zero) (rec_app [ zero ]) in
  assert (K.is_def_eq env0 r1 expected);
  (* whnf proceeds all the way: scase betas away, the stuck recursive call remains *)
  assert (K.is_def_eq env0 r1 (rec_app [ zero ]));
  (* Nat.rec m z s zero ~> z (zero ctor: no fields, no recursive calls) *)
  assert (K.is_def_eq env0 (K.whnf env0 (rec_app [ zero ])) zcase);
  (* Proj over a constructor application reduces by iota *)
  let w = TB.mk_app (TB.mk_const "Wrap.mk" []) zero in
  assert (K.is_def_eq env0 (K.whnf env0 (TB.mk_proj "Wrap" 0 w)) zero);
  (* ... and is_def_eq sees it too *)
  assert (K.is_def_eq env0 (TB.mk_proj "Wrap" 0 w) zero)

(* ---------- Quot fixture: the four reserved primitive constants ---------- *)
(* Types in kernel application form — implicit binders explicit:
   lift α β r f h q, ind α r motive h q. The h argument is a placeholder
   (no Eq in this fixture), so the tests exercise iota shape, not h typing. *)
let lv0 = [ TB.mk_succ_level (TB.mk_zero_level ()) ]  (* instantiate u := 1: carrier lives in Type, so proof irrelevance cannot mask stuck quotients *)
let sort_u = TB.mk_sort (TB.mk_param_level "u")
let a_ty = TB.mk_const "A" []
let rel_ty t = TB.mk_pi "a" t sort0
let quot_c ls t r = TB.mk_app (TB.mk_app (TB.mk_const "Quot" ls) t) r

let ty_quot = TB.mk_pi "α" sort_u (TB.mk_pi "r" (rel_ty (TB.mk_bvar 0)) sort_u)
let ty_mk =
  TB.mk_pi "α" sort_u
    (TB.mk_pi "r" (rel_ty (TB.mk_bvar 0))
       (TB.mk_pi "a" (TB.mk_bvar 1) (quot_c [ TB.mk_param_level "u" ] (TB.mk_bvar 2) (TB.mk_bvar 1))))
(* binder depths in ty_lift telescope: r's dom sees α=BVar1, β=BVar0;
   x's codomain (under x) sees β=BVar2; q's dom sees α=BVar3, r=BVar1;
   the result (under q) sees β=BVar3 *)
let ty_lift =
  TB.mk_pi "α" sort_u
    (TB.mk_pi "β" sort_u
       (TB.mk_pi "r" (rel_ty (TB.mk_bvar 1))
          (TB.mk_pi "f" (TB.mk_pi "x" (TB.mk_bvar 2) (TB.mk_bvar 2))
             (TB.mk_pi "h" sort0
                (TB.mk_pi "q" (quot_c [ TB.mk_param_level "u" ] (TB.mk_bvar 4) (TB.mk_bvar 2))
                   (TB.mk_bvar 4))))))
let motive_ty_q =
  TB.mk_pi "q" (quot_c [ TB.mk_param_level "u" ] (TB.mk_bvar 1) (TB.mk_bvar 0)) sort0
let ty_ind =
  TB.mk_pi "α" sort_u
    (TB.mk_pi "r" (rel_ty (TB.mk_bvar 0))
       (TB.mk_pi "motive" motive_ty_q
          (TB.mk_pi "h" sort0
             (TB.mk_pi "q" (quot_c [ TB.mk_param_level "u" ] (TB.mk_bvar 3) (TB.mk_bvar 2))
                (TB.mk_app (TB.mk_bvar 2) (TB.mk_bvar 0))))))

let env_q =
  List.fold_left
    (fun e (n, d) -> K.add_checked e n d)
    E.empty
    [ ("Quot", D.Quot { levels = [ "u" ]; ty = ty_quot })
    ; ("Quot.mk", D.Quot { levels = [ "u" ]; ty = ty_mk })
    ; ("Quot.lift", D.Quot { levels = [ "u" ]; ty = ty_lift })
    ; ("Quot.ind", D.Quot { levels = [ "u" ]; ty = ty_ind })
    ; ("A", D.Axiom { levels = []; ty = TB.mk_sort (TB.mk_succ_level (TB.mk_zero_level ())) })
    ; ("R", D.Axiom { levels = []; ty = rel_ty a_ty })
    ; ("H", D.Axiom { levels = []; ty = sort0 })
    ; ( "fid"
      , D.Definition { levels = []; ty = TB.mk_pi "x" a_ty a_ty; body = TB.mk_lam "x" a_ty (TB.mk_bvar 0) }
      )
    ; ("a0", D.Axiom { levels = []; ty = a_ty })
    ; ( "Q"
      , D.Axiom { levels = []; ty = quot_c lv0 a_ty (TB.mk_const "R" []) }
      )
    ]

let mk_app_q =
  List.fold_left TB.mk_app (TB.mk_const "Quot.mk" lv0) [ a_ty; TB.mk_const "R" []; TB.mk_const "a0" [] ]
let lift_app q =
  List.fold_left TB.mk_app (TB.mk_const "Quot.lift" lv0)
    [ a_ty; a_ty; TB.mk_const "R" []; TB.mk_const "fid" []; TB.mk_const "H" []; q ]
let ind_app m h q =
  List.fold_left TB.mk_app (TB.mk_const "Quot.ind" lv0)
    [ a_ty; TB.mk_const "R" []; m; h; q ]

let quot_spot () =
  (* Quot is stuck; mk builds a stuck quotient term; infer types mk fully *)
  let qstuck = quot_c lv0 a_ty (TB.mk_const "R" []) in
  assert (TB.expr_eq (K.whnf env_q qstuck) qstuck);
  assert (K.is_def_eq env_q (K.infer env_q false [] mk_app_q) qstuck);
  (* iota (quot.h quot_reduce_rec): lift ... (mk _ _ a) ~> f a *)
  assert (K.is_def_eq env_q (K.whnf env_q (lift_app mk_app_q))
             (TB.mk_app (TB.mk_const "fid" []) (TB.mk_const "a0" [])));
  (* iota: ind ... (mk _ _ a) ~> h a *)
  assert (K.is_def_eq env_q
             (K.whnf env_q (ind_app (TB.mk_lam "q" a_ty sort0) (TB.mk_const "H" []) mk_app_q))
             (TB.mk_app (TB.mk_const "H" []) (TB.mk_const "a0" [])));
  (* stuck quotient (axiom-headed, or mk at wrong arity): no iota *)
  assert (not (K.is_def_eq env_q (lift_app (TB.mk_const "Q" []))
                 (TB.mk_app (TB.mk_const "fid" []) (TB.mk_const "a0" []))));
  let bad_mk = TB.mk_app (TB.mk_app (TB.mk_const "Quot.mk" lv0) a_ty) (TB.mk_const "R" []) in
  assert (not (K.is_def_eq env_q (lift_app bad_mk) (TB.mk_app (TB.mk_const "fid" []) (TB.mk_const "a0" []))))

let zeta_spot () =
  (* Lean infer_let + whnf_fvar: a let-bound variable is a LOCAL DEF with its
     value — under a binder it stays in the context and whnf zeta-expands it *)
  assert (K.is_def_eq env0
             (TB.mk_lam "x" nat (TB.mk_let "y" nat (TB.mk_bvar 0) (TB.mk_app succ_ (TB.mk_bvar 0))))
             (TB.mk_lam "x" nat (TB.mk_app succ_ (TB.mk_bvar 0))));
  (* the let variable infers at its declared type *)
  assert (K.is_def_eq env0
             (K.infer env0 false [] (TB.mk_lam "x" nat (TB.mk_let "y" nat (TB.mk_bvar 0) (TB.mk_bvar 0))))
             (TB.mk_pi "x" nat nat))

let infer_accept () =
  let ty_of e = K.infer env0 false [] e in
  let chk nm expect e =
    if not (K.is_def_eq env0 (ty_of e) expect) then
      Alcotest.failf "infer %s : wrong type (%s)" nm (pp_expr (ty_of e))
  in
  chk "Nat" sort1 nat;
  chk "zero" nat zero;
  chk "succ zero" nat (TB.mk_app succ_ zero);
  chk "lam id" (TB.mk_pi "x" nat nat) (TB.mk_lam "x" nat (TB.mk_bvar 0));
  chk "Nat.id" (TB.mk_pi "x" nat nat) (TB.mk_const "Nat.id" []);
  chk "Nat.id zero" nat (TB.mk_app (TB.mk_const "Nat.id" []) zero);
  chk "Sort 0" sort1 sort0;
  chk "Ax.{u}" (TB.mk_sort (TB.mk_succ_level (TB.mk_param_level "u")))
    (TB.mk_sort (TB.mk_param_level "u"));
  chk "Wrap" sort1 wrap_ty;
  chk "wrap proj" nat (TB.mk_proj "Wrap" 0 (TB.mk_app (TB.mk_const "Wrap.mk" []) zero));
  chk "let" nat (TB.mk_let "x" nat zero (TB.mk_bvar 0));
  (* dependent-ish Pi telescope: type is Sort (imax 1 (imax 1 1)) = Sort 1 *)
  chk "pi pi Nat"
    sort1
    (TB.mk_pi "x" nat (TB.mk_pi "y" nat nat));
  (* BVar typing through the context: inner binder's type is shifted correctly *)
  chk "nested lam BVar1"
    (TB.mk_pi "x" nat (TB.mk_pi "y" nat nat))
    (TB.mk_lam "x" nat (TB.mk_lam "y" nat (TB.mk_bvar 1)))

let infer_reject () =
  let bad nm e =
    match K.infer env0 false [] e with
    | exception Kernel.TypeError _ -> ()
    | _ -> Alcotest.failf "kernel accepted a bad term: %s (%s)" nm (pp_expr e)
  in
  bad "apply non-function" (TB.mk_app nat zero);
  bad "wrong argument" (TB.mk_app succ_ sort0);
  bad "proj index out of range" (TB.mk_proj "Wrap" 5 (TB.mk_app (TB.mk_const "Wrap.mk" []) zero));
  bad "proj wrong structure" (TB.mk_proj "Nat" 0 (TB.mk_app (TB.mk_const "Wrap.mk" []) zero));
  bad "proj data out of Prop" (TB.mk_proj "Eqp" 0 (TB.mk_app (TB.mk_const "Eqp.intro" []) zero));
  bad "unbound bvar" (TB.mk_bvar 0);
  bad "bvar past context" (TB.mk_lam "x" nat (TB.mk_bvar 1));
  bad "unknown const" (TB.mk_const "nope" []);
  bad "const level arity" (TB.mk_const "Ax" []);
  bad "lam with non-type domain" (TB.mk_lam "x" zero (TB.mk_bvar 0));
  bad "pi with non-type domain" (TB.mk_pi "x" zero nat);
  bad "let value type" (TB.mk_let "x" nat sort0 (TB.mk_bvar 0))

let decl_reject () =
  let bad nm d =
    match K.check_decl env0 d with
    | exception Kernel.TypeError _ -> ()
    | () -> Alcotest.failf "kernel accepted a bad declaration: %s" nm
  in
  bad "def body type mismatch"
    (D.Definition { levels = []; ty = nat; body = sort0 });
  bad "open declaration"
    (D.Axiom { levels = []; ty = TB.mk_fvar 7 "x" nat });
  bad "undefined universe param"
    (D.Axiom { levels = []; ty = TB.mk_sort (TB.mk_param_level "q") });
  bad "theorem proof mismatch"
    (D.Theorem { levels = []; ty = nat; body = TB.mk_app succ_ sort0 });
  bad "recursor without inductive"
    (D.Recursor { levels = [ "u" ]; ind = "nope"; n_params = 0; rec_fields = [| |]; ty = rec_ty
         ; n_motives = 1; n_minors = 0; n_indices = 0; flat_rules = [||] });
  bad "recursor ctor mismatch"
    (D.Recursor { levels = [ "u" ]; ind = "Nat"; n_params = 0; rec_fields = [| [] |]; ty = rec_ty
         ; n_motives = 1; n_minors = 0; n_indices = 0; flat_rules = [||] });
  bad "recursive field out of range"
    (D.Recursor { levels = [ "u" ]; ind = "Nat"; n_params = 0; rec_fields = [| [ 1 ]; [ 0 ] |]; ty = rec_ty
         ; n_motives = 1; n_minors = 0; n_indices = 0; flat_rules = [||] });
  bad "k-target outside Prop"
    (D.Inductive
       { ty = sort1
       ; levels = []
       ; n_params = 0
       ; n_indices = 0
       ; ctors = [||]
       ; is_prop = false
       ; is_k_target = true
       ; subsingleton = false; is_rec = false

       ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None
       });
  bad "duplicate level parameter"
    (D.Axiom { levels = [ "u"; "u" ]; ty = TB.mk_sort (TB.mk_param_level "u") });
  bad "inductive type arity"
    (D.Inductive
       { ty = sort0
       ; levels = []
       ; n_params = 1
       ; n_indices = 0
       ; ctors = [||]
       ; is_prop = false
       ; is_k_target = false
       ; subsingleton = false; is_rec = false

       ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None
       });
  bad "inductive type not sort-valued"
    (D.Inductive
       { ty = nat
       ; levels = []
       ; n_params = 0
       ; n_indices = 0
       ; ctors = [||]
       ; is_prop = false
       ; is_k_target = false
       ; subsingleton = false; is_rec = false

       ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None
       });
  bad "duplicate constructor"
    (D.Inductive
       { ty = sort0
       ; levels = []
       ; n_params = 0
       ; n_indices = 0
       ; ctors =
           [| { D.ctor_name = "mk"; ctor_type = TB.mk_pi "x" nat nat; n_fields = 1 }
            ; { D.ctor_name = "mk"; ctor_type = TB.mk_pi "x" nat nat; n_fields = 1 } |]
       ; is_prop = false
       ; is_k_target = false
       ; subsingleton = false; is_rec = false

       ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None
       });
  (* and a universe-polymorphic axiom is accepted with its param in scope *)
  K.check_decl env0 (D.Axiom { levels = [ "u" ]; ty = TB.mk_sort (TB.mk_param_level "u") })

(* ---------- deep structures: machine loops, not the call stack ---------- *)

let deep_delta_chain () =
  (* D_i := Nat.id D_{i-1}; whnf of the last one unfolds 50k definitions in
     the machine loop and must reach zero. *)
  let n = 50_000 in
  let e =
    List.fold_left
      (fun e i ->
        let prev = if i = 0 then zero else TB.mk_const ("D" ^ string_of_int (i - 1)) [] in
        K.add_checked e ("D" ^ string_of_int i)
          (D.Definition { levels = []; ty = nat; body = TB.mk_app (TB.mk_const "Nat.id" []) prev }))
      env0 (List.init n Fun.id)
  in
  let last = TB.mk_const ("D" ^ string_of_int (n - 1)) [] in
  assert (K.is_def_eq e last zero);
  assert (TB.expr_eq (K.whnf e last) zero)

let deep_spine_iota () =
  (* a 200k-deep constructor spine, consumed by a structure projection *)
  let n = 200_000 in
  let deep = ref zero in
  for _ = 1 to n do deep := TB.mk_app succ_ !deep done;
  let w = TB.mk_app (TB.mk_const "Wrap.mk" []) !deep in
  assert (K.is_def_eq env0 (K.whnf env0 (TB.mk_proj "Wrap" 0 w)) !deep);
  (* the recursor iota whnf's its major argument: 100k-deep peel there *)
  let motive = TB.mk_lam "x" nat sort0 in
  let rec_app major =
    List.fold_left TB.mk_app (TB.mk_const "Nat.rec" [])
      [ motive; nat; TB.mk_const "post" []; major ]
  in
  let r = K.whnf env0 (rec_app !deep) in
  let pred = ref zero in
  for _ = 1 to n - 1 do pred := TB.mk_app succ_ !pred done;
  let h, elims =
    (let rec peel e acc =
       match TB.view e with TB.App (f, a) -> peel f (a :: acc) | _ -> (e, acc)
     in
     peel r [])
  in
  (match TB.view h with
   | TB.Const ("post", []) ->
       (* iota consumed the deep major: the spine moved into the minor branch.
          Lean reduce_nat folds the 200k chain into a Lit on the way, so the
          comparison is by defeq, not by physical shape *)
       assert (List.length elims = 2);
       assert (K.is_def_eq env0 (List.hd elims) !pred)
   | _ -> assert false)

(* ---------- eta: the elim-stack eta rules ---------- *)

let eta_spot () =
  let eta f = TB.mk_lam "x" nat (TB.mk_app f (TB.mk_bvar 0)) in
  assert (K.is_def_eq env0 (eta (TB.mk_const "Nat.id" [])) (TB.mk_const "Nat.id" []));
  assert (K.is_def_eq env0 (eta succ_) succ_);
  assert (K.is_def_eq env0 (eta (TB.mk_const "Wrap.mk" [])) (TB.mk_const "Wrap.mk" []));
  (* double eta through Wrap.mk's higher-order field *)
  assert (K.is_def_eq env0 (eta (eta (TB.mk_const "Wrap.mk" []))) (TB.mk_const "Wrap.mk" []));
  (* partial recursor application: stuck head WITH an elim stack, still
     eta-expandable *)
  let motive = TB.mk_lam "x" nat sort0 in
  let partial =
    List.fold_left TB.mk_app (TB.mk_const "Nat.rec" []) [ motive; nat; TB.mk_const "post" [] ]
  in
  assert (K.is_def_eq env0 (eta partial) partial);
  (* untyped eta is reflexive-ish (Lean agrees: lam x. zero x ≡ zero), but it
     must never identify distinct function heads *)
  assert (K.is_def_eq env0 (eta zero) zero);
  assert (not (K.is_def_eq env0 (eta zero) succ_));
  assert (not (K.is_def_eq env0 (eta succ_) (eta zero)))

(* ---------- subject reduction over type-directed terms ----------
   Generated well-typed inhabitants (all Nat-typed except the rec branch,
   which is Prop-typed via the Eqp motive); reduction must preserve the
   inferred type exactly. *)

let rec gen_inhab d =
  (* A genuinely well-typed Nat.rec instance at u := 1: motive λ_. Nat,
     zcase zero, minor1 λ n r. r — the application is Nat-typed and can be
     wrapped by the other branches *)
  let nat_rec major =
    List.fold_left TB.mk_app (TB.mk_const "Nat.rec" [ TB.mk_succ_level (TB.mk_zero_level ()) ])
      [ TB.mk_lam "x" nat nat
      ; zero
      ; TB.mk_lam "n" nat (TB.mk_lam "r" nat (TB.mk_bvar 0))
      ; major ]
  in
  if d = 0 then oneof_weighted [ (2, return zero); (1, return (TB.mk_app succ_ zero)) ]
  else
    oneof_weighted
      [ (2, return zero)
      ; (1, TB.mk_app succ_ <$> gen_inhab (d - 1))
      ; (1, TB.mk_app (TB.mk_const "Nat.id" []) <$> gen_inhab (d - 1))
      ; (1, TB.mk_let "x" nat zero <$> gen_inhab (d - 1))
      ; (1, nat_rec <$> gen_inhab (d - 1))
      ; ( 1
        , TB.mk_proj "Wrap" 0
          <$> (TB.mk_app (TB.mk_const "Wrap.mk" []) <$> gen_inhab (d - 1)) )
      ]

let typing_laws =
  [ qtest "subject-reduction" 300 p_expr (gen_inhab 4) (fun e ->
        let t1 = K.infer env0 false [] e in
        let t2 = K.infer env0 false [] (K.whnf env0 e) in
        K.is_def_eq env0 t1 t2)
  ]

let () =
  Alcotest.run "kernel2"
    [ ("reduction_laws", reduction_tests)
    ; ("typing_laws", typing_laws)
    ; ( "kernel_spot"
      , [ Alcotest.test_case "whnf" `Quick whnf_spot
        ; Alcotest.test_case "iota" `Quick iota_spot
        ; Alcotest.test_case "quot" `Quick quot_spot
        ; Alcotest.test_case "zeta" `Quick zeta_spot
        ; Alcotest.test_case "eta" `Quick eta_spot
        ] )
    ; ( "infer"
      , [ Alcotest.test_case "accept" `Quick infer_accept
        ; Alcotest.test_case "reject" `Quick infer_reject
        ; Alcotest.test_case "decl_reject" `Quick decl_reject
        ] )
    ; ( "deep_terms2"
      , [ Alcotest.test_case "delta-chain-50k" `Quick deep_delta_chain
        ; Alcotest.test_case "spine-iota-200k" `Quick deep_spine_iota
        ] )
    ]
