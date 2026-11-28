(* mean_backend.ml — Mean_backend v0 for Kernel.Make: the *scalable* backend's
   semantic core. Closed Nat literals live in hidden `Other` nodes carrying
   Zarith Z.t values, so the kernel functor stays literal-blind (kernel.ml
   design note); everything else is plain-ADT for now.

   Literal transparency in P1 is by EXPANSION: whnf unfolds a NatLit into the
   equivalent zero/succ chain (expand_other below). P4 replaces expansion with
   native literal-aware rules (offset arithmetic in the reduction machine,
   gated Nat primops, hash-consed exprs, per-env memo tables, segmented
   arena) — tests/differential.ml locks semantic equivalence across the swap.

   Honest-gate note (edge-case ledger "Nat spoofing"): `other_type` reports
   literals as `Nat` by name. That is sound only for backends whose ingest has
   verified a genuine Nat in the environment; mean's scanner carries that gate
   in P4. In P1 the literals here are built only by trusted test code. *)

(* no `: Kernel.BACKEND` ascription: mean exposes mk_nat beyond the functor
   interface (kernel instantiation checks compatibility structurally) *)
module Mean_backend = struct
  (* plain-ADT levels for v0; hc-interned levels land with P4. mean's levels
     and exprs ARE their own view variants (structural manifest match), so
     level_view/view are identities *)
  type level_view =
    | LZero | LSucc of level_view | LMax of level_view * level_view
    | LParam of Kernel.Name.t | LIMax of level_view * level_view
  type level = level_view
  let level_view l = l
  let mk_zero_level () = LZero
  let mk_succ_level l = LSucc l
  let mk_max_level a b = LMax (a, b)
  let mk_param_level p = LParam p
  let mk_imax_level a b = LIMax (a, b)
  let level_eq (a : level) (b : level) = a = b
  let level_hash l = Hashtbl.hash l

  type opaque = NatLit of Z.t

  type view =
    | BVar of int
    | FVar of int * Kernel.Name.t * view
    | Sort of level
    | Const of Kernel.Name.t * level list
    | App of view * view
    | Lam of Kernel.Name.t * view * view
    | Pi of Kernel.Name.t * view * view
    | Let of Kernel.Name.t * view * view * view
    | Proj of Kernel.Name.t * int * view
    | Other of opaque
  type expr = view
  let view e = e

  let mk_bvar i = BVar i
  let mk_fvar i n t = FVar (i, n, t)
  let mk_sort l = Sort l
  let mk_const n ls = Const (n, ls)
  let mk_app f a = App (f, a)
  let mk_lam n t b = Lam (n, t, b)
  let mk_pi n d c = Pi (n, d, c)
  let mk_let n t v b = Let (n, t, v, b)
  let mk_proj n i e' = Proj (n, i, e')

  (* backend-extension (not part of BACKEND): the literal smart constructor
     the mean scanner will use in P3/P4 *)
  let mk_nat (z : Z.t) : expr = Other (NatLit z)

  let expr_eq (a : expr) (b : expr) = a = b
  let expr_hash (e : expr) = Hashtbl.hash e

  let def_eq_other (o1 : opaque) (o2 : opaque) =
    match (o1, o2) with
    | NatLit a, NatLit b -> Z.equal a b

  let other_type (o : opaque) =
    match o with NatLit _ -> Some (mk_const "Nat" [])

  (* P1 transparency: expand the literal to its unary chain. Iterative —
     a 100k literal must not touch the call stack. Expansion is O(literal);
     P4's native literal rules remove the cost entirely. *)
  let expand_other (o : opaque) =
    match o with
    | NatLit z ->
        if Z.gt z (Z.of_int 1_000_000) then
          failwith "mean v0: Nat literal too large to expand (P4 native literal rules pending)";
        let e = ref (mk_const "Nat.zero" []) in
        for _ = 1 to Z.to_int z do e := mk_app (mk_const "Nat.succ" []) !e done;
        Some !e

  (* memoization lands in P4 as per-env domain-local tables (the hook carries
     no env argument, so naive global caching would be unsound across envs) *)
  let memo_whnf f x = f x
  let memo_def_eq f a b = f a b

  (* Nat primops land in P4 behind the genuine-Nat gate *)
end
