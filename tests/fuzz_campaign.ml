(* fuzz_campaign.ml — P5 crowbar campaign (PLAN.md P5): adversarial generation
   with shrinking against (1) kernel reduction/defeq/infer laws, (2) the
   bean<->mean differential on generated terms and Nat-literal iota towers,
   and (3) the add_checked pipeline (Wrap-like inductives, ctor typing,
   infer_proj Prop guard).

   Not part of `dune runtest` (executable, not a test stanza) — run as an
   overnight campaign:
     dune exec tests/fuzz_campaign.exe -- -r 200000
   crowbar prints a repro seed per failing test; fixes land in tests/regress/
   as golden NDJSON fixtures. *)

open Crowbar

module BE = Bean_backend.Bean_backend
module ME = Mean_backend.Mean_backend

(* ---------- per-backend env (kernel_tests2 vocabulary) ---------- *)
module Lib (B : Kernel.BACKEND) = struct
  module K = Kernel.Make (B)
  module D = K.Decl
  module E = K.Env

  let nat = B.mk_const "Nat" []
  let zero = B.mk_const "Nat.zero" []
  let succ_ = B.mk_const "Nat.succ" []
  let sort0 = B.mk_sort (B.mk_zero_level ())
  let sort1 = B.mk_sort (B.mk_succ_level (B.mk_zero_level ()))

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

  let mk_nat_ind =
    D.Inductive
      { ty = sort1; levels = []; n_params = 0; n_indices = 0
      ; ctors =
          [| { D.ctor_name = "Nat.zero"; ctor_type = nat; n_fields = 0 }
           ; { D.ctor_name = "Nat.succ"; ctor_type = B.mk_pi "n" nat nat; n_fields = 1 }
          |]
      ; is_prop = false; is_k_target = false; subsingleton = false; is_rec = false ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None }

  let wrap_ty = B.mk_const "Wrap" []
  let mk_wrap_ind =
    D.Inductive
      { ty = sort1; levels = []; n_params = 0; n_indices = 0
      ; ctors = [| { D.ctor_name = "Wrap.mk"; ctor_type = B.mk_pi "f" nat wrap_ty; n_fields = 1 } |]
      ; is_prop = false; is_k_target = false; subsingleton = false; is_rec = false ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None }

  let ctor levels ind ty n_fields = D.Constructor { levels; ind; ty; n_fields }

  let env0 =
    List.fold_left
      (fun e (n, d) -> K.add_checked e n d)
      E.empty
      [ ("Nat", mk_nat_ind)
      ; ("Nat.zero", ctor [] "Nat" nat 0)
      ; ("Nat.succ", ctor [] "Nat" (B.mk_pi "n" nat nat) 1)
      ; ( "Nat.rec"
        , D.Recursor { levels = [ "u" ]; ind = "Nat"; n_params = 0
                     ; rec_fields = [| []; [ 0 ] |]; ty = rec_ty
                     ; n_motives = 1; n_minors = 0; n_indices = 0; flat_rules = [||] } )
      ; ("post", D.Axiom { levels = []; ty = nat })
      ; ("Ax", D.Axiom { levels = [ "u" ]; ty = B.mk_sort (B.mk_param_level "u") })
      ; ("Nat.id", D.Definition { levels = []; ty = B.mk_pi "x" nat nat
                                ; body = B.mk_lam "x" nat (B.mk_bvar 0) })
      ; ("Wrap", mk_wrap_ind)
      ; ("Wrap.mk", ctor [] "Wrap" (B.mk_pi "f" nat wrap_ty) 1)
      ]

  let nat_lit s = match B.mk_nat_lit s with Some e -> e | None -> zero

  (* Nat.rec (λm. Sort 0) zero (λn r. succ r) (lit n) — iota on a NatLit major *)
  let iota_tower s =
    B.mk_app
      (B.mk_app
         (B.mk_app (B.mk_app (B.mk_const "Nat.rec" []) (B.mk_lam "m" nat sort0)) zero)
         (B.mk_lam "n" nat (B.mk_lam "r" nat (B.mk_app succ_ (B.mk_bvar 0)))))
      (nat_lit s)

  (* canonical cross-leg rendering: literals land on their decimal anchor *)
  let rec render d e =
    if d > 20 then "..." else
    match B.view e with
    | B.BVar k -> "B" ^ string_of_int k
    | B.FVar (id, nm, t) -> "F" ^ string_of_int id ^ "(" ^ nm ^ ")@" ^ render (d + 1) t
    | B.Sort _ -> "Sort"
    | B.Const (n, ls) -> n ^ "/" ^ string_of_int (List.length ls)
    | B.App (f, a) -> "(" ^ render (d + 1) f ^ " " ^ render (d + 1) a ^ ")"
    | B.Lam (_, _, b) -> "(l " ^ render (d + 1) b ^ ")"
    | B.Pi (_, _, c) -> "(pi " ^ render (d + 1) c ^ ")"
    | B.Let (_, _, v, b) -> "(let " ^ render (d + 1) v ^ " " ^ render (d + 1) b ^ ")"
    | B.Proj (sn, i, s) -> sn ^ "." ^ string_of_int i ^ " " ^ render (d + 1) s
    | B.Other o ->
        (match B.other_show o with
         | Some `Nat s -> "lit " ^ s
         | Some `Str s -> "str " ^ s
         | None -> "other?")
end

module Bn = Lib (BE)
module Mn = Lib (ME)

(* ---------- generated seed AST: safe grammar, Const-headed apps only
   (variables/produced lambdas never reach head position — no Omega) ---------- *)
type term =
  | TConst of string | TVar of int | TLit of string
  | TApp1 of string * term | TApp2 of string * term * term
  | TLam of term | TPi of term | TLet of term
  | TProj of string * int * term

let g_name = choose (List.map const
  [ "Nat"; "Nat.zero"; "Nat.succ"; "Nat.id"; "post"; "Ax"; "Wrap"; "Wrap.mk" ])
let g_struct = choose (List.map const [ "Nat"; "Wrap" ])

let g_term =
  fix (fun g ->
    choose
      [ map [g_name] (fun n -> TConst n)
      ; map [g_name] (fun n -> TConst n)
      ; map [range 4] (fun i -> TVar i)
      ; map [range 10000] (fun d -> TLit (string_of_int d))
      ; map [g_name; g] (fun h a -> TApp1 (h, a))
      ; map [g_name; g; g] (fun h a b -> TApp2 (h, a, b))
      ; map [g] (fun b -> TLam b)
      ; map [g] (fun b -> TPi b)
      ; map [g] (fun b -> TLet b)
      ; map [g_struct; range 2; g] (fun sn i e -> TProj (sn, i, e))
      ])

let rec bb t =
  match t with
  | TConst n -> BE.mk_const n []
  | TVar i -> BE.mk_bvar i
  | TLit s -> Bn.nat_lit s
  | TApp1 (h, a) -> BE.mk_app (BE.mk_const h []) (bb a)
  | TApp2 (h, a, b) -> BE.mk_app (BE.mk_app (BE.mk_const h []) (bb a)) (bb b)
  | TLam b -> BE.mk_lam "x" Bn.nat (bb b)
  | TPi b -> BE.mk_pi "x" Bn.nat (bb b)
  | TLet b -> BE.mk_let "x" Bn.nat Bn.zero (bb b)
  | TProj (sn, i, e) -> BE.mk_proj sn i (bb e)

let rec mm t =
  match t with
  | TConst n -> ME.mk_const n []
  | TVar i -> ME.mk_bvar i
  | TLit s -> Mn.nat_lit s
  | TApp1 (h, a) -> ME.mk_app (ME.mk_const h []) (mm a)
  | TApp2 (h, a, b) -> ME.mk_app (ME.mk_app (ME.mk_const h []) (mm a)) (mm b)
  | TLam b -> ME.mk_lam "x" Mn.nat (mm b)
  | TPi b -> ME.mk_pi "x" Mn.nat (mm b)
  | TLet b -> ME.mk_let "x" Mn.nat Mn.zero (mm b)
  | TProj (sn, i, e) -> ME.mk_proj sn i (mm e)

let show_b t = Bn.render 0 (bb t)

(* ---------- laws (bean leg) ---------- *)
let () =
  add_test ~name:"whnf-idempotent" [g_term] (fun t ->
      let e = bb t in
      let w1 = Bn.K.whnf Bn.env0 e in
      if not (BE.expr_eq w1 (Bn.K.whnf Bn.env0 w1)) then failf "not idempotent: %s" (show_b t));
  add_test ~name:"defeq-refl" [g_term] (fun t ->
      let e = bb t in
      if not (Bn.K.is_def_eq Bn.env0 e e) then failf "reflexivity failed: %s" (show_b t));
  add_test ~name:"defeq-sym" [g_term; g_term] (fun a b ->
      let x = bb a and y = bb b in
      if Bn.K.is_def_eq Bn.env0 x y <> Bn.K.is_def_eq Bn.env0 y x
      then failf "asymmetry: %s vs %s" (show_b a) (show_b b));
  add_test ~name:"defeq-trans" [g_term; g_term; g_term] (fun a b c ->
      let x = bb a and y = bb b and z = bb c in
      if Bn.K.is_def_eq Bn.env0 x y && Bn.K.is_def_eq Bn.env0 y z
         && not (Bn.K.is_def_eq Bn.env0 x z)
      then failf "intransitive: %s %s %s" (show_b a) (show_b b) (show_b c));
  add_test ~name:"defeq-whnf-invariance" [g_term; g_term] (fun a b ->
      let x = bb a and y = bb b in
      if Bn.K.is_def_eq Bn.env0 x y
         <> Bn.K.is_def_eq Bn.env0 (Bn.K.whnf Bn.env0 x) (Bn.K.whnf Bn.env0 y)
      then failf "whnf changed a verdict: %s vs %s" (show_b a) (show_b b));
  add_test ~name:"infer-whnf-sort" [g_term] (fun t ->
      let e = bb t in
      match Bn.K.infer Bn.env0 false [] e with
      | exception Kernel.TypeError _ -> ()
      | ty ->
          (match Bn.K.infer Bn.env0 false [] ty with
           | exception Kernel.TypeError _ ->
               failf "well-typed term got un-typeable type: %s" (show_b t)
           | k -> (match BE.view (Bn.K.whnf Bn.env0 k) with
                   | BE.Sort _ -> ()
                   | _ -> failf "type of type is not a Sort: %s" (show_b t))));
  (* ---------- differential: bean leg vs mean leg on the same seed ---------- *)
  add_test ~name:"differential-whnf" [g_term] (fun t ->
      let wb = Bn.render 0 (Bn.K.whnf Bn.env0 (bb t)) in
      let wm = Mn.render 0 (Mn.K.whnf Mn.env0 (mm t)) in
      if wb <> wm then failf "leg divergence: bean=%s mean=%s term=%s" wb wm (show_b t));
  add_test ~name:"differential-defeq" [g_term; g_term] (fun a b ->
      let vb = Bn.K.is_def_eq Bn.env0 (bb a) (bb b) in
      let vm = Mn.K.is_def_eq Mn.env0 (mm a) (mm b) in
      if vb <> vm then failf "verdict divergence (%b vs %b): %s vs %s" vb vm (show_b a) (show_b b));
  (* iota on NatLit majors: tower n == lit n on each leg, renders agree *)
  add_test ~name:"differential-iota-lit" [range 200000] (fun n ->
      let s = string_of_int n in
      let tb = Bn.K.whnf Bn.env0 (Bn.iota_tower s) in
      let tm = Mn.K.whnf Mn.env0 (Mn.iota_tower s) in
      let rb = Bn.render 0 tb and rm = Mn.render 0 tm in
      if rb <> rm then failf "iota divergence: bean=%s mean=%s n=%d" rb rm n;
      if not (Bn.K.is_def_eq Bn.env0 tb (Bn.nat_lit s))
      then failf "bean tower != lit %s: bean whnf=%s" s rb;
      if not (Mn.K.is_def_eq Mn.env0 tm (Mn.nat_lit s))
      then failf "mean tower != lit %s: mean whnf=%s" s rm);
  ()

(* ---------- pipeline: Wrap-like inductive -> ctor -> proj-guard ---------- *)
let () =
  add_test ~name:"pipeline-inductive-proj" [bool; range 3] (fun is_prop nf ->
      (* Fz := (Fz.mk : a1:Nat .. an:Nat -> Fz), Sort 0 when Prop *)
      let fz = BE.mk_const "Fz" [] in
      let tele =
        match nf with
        | 0 -> fz
        | 1 -> BE.mk_pi "a" Bn.nat fz
        | _ -> BE.mk_pi "a" Bn.nat (BE.mk_pi "a" Bn.nat fz)
      in
      let ind =
        Bn.D.Inductive
          { ty = (if is_prop then Bn.sort0 else Bn.sort1); levels = []; n_params = 0; n_indices = 0
          ; ctors = [| { Bn.D.ctor_name = "Fz.mk"; ctor_type = tele; n_fields = nf } |]
          ; is_prop; is_k_target = false; subsingleton = false; is_rec = false ; imp = false; large_elim = false; has_projs = false; has_eta = false; flags = None }
      in
      let guard f =
        try Ok (f ())
        with Kernel.TypeError m -> Error ("TypeError: " ^ m) | Kernel.Declined m -> Error ("Declined: " ^ m)
      in
      (match guard (fun () -> Bn.K.add_checked Bn.env0 "Fz" ind) with
       | Error m -> failf "Fz (is_prop=%b, nf=%d) rejected: %s" is_prop nf m
       | Ok env1 ->
           let ctor_d =
             Bn.D.Constructor { levels = []; ind = "Fz"; ty = tele; n_fields = nf }
           in
           (match guard (fun () -> Bn.K.add_checked env1 "Fz.mk" ctor_d) with
            | Error m -> failf "Fz.mk rejected (is_prop=%b, nf=%d): %s" is_prop nf m
            | Ok env2 ->
                (* the ctor CONSTANT's inferred type must be its telescope
                   (the constant itself is not defeq to a Pi/inductive head) *)
                (match guard (fun () -> Bn.K.infer env2 false [] (BE.mk_const "Fz.mk" [])) with
                 | Error m -> failf "Fz.mk does not infer (nf=%d): %s" nf m
                 | Ok ty ->
                     if not (Bn.K.is_def_eq env2 ty tele)
                     then failf "Fz.mk infers %s, expected telescope %s"
                            (Bn.render 0 (Bn.K.whnf env2 ty)) (Bn.render 0 (Bn.K.whnf env2 tele)));
                if nf > 0 then begin
                  let inst = BE.mk_app (BE.mk_const "Fz.mk" []) Bn.zero in
                  let inst = if nf = 2 then BE.mk_app inst Bn.zero else inst in
                  let p = BE.mk_proj "Fz" 0 inst in
                  (match guard (fun () -> Bn.K.infer env2 false [] p) with
                   | Error _ ->
                       if is_prop then ()
                       else failf "data (Sort 1) field projection rejected, nf=%d" nf
                   | Ok ty ->
                       if is_prop then
                         failf "Prop data field projected without the infer_proj guard, nf=%d" nf
                       else if Bn.render 0 (Bn.K.whnf env2 ty) <> "Nat/0" then
                         failf "Fz.0 field type is not Nat: %s" (Bn.render 0 (Bn.K.whnf env2 ty)))
                end)));
  ()
