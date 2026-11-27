(* test_backend.ml — plain-ADT BACKEND instance used to exercise Kernel.Make
   directly (same shape as bean's; kept separate so tests do not depend on
   the bean executable). *)

module Test_backend : Kernel.BACKEND = struct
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

  type opaque = unit

  (* `Other` mirrors Kernel's view; the test backend never builds it. *)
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
    | Other of unit
  [@@warning "-37"]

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
    | Other of unit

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
    | Other () -> Other ()

  let mk_bvar (i : int) : expr = BVar i
  let mk_fvar (i : int) (n : Kernel.Name.t) (t : expr) : expr = FVar (i, n, t)
  let mk_sort (l : level) : expr = Sort l
  let mk_const (n : Kernel.Name.t) (ls : level list) : expr = Const (n, ls)
  let mk_app (f : expr) (a : expr) : expr = App (f, a)
  let mk_lam (n : Kernel.Name.t) (t : expr) (b : expr) : expr = Lam (n, t, b)
  let mk_pi (n : Kernel.Name.t) (d : expr) (c : expr) : expr = Pi (n, d, c)
  let mk_let (n : Kernel.Name.t) (t : expr) (v : expr) (b : expr) : expr = Let (n, t, v, b)
  let mk_proj (n : Kernel.Name.t) (i : int) (e' : expr) : expr = Proj (n, i, e')

  let expr_eq (a : expr) (b : expr) = a = b
  let expr_hash (e : expr) = Hashtbl.hash e

  let def_eq_other _ _ = true
  let other_type _ = None

  let memo_whnf f x = f x
  let memo_def_eq f a b = f a b
  let reduce_nat_prim _ _ = None
end
