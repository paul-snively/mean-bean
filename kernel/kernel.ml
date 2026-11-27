(* kernel.ml — the shared Lean 4 kernel: a de Bruijn-complete CIC core as a
   functor over a BACKEND. Pure Stdlib. See PLAN.md.

   Design notes (deviations from the BACKEND sketch in gemini/my-brother…):
   - Names are concrete (strings) in the kernel; backends are free to intern
     them internally (mean will).
   - The kernel owns the environment (an immutable Map); mean wraps it with
     its DAG store at the scheduler layer (P4), preserving the audit property
     that only kernel functions produce verified `Decl.t` values.
   - `view` includes an `Other` case for backend-hidden nodes (e.g. mean's
     Z.t Nat literals) so the functor itself stays literal-blind.
   - Raw level constructors (incl. IMax) may come from parsers, but the
     Level module guarantees every level the kernel produces or stores is in
     canonical normal form (well-duh.md: normalize unconditionally). *)

module Name = struct
  type t = string
  let equal = String.equal
  let compare = String.compare
end

(* ---- raw level interface supplied by a backend ---- *)
module type LEVEL_OPS = sig
  type level
  type level_view =
    | LZero
    | LSucc of level
    | LMax of level * level
    | LParam of Name.t
    | LIMax of level * level
  val level_view : level -> level_view
  val mk_zero_level : unit -> level
  val mk_succ_level : level -> level
  val mk_max_level : level -> level -> level
  val mk_param_level : Name.t -> level
  val mk_imax_level : level -> level -> level
  val level_eq : level -> level -> bool
  val level_hash : level -> int
end

(* Canonical level algebra. Invariant: canonical levels are Max-trees of
   sorted, deduplicated atoms (Succ^k Zero or Succ^k Param p), with the
   single-atom cases collapsed (atom built directly, pure zero = Zero).
   All smart constructors re-normalize, so `level_eq` (raw structural
   equality / hash-cons tag equality) coincides with level equality. *)
module Level (L : LEVEL_OPS) = struct
  type t = L.level
  let zero = L.mk_zero_level ()
  let raw_succ = L.mk_succ_level
  let raw_max = L.mk_max_level
  let raw_param = L.mk_param_level
  let eq = L.level_eq
  let hash = L.level_hash

  type atom_kind = AZero | AParam of Name.t
  type atom = { shift : int; kind : atom_kind }

  let is_zero_atom a = a.shift = 0 && a.kind = AZero

  (* atomize iteratively: 200k-deep Succ/Max spines must not touch the
     call stack. IMax nesting is recursion-1-deep per occurrence (its own
     subtree is expanded through the same loop), which is fine: parser
     IMax chains are shallow, and the zero test needs fully-atomized v. *)
  let rec atomize l =
    let out = ref [] in
    let stack = ref [ (l, 0) ] in
    while !stack <> [] do
      match !stack with
      | [] -> assert false
      | (x, k) :: rest ->
          stack := rest;
          (match L.level_view x with
           | LZero -> out := { shift = k; kind = AZero } :: !out
           | LParam p -> out := { shift = k; kind = AParam p } :: !out
           | LSucc x' -> stack := (x', k + 1) :: !stack
           | LMax (a, b) -> stack := (a, k) :: (b, k) :: !stack
           | LIMax (u, v) ->
               let va = atomize v in
               if List.length va = 1 && is_zero_atom (List.hd va) then
                 (* IMax u 0 = 0 (#14613); outer shift k applied *)
                 out := { shift = k; kind = AZero } :: !out
               else begin
                 (* IMax u v = Max u v when v is certainly nonzero *)
                 out := List.map (fun a -> { a with shift = a.shift + k }) va @ !out;
                 stack := (u, k) :: !stack
               end)
    done;
    !out

  let atom_cmp a b =
    match (a.kind, b.kind) with
    | AZero, AZero -> compare a.shift b.shift
    | AZero, AParam _ -> -1
    | AParam _, AZero -> 1
    | AParam p, AParam q ->
        let c = Name.compare p q in
        if c <> 0 then c else compare a.shift b.shift

  let atom_equal a b = atom_cmp a b = 0

  (* atom a is covered (subsumed) by atom b *)
  let atom_covers a b =
    match (a.kind, b.kind) with
    | AZero, _ -> a.shift <= b.shift
    | AParam p, AParam q -> Name.equal p q && a.shift <= b.shift
    | AParam _, AZero -> false

  (* iterative: k can be 200k+ on unary chains coming from parsers *)
  let succ_repeat x k =
    let r = ref x in
    for _ = 1 to k do r := raw_succ !r done;
    !r

  let build_atom a =
    let base = match a.kind with AZero -> zero | AParam p -> raw_param p in
    succ_repeat base a.shift

  (* build Max(a1, Max(a2, ... Max(a_{n-1}, a_n)...)) iteratively *)
  let build_max ats =
    match ats with
    | [] -> zero
    | _ ->
        let rev = List.rev ats in
        let t = ref (build_atom (List.hd rev)) in
        List.iter (fun a -> t := raw_max (build_atom a) !t) (List.tl rev);
        !t

  (* rebuild a canonical level from an arbitrary atom multiset:
     sort, dedup, drop subsumed atoms (Zero@0 absorbed by anything is the
     classic case; Max(u, S u) collapses to S u — canonical uniqueness needs
     full subsumption removal), then pull out any common Succ and recurse. *)
  let rec of_atoms ats =
    let ats = List.sort atom_cmp ats in
    let ats =
      List.fold_left
        (fun acc a -> match acc with x :: _ when atom_equal x a -> acc | _ -> a :: acc)
        [] ats
      |> List.rev
    in
    let ats =
      List.filter
        (fun a -> not (List.exists (fun b -> b != a && atom_covers a b) ats))
        ats
    in
    if ats = [] then zero
    else
      let kmin = List.fold_left (fun m a -> min m a.shift) max_int ats in
      if kmin > 0 then
        succ_repeat (of_atoms (List.map (fun a -> { a with shift = a.shift - kmin }) ats))
          kmin
      else build_max ats

  (* smart constructors: always return canonical form *)
  let succ l = of_atoms (List.map (fun a -> { a with shift = a.shift + 1 }) (atomize l))
  let max a b = of_atoms (atomize a @ atomize b)
  let imax a b =
    let vb = atomize b in
    if List.length vb = 1 && is_zero_atom (List.hd vb) then zero else max a b
  let param p = raw_param p
  let norm l = of_atoms (atomize l)

  let is_zero l = eq l zero

  (* leq on canonical levels: every atom of l1 is covered by some atom of l2.
     Quadratic in atom count — fine: export levels carry a handful of atoms. *)
  let leq l1 l2 =
    List.for_all (fun a -> List.exists (atom_covers a) (atomize l2)) (atomize l1)

  let subst_param l p repl =
    let expand a =
      match a.kind with
      | AZero -> [ a ]
      | AParam q ->
          if Name.equal p q then
            List.map (fun b -> { b with shift = b.shift + a.shift }) (atomize repl)
          else [ a ]
    in
    of_atoms (List.concat_map expand (atomize l))
end

(* ---- backend signature ---- *)
module type BACKEND = sig
  include LEVEL_OPS

  type expr
  type opaque (* hidden backend nodes; bean/test backends never build them *)
  type view =
    | BVar of int
    | FVar of int * Name.t * expr
    | Sort of level
    | Const of Name.t * level list
    | App of expr * expr
    | Lam of Name.t * expr * expr
    | Pi of Name.t * expr * expr
    | Let of Name.t * expr * expr * expr
    | Proj of Name.t * int * expr
    | Other of opaque

  val view : expr -> view
  val mk_bvar : int -> expr
  val mk_fvar : int -> Name.t -> expr -> expr
  val mk_sort : level -> expr
  val mk_const : Name.t -> level list -> expr
  val mk_app : expr -> expr -> expr
  val mk_lam : Name.t -> expr -> expr -> expr
  val mk_pi : Name.t -> expr -> expr -> expr
  val mk_let : Name.t -> expr -> expr -> expr -> expr
  val mk_proj : Name.t -> int -> expr -> expr
  val expr_eq : expr -> expr -> bool
  val expr_hash : expr -> int

  (* memoization hooks: identity in bean, table-backed in mean *)
  val memo_whnf : (expr -> expr) -> expr -> expr
  val memo_def_eq : (expr -> expr -> bool) -> expr -> expr -> bool

  (* Nat literal fast-paths: None in bean, Zarith in mean (P4) *)
  val reduce_nat_prim : Name.t -> expr list -> expr option
end

module Make (B : BACKEND) = struct
  module Level = Level (B)

  type name = Name.t

  (* Locally nameless fresh-binder supply. One Make instance is used by a
     single domain/thread (mean instantiates per domain — see PLAN.md). *)
  let fresh_ctr = ref 0
  let fresh_id () = incr fresh_ctr; !fresh_ctr
  let mk_fvar id name ty = B.mk_fvar id name ty

  (* ---- declarations & environment ---- *)
  module Decl = struct
    type ctor = { ctor_name : name; ctor_type : B.expr; n_fields : int }

    type ind =
      { n_level_params : int
      ; n_params : int
      ; n_indices : int
      ; ctors : ctor array
      ; is_prop : bool
      ; is_k_target : bool   (* K-like reduction privileges — set at decl time only *)
      ; subsingleton : bool  (* Prop elimination allowed *)
      }

    type t =
      | Axiom of { levels : name list; ty : B.expr }
      | Definition of { levels : name list; ty : B.expr; body : B.expr }
      | Opaque of { levels : name list; ty : B.expr }
      | Theorem of { levels : name list; ty : B.expr }
      | Inductive of ind
      | Constructor of { ty : B.expr }
      | Recursor of { ty : B.expr; ind : name }
  end

  module Env = struct
    module M = Map.Make (Name)
    type t = Decl.t M.t
    let empty = M.empty
    let add env n d = M.add n d env
    let lookup env n = M.find_opt n env
  end

  (* ---- spines (tail-recursive; chasing-tail.md item 1) ---- *)
  let collect_apps e =
    let rec go e acc =
      match B.view e with B.App (f, a) -> go f (a :: acc) | _ -> (e, acc)
    in
    go e []

  let mk_apps f args = List.fold_left B.mk_app f args

  (* ---- the unified tail-recursive tree walker (chasing-tail.md item 2) ----
     One instruction/value-stack traversal implements instantiate, abstract,
     level substitution, and occurrence checks — no recursion on term size. *)
  module Subst = struct
    type visitor =
      { on_bvar : int -> int -> B.expr option   (* index, binders crossed *)
      ; on_fvar : int -> int -> B.expr option   (* id, binders crossed *)
      ; on_sort : Level.t -> Level.t option
      ; on_const : name -> Level.t list -> (name * Level.t list) option
      ; on_other : B.opaque -> B.expr option
      }

    let default_visitor =
      { on_bvar = (fun _ _ -> None)
      ; on_fvar = (fun _ _ -> None)
      ; on_sort = (fun _ -> None)
      ; on_const = (fun _ _ -> None)
      ; on_other = (fun _ -> None)
      }

    type instr =
      | Visit of B.expr * int
      | BApp
      | BLam of name
      | BPi of name
      | BLet of name
      | BProj of name * int

    let transform body v =
      let rec step instrs vals =
        match instrs with
        | [] -> (match vals with [ r ] -> r | _ -> assert false)
        | Visit (e, d) :: is -> begin
            match B.view e with
            | B.BVar k -> begin
                match v.on_bvar k d with
                | Some r -> step is (r :: vals)
                | None -> step is (e :: vals)
              end
            | B.FVar (id, _, _) -> begin
                match v.on_fvar id d with
                | Some r -> step is (r :: vals)
                | None -> step is (e :: vals)
              end
            | B.Sort l -> begin
                match v.on_sort l with
                | Some l' -> step is (B.mk_sort l' :: vals)
                | None -> step is (e :: vals)
              end
            | B.Const (n, ls) -> begin
                match v.on_const n ls with
                | Some (n', ls') -> step is (B.mk_const n' ls' :: vals)
                | None -> step is (e :: vals)
              end
            | B.App (f, a) -> step (Visit (f, d) :: Visit (a, d) :: BApp :: is) vals
            | B.Lam (n, ty, bd) ->
                step (Visit (ty, d) :: Visit (bd, d + 1) :: BLam n :: is) vals
            | B.Pi (n, dom, cod) ->
                step (Visit (dom, d) :: Visit (cod, d + 1) :: BPi n :: is) vals
            | B.Let (n, ty, val_, bd) ->
                step (Visit (ty, d) :: Visit (val_, d) :: Visit (bd, d + 1) :: BLet n :: is)
                  vals
            | B.Proj (n, i, e') -> step (Visit (e', d) :: BProj (n, i) :: is) vals
            | B.Other o -> begin
                match v.on_other o with
                | Some r -> step is (r :: vals)
                | None -> step is (e :: vals)
              end
          end
        | BApp :: is -> (match vals with a :: f :: vs -> step is (B.mk_app f a :: vs) | _ -> assert false)
        | BLam n :: is -> (match vals with bd :: ty :: vs -> step is (B.mk_lam n ty bd :: vs) | _ -> assert false)
        | BPi n :: is -> (match vals with cod :: dom :: vs -> step is (B.mk_pi n dom cod :: vs) | _ -> assert false)
        | BLet n :: is ->
            (match vals with bd :: val_ :: ty :: vs -> step is (B.mk_let n ty val_ bd :: vs) | _ -> assert false)
        | BProj (n, i) :: is -> (match vals with e' :: vs -> step is (B.mk_proj n i e' :: vs) | _ -> assert false)
      in
      step [ Visit (body, 0) ] []
  end

  (* beta/zeta opening: replace occurrences of the outermost binder
     (BVar k seen at binder-depth k — no shifting, locally nameless) with
     a ready-made expression, typically a fresh FVar. *)
  let subst_bvar0 body replacement =
    Subst.transform body
      { Subst.default_visitor with
        on_bvar = (fun k d -> if k = d then Some replacement else None)
      }

  (* close the outermost binder: FVar id occurrences (at depth d) -> BVar d *)
  let abstract_fvar body id =
    Subst.transform body
      { Subst.default_visitor with
        on_fvar = (fun i d -> if i = id then Some (B.mk_bvar d) else None)
      }

  let subst_level_param body p repl =
    Subst.transform body
      { Subst.default_visitor with
        on_const =
          (fun n ls -> Some (n, List.map (fun l -> Level.subst_param l p repl) ls))
      }

  let has_fvar e =
    (try
       Subst.transform e
         { Subst.default_visitor with on_fvar = (fun _ _ -> raise Exit) }
       |> ignore;
       false
     with Exit -> true)
end
