(* bean_backend.ml — the plain-ADT Stdlib-only BACKEND instance of
   Kernel.Make. Bean hides nothing from the kernel: literals are desugared by
   the scanner (P3) into unary zero/succ chains, there is no caching, and the
   hidden-node hooks are unreachable.

   Must build with bare ocamlopt, no findlib:
     ocamlopt -O2 kernel/kernel.ml bean/bean_backend.ml bean/bean_scanner.ml
              bean/bean.ml -o bean *)

module Bean_backend : Kernel.BACKEND = struct
  (* bean's representation IS the kernel's canonical views: view/level_view
     are the canonical self-referential variants and expr/level alias them,
     so the sig's view manifests match structurally and level_view/view are
     identities *)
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

  (* bean stores only canonical levels (kernel smart constructors at ingest),
     so structural equality decides level equality *)
  let level_eq (a : level) (b : level) = a = b
  let level_hash l = Hashtbl.hash l

  type opaque = unit (* bean hides nothing from the kernel *)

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
    | Other of unit
  [@@warning "-37"] (* bean never builds Other *)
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

  let expr_eq (a : expr) (b : expr) = a = b
  let expr_hash e = Hashtbl.hash e

  (* bean hides nothing: the Other hooks are unreachable *)
  let def_eq_other _ _ = true
  let other_type _ = None
  let expand_other _ = None

  (* no caching in bean (oh-my-riemann.md: that is mean's job) *)
  let memo_whnf f x = f x
  let memo_def_eq f a b = f a b

  (* zero native primitives in bean: literals are desugared at parse time *)
end
