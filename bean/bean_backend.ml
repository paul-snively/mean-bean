(* bean_backend.ml — the plain-ADT Stdlib-only BACKEND instance of
   Kernel.Make. Bean hides nothing from the kernel: literals are desugared by
   the scanner (P3) into unary zero/succ chains, there is no caching, and the
   hidden-node hooks are unreachable.

   Must build with bare ocamlopt, no findlib:
     ocamlopt -O2 kernel/kernel.ml bean/bean_backend.ml bean/bean.ml -o bean *)

module Bean_backend : Kernel.BACKEND = struct
  type level =
    | LZero
    | LSucc of level
    | LMax of level * level
    | LParam of Kernel.Name.t
    | LIMax of level * level

  (* level_view mirrors Kernel's level_view on this representation *)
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

  (* bean stores only canonical levels (kernel smart constructors +
     normalization at ingest), so structural equality decides level equality. *)
  let level_eq (a : level) (b : level) = a = b
  let level_hash (l : level) = Hashtbl.hash l

  type opaque = unit (* bean hides nothing from the kernel *)

  (* `Other` mirrors Kernel's view; bean never builds it. *)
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

  (* view mirrors Kernel's view on this representation *)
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

  (* bean hides nothing: the Other hooks are unreachable *)
  let def_eq_other _ _ = true
  let other_type _ = None
  let expand_other _ = None

  (* no caching in bean (oh-my-riemann.md: that is mean's job) *)
  let memo_whnf f x = f x
  let memo_def_eq f a b = f a b

  (* zero native primitives in bean: literals are desugared at parse time *)
  let reduce_nat_prim _ _ = None
end
