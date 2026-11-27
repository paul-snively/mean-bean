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
  (* plain-ADT levels for v0; hc-interned levels land with P4 *)
  type level =
    | LZero
    | LSucc of level
    | LMax of level * level
    | LParam of Kernel.Name.t
    | LIMax of level * level

  type level_view =
    | LZero
    | LSucc of level
    | LMax of level * level
    | LParam of Kernel.Name.t
    | LIMax of level * level

  let level_view (l : level) : level_view = match l with
    | LZero -> LZero
    | LSucc l -> LSucc l
    | LMax (a, b) -> LMax (a, b)
    | LParam p -> LParam p
    | LIMax (a, b) -> LIMax (a, b)
  let mk_zero_level () : level = LZero
  let mk_succ_level (l : level) : level = LSucc l
  let mk_max_level (a : level) (b : level) : level = LMax (a, b)
  let mk_param_level (p : Kernel.Name.t) : level = LParam p
  let mk_imax_level (a : level) (b : level) : level = LIMax (a, b)
  let level_eq (a : level) (b : level) = a = b
  let level_hash (l : level) = Hashtbl.hash l

  type opaque = NatLit of Z.t

  type expr =
    | BVar of int
    | FVar of int * Kernel.Name.t * expr
    | Sort of level
    | Const of Kernel.Name.t * level list
    | App of expr * expr
    | Lam of Kernel.Name.t * expr * expr
    | Pi of Kernel.Name.t * expr * expr
    | Let of Kernel.Name.t * expr * expr * expr
    | Proj of Kernel.Name.t * int * expr
    | Other of opaque

  type view =
    | BVar of int
    | FVar of int * Kernel.Name.t * expr
    | Sort of level
    | Const of Kernel.Name.t * level list
    | App of expr * expr
    | Lam of Kernel.Name.t * expr * expr
    | Pi of Kernel.Name.t * expr * expr
    | Let of Kernel.Name.t * expr * expr * expr
    | Proj of Kernel.Name.t * int * expr
    | Other of opaque

  let view (e : expr) : view = match e with
    | BVar i -> BVar i
    | FVar (i, n, t) -> FVar (i, n, t)
    | Sort l -> Sort l
    | Const (n, ls) -> Const (n, ls)
    | App (f, a) -> App (f, a)
    | Lam (n, t, b) -> Lam (n, t, b)
    | Pi (n, d, c) -> Pi (n, d, c)
    | Let (n, t, v, b) -> Let (n, t, v, b)
    | Proj (n, i, e') -> Proj (n, i, e')
    | Other o -> Other o

  let mk_bvar (i : int) : expr = BVar i
  let mk_fvar (i : int) (n : Kernel.Name.t) (t : expr) : expr = FVar (i, n, t)
  let mk_sort (l : level) : expr = Sort l
  let mk_const (n : Kernel.Name.t) (ls : level list) : expr = Const (n, ls)
  let mk_app (f : expr) (a : expr) : expr = App (f, a)
  let mk_lam (n : Kernel.Name.t) (t : expr) (b : expr) : expr = Lam (n, t, b)
  let mk_pi (n : Kernel.Name.t) (d : expr) (c : expr) : expr = Pi (n, d, c)
  let mk_let (n : Kernel.Name.t) (t : expr) (v : expr) (b : expr) : expr = Let (n, t, v, b)
  let mk_proj (n : Kernel.Name.t) (i : int) (e' : expr) : expr = Proj (n, i, e')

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
  let reduce_nat_prim _ _ = None
end
