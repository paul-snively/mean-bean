(* kernel.ml — the shared Lean 4 kernel: a de Bruijn-complete CIC core as a
   functor over a pure-Stdlib BACKEND. See PLAN.md.
   - Names are concrete strings; backends may intern (mean will).
   - The kernel owns the environment (immutable Map); mean wraps it at the P4
     scheduler layer: only kernel functions produce verified `Decl.t` values.
   - `view`'s `Other` case hides backend nodes (mean's Nat literals).
   - Parsers may hand raw levels; the Level module normalizes unconditionally. *)

module Name = struct
  type t = string
  let equal = String.equal
  let compare = String.compare
end

(* Kernel rejections: top-level so drivers can catch them across instances *)
exception TypeError of string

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

(* Canonical level algebra: Max-trees of sorted, deduplicated atoms
   (Succ^k Zero or Succ^k Param p), single atoms collapsed. Smart constructors
   re-normalize, so structural `level_eq` = semantic level equality. *)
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
  (* atomize iteratively: 200k-deep Succ/Max spines must not touch the call
     stack; IMax recurses 1-deep per occurrence (chains are parser-shallow). *)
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
  (* canonical rebuild: sort, dedup, drop subsumed atoms (Max(u, S u) = S u
     — uniqueness needs full subsumption removal), factor common Succ, recurse *)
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
    (* Lean-faithful proj: structure name (proj_sname), field index, base *)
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
  (* hidden-node equality/typing (mean: Z.equal/Nat); kernel stays literal-blind *)
  val def_eq_other : opaque -> opaque -> bool
  val other_type : opaque -> expr option
  (* transparency hook: whnf unfolds a hidden node when the backend can show
     it kernel-visibly (mean v0: Nat literals as zero/succ chains). None = stuck *)
  val expand_other : opaque -> expr option
  (* memoization hooks: identity in bean, table-backed in mean *)
  val memo_whnf : (expr -> expr) -> expr -> expr
  val memo_def_eq : (expr -> expr -> bool) -> expr -> expr -> bool
  (* Nat literal fast-paths: None in bean, Zarith in mean (P4) *)
  val reduce_nat_prim : Name.t -> expr list -> expr option
end

module Make (B : BACKEND) = struct
  module Level = Level (B)

  type name = Name.t
  (* Locally nameless fresh supply; one Make instance per domain (see PLAN.md). *)
  let fresh_ctr = ref 0
  let fresh_id () = incr fresh_ctr; !fresh_ctr
  let mk_fvar id name ty = B.mk_fvar id name ty

  (* ---- declarations & environment ---- *)
  module Decl = struct
    type ctor = { ctor_name : name; ctor_type : B.expr; n_fields : int }
    (* Derived fields (never export-trusted): is_prop, subsingleton (Prop
       elimination), is_k_target (K privileges — never granted). `ty` is the
       inductive's own type, cross-checked by check_decl. *)
    type ind =
      { ty : B.expr; levels : name list; n_params : int; n_indices : int
      ; ctors : ctor array; is_prop : bool; is_k_target : bool
      ; subsingleton : bool }
    type t =
      | Axiom of { levels : name list; ty : B.expr }
      | Definition of { levels : name list; ty : B.expr; body : B.expr }
      (* opaque-hinted defs: value re-checked, defeq-transparent (export
         semantics, corpus-pinned); theorem bodies re-checked, never trusted *)
      | Opaque of { levels : name list; ty : B.expr; body : B.expr }
      | Theorem of { levels : name list; ty : B.expr; body : B.expr }
      | Inductive of ind
      (* ind: the ctor's inductive (Lean stores it; Proj checks name against it) *)
      | Constructor of { levels : name list; ind : name; ty : B.expr; n_fields : int }
      (* rec_fields.(j): structurally-recursive ctor-j fields, aligned with
         Inductive.ctors; derived here, consulted by iota *)
      | Recursor of
          { levels : name list; ty : B.expr; ind : name; n_params : int
          ; rec_fields : int list array }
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

  (* ---- unified tail-recursive tree walker (chasing-tail.md item 2): one
     instruction/value-stack traversal, no recursion on term size ---- *)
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
    (* per-call memo keyed physically on (node, binder depth): corpus terms are
       sharing DAGs; unmemoized descent blows up on doubling fixtures, and memo
       keeps the OUTPUT a DAG. Pointer hash: Obj.magic on the aligned block *)
    module Tbl = Hashtbl.Make (struct
      type t = B.expr * int
      let equal (e1, d1) (e2, d2) = e1 == e2 && d1 = d2
      let hash (e, d) = ((Obj.magic (Obj.repr e) : int) lsr 3) lxor (d * 0x5bd1e995)
    end)
    type instr =
      | Visit of B.expr * int
      | VisitR of B.expr * int (* raw dispatch for a memo miss *)
      | KStore of B.expr * int
      | BApp
      | BLam of name
      | BPi of name
      | BLet of name
      | BProj of name * int
    let transform body v =
      let memo = Tbl.create 32 in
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
            | (B.App _ | B.Lam _ | B.Pi _ | B.Let _ | B.Proj _) -> begin
                match Tbl.find_opt memo (e, d) with
                | Some r -> step is (r :: vals)
                | None -> step (VisitR (e, d) :: KStore (e, d) :: is) vals
              end
            | B.Other o -> begin
                match v.on_other o with
                | Some r -> step is (r :: vals)
                | None -> step is (e :: vals)
              end
          end
        | VisitR (e, d) :: is -> begin
            match B.view e with
            | B.App (f, a) -> step (Visit (f, d) :: Visit (a, d) :: BApp :: is) vals
            | B.Lam (n, ty, bd) ->
                step (Visit (ty, d) :: Visit (bd, d + 1) :: BLam n :: is) vals
            | B.Pi (n, dom, cod) ->
                step (Visit (dom, d) :: Visit (cod, d + 1) :: BPi n :: is) vals
            | B.Let (n, ty, val_, bd) ->
                step (Visit (ty, d) :: Visit (val_, d) :: Visit (bd, d + 1) :: BLet n :: is)
                  vals
            | B.Proj (n, i, e') -> step (Visit (e', d) :: BProj (n, i) :: is) vals
            | _ -> assert false
          end
        | KStore (e, d) :: is -> begin
            match vals with
            | r :: vs -> Tbl.add memo (e, d) r; step is (r :: vs)
            | _ -> assert false
          end
        | BApp :: is -> (match vals with a :: f :: vs -> step is (B.mk_app f a :: vs) | _ -> assert false)
        | BLam n :: is -> (match vals with bd :: ty :: vs -> step is (B.mk_lam n ty bd :: vs) | _ -> assert false)
        | BPi n :: is -> (match vals with cod :: dom :: vs -> step is (B.mk_pi n dom cod :: vs) | _ -> assert false)
        | BLet n :: is ->
            (match vals with bd :: val_ :: ty :: vs -> step is (B.mk_let n ty val_ bd :: vs) | _ -> assert false)
        | BProj (n, i) :: is ->
            (match vals with e' :: vs -> step is (B.mk_proj n i e' :: vs) | _ -> assert false)
      in
      step [ Visit (body, 0) ] []
  end
  (* beta/zeta opening: replace the outermost binder's occurrences (BVar k at
     binder-depth k) with the outside expression, shifted per occurrence depth.
     Removing the binder RE-ANCHORS: outer refs (k > d) decrement (Lean's
     generalized termSubstTop). *)
  (* lift FREE indices only: at binder-depth d, k >= d points outside the term
     (home-depth); internal refs (k < d) never move — naive shifts corrupt types
     under internal binders (the defEqLambda fixture catches exactly this). *)
  let shift_bvars e n =
    if n = 0 then e
    else
      Subst.transform e
        { Subst.default_visitor with
          on_bvar = (fun k d -> if k >= d then Some (B.mk_bvar (k + n)) else None) }

  let subst_bvar0 body replacement =
    Subst.transform body
      { Subst.default_visitor with
        on_bvar =
          (fun k d ->
            if k = d then Some (shift_bvars replacement d)
            else if k > d then Some (B.mk_bvar (k - 1))
            else None)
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
        on_sort = (fun l -> Some (Level.subst_param l p repl))
      ; on_const =
          (fun n ls -> Some (n, List.map (fun l -> Level.subst_param l p repl) ls))
      }

  let has_fvar e =
    (try
       Subst.transform e
         { Subst.default_visitor with on_fvar = (fun _ _ -> raise Exit) }
       |> ignore;
       false
     with Exit -> true)

  (* ---- helpers shared by reduction and inference ---- *)

  let instantiate_levels e ps ls =
    if List.length ps <> List.length ls then None
    else Some (List.fold_left2 (fun acc p l -> subst_level_param acc p l) e ps ls)

  let level_eq l1 l2 = Level.leq l1 l2 && Level.leq l2 l1

  (* ---- whnf machine ---- (head, elim-stack): App/Proj peel iteratively;
     beta/zeta/delta/iota continue the same loop. Recursor iota is the only
     recursive call, bounded by nested recursor-majors, not term size. *)
  type elim = SArg of B.expr | SProj of name * int

  let peel e =
    let rec go e acc =
      match B.view e with
      | B.App (f, a) -> go f (SArg a :: acc)
      | B.Proj (n, i, b) -> go b (SProj (n, i) :: acc)
      | _ -> (e, acc)
    in
    go e []

  let rebuild head elims =
    List.fold_left
      (fun h k ->
        match k with SArg a -> B.mk_app h a | SProj (n, i) -> B.mk_proj n i h)
      head elims
  (* take k leading SArg eliminations; None if the shape does not match *)
  let take_args k elims =
    let rec go k acc es =
      if k = 0 then Some (List.rev acc, es)
      else
        match es with
        | SArg a :: rest -> go (k - 1) (a :: acc) rest
        | _ -> None
    in
    go k [] elims
  (* (c a1..an).{sname,i} ~> args[n_params + i] — Lean reduce_proj_core: ctor
     args include params, the index counts fields, ctor must belong to sn *)
  let iota_ctor env ctor_name elims =
    let rec lead es acc =
      match es with SArg a :: rest -> lead rest (a :: acc) | _ -> (List.rev acc, es)
    in
    let args, tl = lead elims [] in
    match tl with
    | SProj (sn, i) :: rest -> begin
        match (Env.lookup env sn, Env.lookup env ctor_name) with
        | ( Some (Decl.Inductive { n_params; _ })
          , Some (Decl.Constructor { ind; _ }) ) when Name.equal ind sn ->
            if n_params + i < List.length args then Some (List.nth args (n_params + i), rest)
            else None
        | _ -> None
      end
    | _ -> None

  let first_n n xs = List.filteri (fun i _ -> i < n) xs
  let drop_n n xs = List.filteri (fun i _ -> i >= n) xs
  let all_args es = List.for_all (fun k -> match k with SArg _ -> true | _ -> false) es
  let unarg k = match k with SArg a -> a | SProj _ -> assert false
  (* rec m params minors (c a1..ak) ~> c-minor_j a1..ak (rec .. a_p)...
     Well-typed shape only: motive + params + one minor per ctor + major.
     Indexed inductives stay stuck until the P2 synthesizer. *)
  let rec whnf' env e =
    let head, elims = peel e in
    loop env head elims
  and iota_rec env name levels ind n_params rec_fields elims =
    match Env.lookup env ind with
    | Some (Decl.Inductive { n_indices; ctors; _ }) when n_indices = 0 -> begin
        let nc = Array.length ctors in
        match take_args (1 + n_params + nc) elims with
        | Some (front, SArg major :: rest) -> begin
            let mh, margs = peel (whnf' env major) in
            match B.view mh with
            | B.Const (c, _) when all_args margs -> begin
                let j = ref (-1) in
                Array.iteri
                  (fun i (ct : Decl.ctor) -> if Name.equal ct.ctor_name c then j := i)
                  ctors;
                if !j < 0 then None (* major is not a ctor of this inductive *)
                else begin
                  let motive = List.hd front in
                  let params = first_n n_params (List.tl front) in
                  let minors = drop_n n_params (List.tl front) in
                  let fields = List.map unarg margs in
                  let rec_call a =
                    rebuild
                      (B.mk_const name levels)
                      (List.map (fun x -> SArg x) (motive :: params @ minors @ [ a ]))
                  in
                  let minor = List.nth front (1 + n_params + !j) in
                  let rec_calls = List.map (fun p -> rec_call (List.nth fields p)) rec_fields.(!j) in
                  Some (mk_apps minor (fields @ rec_calls), rest)
                end
              end
            | _ -> None
          end
        | _ -> None
      end
    | _ -> None
  (* every reduction's result must be re-peeled: its head may be an App/Proj node *)
  and step_head env e elims =
    let h, es = peel e in
    loop env h (es @ elims)
  and loop env head elims =
    match B.view head with
    | B.Lam (_, _, body) -> begin
        match elims with
        | SArg a :: rest -> step_head env (subst_bvar0 body a) rest
        | _ -> rebuild head elims
      end
    | B.Let (_, _, v, body) -> step_head env (subst_bvar0 body v) elims
    | B.Proj (n, i, base) -> step_head env base (SProj (n, i) :: elims)
    | B.Const (n, ls) -> begin
        match Env.lookup env n with
        | Some (Decl.Definition { levels; body; _ }) -> begin
            match instantiate_levels body levels ls with
            | Some body' -> step_head env body' elims
            | None -> rebuild head elims (* arity mismatch: stuck *)
          end
        (* opaque-hinted defs: kernel-checked bodies, defeq-transparent
           (betaReduction/defEqLambda good fixtures pin this). *)
        | Some (Decl.Opaque { levels; body; _ }) -> begin
            match instantiate_levels body levels ls with
            | Some body' -> step_head env body' elims
            | None -> rebuild head elims
          end
        | Some (Decl.Constructor _) -> begin
            match iota_ctor env n elims with
            | Some (h', e') -> step_head env h' e'
            | None -> rebuild head elims
          end
        | Some (Decl.Recursor { ind; n_params; rec_fields; _ }) -> begin
            match iota_rec env n ls ind n_params rec_fields elims with
            | Some (h', e') -> step_head env h' e'
            | None -> rebuild head elims
          end
        | Some _ | None -> rebuild head elims
      end
    | B.Other o -> begin
        match B.expand_other o with
        | Some e' -> step_head env e' elims
        | None -> rebuild head elims
      end
    | _ -> rebuild head elims

  let whnf env e = B.memo_whnf (whnf' env) e

  (* ---- is_def_eq (worklist, Lean-style): rigid FVars — distinct ids never
     unify; alpha = opening both sides with the *same* fresh id. No metas. *)
  exception NotDefEq


  (* ---- bidirectional inference (instruction-stack machine, same shape as
     Subst.transform: independent of term depth) ---- *)
  type infer_instr =
    | V of B.expr * B.expr list
    | KFun of B.expr * B.expr list
    | KArg of B.expr * B.expr * B.expr
    | KLam1 of name * B.expr * B.expr * B.expr list
    | KLam2 of name * B.expr
    | KPi0 of name * B.expr * B.expr * B.expr list
    | KPi1 of Level.t
    | KLet1 of name * B.expr * B.expr * B.expr * B.expr list
    | KLet2 of name * B.expr * B.expr * B.expr * B.expr list
    | KLet3 of B.expr
    | KProj of name * int * B.expr * B.expr list
    | KStore of B.expr * B.expr list
    | VRaw of B.view * B.expr list
  (* Local context: innermost-first, entries are binder domains as written at
     their home depth — entry k sits k+1 binders above the use site, so lookups
     shift by k+1 (dependent domains make the shift observable in practice). *)
  let ctx_bvar ctx k =
    if k < 0 || k >= List.length ctx then raise (TypeError "unbound de Bruijn index")
    else shift_bvars (List.nth ctx k) (k + 1)
  (* whnf'd term must be `Sort l` (with no pending eliminations) *)
  let as_sort env e =
    match peel (whnf' env e) with
    | h, [] -> (match B.view h with B.Sort l -> l | _ -> raise (TypeError "expected a sort"))
    | _ -> raise (TypeError "expected a sort")
  (* likewise for a function type *)
  let as_pi env e =
    match peel (whnf' env e) with
    | h, [] -> begin
        match B.view h with
        | B.Pi (x, dom, cod) -> (x, dom, cod)
        | _ -> raise (TypeError "expected a function type")
      end
    | _ -> raise (TypeError "expected a function type")
  (* does a codomain mention its own binder? open it with a probe FVar and see
     whether the probe survives *)
  (* Per-call sharing memo, physically keyed: perf fixtures are doubling DAGs
     (each level references the previous twice); inferring the tree is 2^depth,
     the DAG linear; same pointer => same (expr, ctx) => same type. Interning
     binder cons cells is what turns physically equal contexts into real hits. *)
  module PtrKey = struct
    type t = B.expr * B.expr list
    let equal (e1, c1) (e2, c2) = e1 == e2 && c1 == c2
    let hash (e, c) =
      ((Obj.magic (Obj.repr e) : int) lsr 3) lxor ((Obj.magic (Obj.repr c) : int) lsr 6)
  end
  module Memo = Hashtbl.Make (PtrKey)
  module Intern = Hashtbl.Make (PtrKey)

  let rec infer env ctx0 e0 =
    let memo = Memo.create 256 in
    let intern = Intern.create 64 in
    let push ctx dom =
      match Intern.find intern (dom, ctx) with
      | c -> c
      | exception Not_found ->
          let c = dom :: ctx in Intern.add intern (dom, ctx) c; c
    in
    let rec step instrs vals =
      match instrs with
      | [] -> (match vals with [ r ] -> r | _ -> assert false)
      | V (e, ctx) :: is -> begin
          match B.view e with
          | (B.App _ | B.Lam _ | B.Pi _ | B.Let _ | B.Proj _) as compound -> begin
              match Memo.find_opt memo (e, ctx) with
              | Some t -> step is (t :: vals)
              | None -> step (VRaw (compound, ctx) :: KStore (e, ctx) :: is) vals
            end
          | B.BVar k -> step is (ctx_bvar ctx k :: vals)
          | B.FVar (_, _, ty) -> step is (ty :: vals)
          | B.Sort l -> step is (B.mk_sort (Level.succ l) :: vals)
          | B.Const (n, ls) -> begin
              match Env.lookup env n with
              | Some (Decl.Axiom { levels; ty })
              | Some (Decl.Definition { levels; ty; _ })
              | Some (Decl.Opaque { levels; ty; _ })
              | Some (Decl.Theorem { levels; ty; _ })
              | Some (Decl.Constructor { levels; ty; _ })
              | Some (Decl.Recursor { levels; ty; _ })
              | Some (Decl.Inductive { levels; ty; _ }) -> begin
                  match instantiate_levels ty levels ls with
                  | Some ty' -> step is (ty' :: vals)
                  | None -> raise (TypeError "universe level arity mismatch")
                end
              | None -> raise (TypeError ("unknown constant " ^ n))
            end
          | B.Other o -> begin
              match B.other_type o with
              | Some ty -> step is (ty :: vals)
              | None -> raise (TypeError "cannot infer hidden node")
            end
        end
      | VRaw (B.App (f, a), ctx) :: is -> step (V (f, ctx) :: KFun (a, ctx) :: is) vals
      | VRaw (B.Lam (x, dom, body), ctx) :: is ->
          step (V (dom, ctx) :: KLam1 (x, dom, body, ctx) :: is) vals
      | VRaw (B.Pi (x, dom, cod), ctx) :: is ->
          step (V (dom, ctx) :: KPi0 (x, dom, cod, ctx) :: is) vals
      | VRaw (B.Let (x, ty, v, body), ctx) :: is ->
          step (V (ty, ctx) :: KLet1 (x, ty, v, body, ctx) :: is) vals
      | VRaw (B.Proj (n, i, base), ctx) :: is ->
          step (V (base, ctx) :: KProj (n, i, base, ctx) :: is) vals
      | VRaw (_, _) :: _ -> assert false (* only compound views are ever wrapped *)
      | KStore (e, ctx) :: is -> begin
          match vals with
          | t :: vs -> Memo.add memo (e, ctx) t; step is (t :: vs)
          | _ -> assert false
        end
      | KFun (a, ctx) :: is -> begin
          match vals with
          | tf :: vs ->
              let _, dom, cod = as_pi env tf in
              step (V (a, ctx) :: KArg (dom, cod, a) :: is) vs
          | _ -> assert false
        end
      | KArg (dom, cod, a) :: is -> begin
          match vals with
          | ta :: vs ->
              if not (is_def_eq env ta dom) then raise (TypeError "argument type mismatch")
              else step is (subst_bvar0 cod a :: vs)
          | _ -> assert false
        end
      | KLam1 (x, dom, body, ctx) :: is -> begin
          match vals with
          | tdom :: vs ->
              ignore (as_sort env tdom);
              step (V (body, push ctx dom) :: KLam2 (x, dom) :: is) vs
          | _ -> assert false
        end
      | KLam2 (x, dom) :: is -> begin
          match vals with
          | cod :: vs -> step is (B.mk_pi x dom cod :: vs)
          | _ -> assert false
        end
      | KPi0 (_, dom, cod, ctx) :: is -> begin
          match vals with
          | tdom :: vs ->
              let s1 = as_sort env tdom in
              step (V (cod, push ctx dom) :: KPi1 s1 :: is) vs
          | _ -> assert false
        end
      | KPi1 s1 :: is -> begin
          match vals with
          | tcod :: vs ->
              let s2 = as_sort env tcod in
              (* Lean infer_pi folds telescope levels with imax *)
              step is (B.mk_sort (Level.imax s1 s2) :: vs)
          | _ -> assert false
        end
      | KLet1 (x, ty, v, body, ctx) :: is -> begin
          match vals with
          | tty :: vs ->
              ignore (as_sort env tty);
              step (V (v, ctx) :: KLet2 (x, ty, v, body, ctx) :: is) vs
          | _ -> assert false
        end
      | KLet2 (_, ty, v, body, ctx) :: is -> begin
          match vals with
          | tv :: vs ->
              if not (is_def_eq env tv ty) then raise (TypeError "let value type mismatch")
              else step (V (body, push ctx ty) :: KLet3 v :: is) vs
          | _ -> assert false
        end
      | KLet3 v :: is -> begin
          match vals with
          | tbody :: vs -> step is (subst_bvar0 tbody v :: vs)
          | _ -> assert false
        end
      | KProj (sn, idx, base, ctx) :: is -> begin
          match vals with
          | tbase :: vs -> step is (infer_proj env ctx sn idx base tbase :: vs)
          | _ -> assert false
        end
    in
    step [ V (e0, ctx0) ] []
  (* Lean is_prop: the inferred sort level normalizes to zero *)
  and is_prop env ctx e = Level.is_zero (as_sort env (infer env ctx e))
  (* Lean 4.29 is_def_eq_proof_irrel: if the LEFT side's inferred type is a
     prop, the pair is defeq exactly when their types are. Placed on failure
     recovery: congruence success already implies defeq, same verdict, cheaper. *)
  and is_def_eq env a b =
    let rec loop pending =
      match pending with
      | [] -> true
      | (l, r) :: rest ->
          if B.expr_eq l r then loop rest
          else begin
            let l' = whnf' env l in
            let r' = whnf' env r in
            if not (B.expr_eq l l') || not (B.expr_eq r r') then loop ((l', r') :: rest)
            else decompose l' r' rest
          end
    and decompose l r rest =
      (* l, r are whnf-normal: their heads are stuck; App/Proj structure sits
         in the elimination stacks *)
      let h1, s1 = peel l in
      let h2, s2 = peel r in
      match (B.view h1, B.view h2) with
      | (B.Lam (_, d1, b1), B.Lam (_, d2, b2))
      | (B.Pi (_, d1, b1), B.Pi (_, d2, b2)) ->
          (* Lean is_def_eq_binding: same fresh id opens both sides — alpha via
             rigid locally-nameless vars *)
          let f = fresh_id () in
          loop
            ((d1, d2) :: (subst_bvar0 b1 (mk_fvar f "e" d1), subst_bvar0 b2 (mk_fvar f "e" d2))
            :: zip_elims s1 s2 @ rest)
      | B.Lam (_, d, b), _ when s1 = [] ->
          let f = fresh_id () in
          loop ((subst_bvar0 b (mk_fvar f "e" d), B.mk_app r (mk_fvar f "e" d)) :: rest)
      | _, B.Lam (_, d, b) when s2 = [] ->
          let f = fresh_id () in
          loop ((B.mk_app l (mk_fvar f "e" d), subst_bvar0 b (mk_fvar f "e" d)) :: rest)
      | _ ->
          (* infer failure = not (yet provable) a prop site: NotDefEq, so
             is_def_eq stays total on unchecked pairs (kernel callers only
             feed checked terms; fuzzers do not) *)
          let recover () =
            try
              let tl = infer env [] l in
              if is_prop env [] tl && is_def_eq env tl (infer env [] r) then loop rest
              else raise NotDefEq
            with TypeError _ -> raise NotDefEq
          in
          if head_eq h1 h2 then
            (try loop (zip_elims s1 s2 @ rest) with NotDefEq -> recover ())
          else recover ()
    and head_eq h1 h2 =
      match (B.view h1, B.view h2) with
      | B.BVar i, B.BVar j -> i = j
      | B.FVar (i, _, _), B.FVar (j, _, _) -> i = j
      | B.Sort l1, B.Sort l2 -> level_eq l1 l2
      | B.Const (n1, ls1), B.Const (n2, ls2) ->
          Name.equal n1 n2 && List.length ls1 = List.length ls2
          && List.for_all2 level_eq ls1 ls2
      | B.Other o1, B.Other o2 -> B.def_eq_other o1 o2
      | _ -> false
    and zip_elims s1 s2 =
      if List.length s1 <> List.length s2 then raise NotDefEq;
      List.filter_map
        (fun (k1, k2) ->
          match (k1, k2) with
          | SArg a, SArg b -> Some (a, b)
          | SProj (n1, i), SProj (n2, j) when Name.equal n1 n2 && i = j -> None
          (* identical kernel projection elimination *)
          | _ -> raise NotDefEq)
        (List.combine s1 s2)
    in
    B.memo_def_eq
      (fun a b -> try loop [ (a, b) ] with NotDefEq -> false)
      a b
  (* Lean infer_proj, faithfully: base type whnf's to `I args` (I = the
     single-ctor inductive, args = params ++ indices); the field type is the ctor
     telescope, params substituted, dependent fields instantiated by earlier projs. *)
  and infer_proj env ctx sn idx base tbase =
    let ty = whnf' env tbase in
    let h, elims = peel ty in
    match (B.view h, Env.lookup env sn) with
    | B.Const (n, ls), Some (Decl.Inductive { n_params; n_indices; ctors; _ })
        when Name.equal n sn && Array.length ctors = 1 ->
        if idx < 0 || not (all_args elims) then raise (TypeError "invalid projection")
        else begin
          let args = List.map unarg elims in
          if List.length args <> n_params + n_indices then
            raise (TypeError "projection type arity")
          else begin
            let cname = ctors.(0).ctor_name in
            match Env.lookup env cname with
            | Some (Decl.Constructor { levels; ind; ty = cty; _ }) when Name.equal ind sn ->
                let r =
                  ref
                    (match instantiate_levels cty levels ls with
                     | Some t -> t
                     | None -> raise (TypeError "constructor level arity"))
                in
                let prop_ty = is_prop env ctx ty in
                for i = 0 to n_params - 1 do
                  let _, _, cod = as_pi env !r in
                  r := subst_bvar0 cod (List.nth args i)
                done;
                (* Lean instantiates EVERY peeled field with its projection:
                   skipping unmentioned fields leaves later field types over-anchored
                   (And.right infers `a` not `b`). *)
                for i = 0 to idx - 1 do
                  let _, dom, cod = as_pi env !r in
                  if prop_ty && not (is_prop env ctx dom) then
                    raise (TypeError "Prop structure field depends on a data field");
                  r := subst_bvar0 cod (B.mk_proj sn i base)
                done;
                let _, dom, _ = as_pi env !r in
                if prop_ty && not (is_prop env ctx dom) then
                  raise (TypeError "projection extracts data from a Prop");
                dom
            | _ -> raise (TypeError "unknown projection constructor")
          end
        end
    | _ -> raise (TypeError "projection from a non-structure type")

  (* ---- declaration checking: the only way a Decl enters an Env ---- *)
  let is_closed e = not (has_fvar e)
  (* Lean check_level: decls may only reference their own level parameters *)
  let level_params e =
    let acc = ref [] in
    Subst.transform e
      { Subst.default_visitor with
        on_sort = (fun l -> acc := Level.atomize l @ !acc; None)
      ; on_const = (fun _ ls -> List.iter (fun l -> acc := Level.atomize l @ !acc) ls; None)
      }
    |> ignore;
    !acc

  let check_levels e allowed =
    List.iter
      (fun (a : Level.atom) ->
        match a.kind with
        | Level.AParam p ->
            if not (List.exists (Name.equal p) allowed) then
              raise (TypeError "invalid reference to undefined universe level parameter")
        | Level.AZero -> ())
      (level_params e)
  (* Peel top-level Pi telescopes of whnf'd types: (domains, head, spine) *)
  let rec pi_chain env e acc =
    let h, elims = peel (whnf' env e) in
    match (elims, B.view h) with
    | ([], B.Pi (_, dom, cod)) -> pi_chain env cod (dom :: acc)
    | _ -> (List.rev acc, h, elims)
  (* Lean's isProp for an inductive's kind: the final codomain of the whnf'd
     telescope must normalize to Sort 0 — never a syntactic match (#14613). *)
  let is_prop_kind env e =
    let _, h, elims = pi_chain env e [] in
    match (elims, B.view h) with
    | ([], B.Sort l) -> Level.is_zero l
    | _ -> false
  (* Prop-ness/subsingleton DERIVED, export flags ignored; is_k_target always
     false (no K privileges granted); subsingleton conservative (never grants) *)
  let derive_inductive env (i : Decl.ind) =
    let is_prop = is_prop_kind env i.ty in
    { i with
      is_prop
    ; subsingleton = is_prop && Array.length i.ctors <= 1
    ; is_k_target = false
    }
  (* Recursive ctor positions derived from the telescope: field k is recursive
     when its type whnf's to this inductive applied; export `rules` unread *)
  let derive_rec_fields env ind_name (i : Decl.ind) (c : Decl.ctor) =
    let doms, _, _ = pi_chain env c.ctor_type [] in
    if List.length doms <> i.n_params + c.n_fields then
      raise (TypeError "constructor arity mismatch")
    else
      List.init c.n_fields (fun k -> k + i.n_params)
      |> List.filter
           (fun k ->
             match B.view (fst (peel (whnf' env (List.nth doms k)))) with
             | B.Const (n, _) -> Name.equal n ind_name
             | _ -> false)
      |> List.map (fun k -> k - i.n_params)
  (* Gate for single-motive, non-indexed recursors: the exported type must
     telescope over motive + params + one minor per ctor + major exactly *)
  let derive_recursor env d =
    match d with
    | Decl.Recursor r -> begin
        match Env.lookup env r.ind with
        | Some (Decl.Inductive i) when i.n_indices = 0 ->
            let nc = Array.length i.ctors in
            let doms, _, _ = pi_chain env r.ty [] in
            if List.length doms <> 1 + i.n_params + nc + 1 then
              raise (TypeError "recursor arity mismatch")
            else
              Decl.Recursor
                { r with
                  rec_fields = Array.map (derive_rec_fields env r.ind i) i.ctors
                ; n_params = i.n_params }
        | Some _ -> d (* indexed inductive: its recursor stays stuck until P2 *)
        | None -> raise (TypeError "recursor without inductive")
      end
    | _ -> d

  (* Lean rejects a declaration listing the same universe parameter twice *)
  let no_dup_levels ls =
    if List.length (List.sort_uniq Name.compare ls) <> List.length ls then
      raise (TypeError "duplicate level parameter")

  let check_decl env d : unit =
    (* TYPE well-formed = closed + own unique level params + sort-of-sort *)
    let wf ty levels =
      if not (is_closed ty) then raise (TypeError "open declaration");
      no_dup_levels levels;
      check_levels ty levels;
      as_sort env (infer env [] ty)
    in
    (* body: level-checked, inferred, and defeq-verified against the type *)
    let body_checked levels ty body =
      if not (is_closed body) then raise (TypeError "open declaration");
      check_levels body levels;
      if not (is_def_eq env (infer env [] body) ty) then
        raise (TypeError "body type mismatch")
    in
    match d with
    | Decl.Axiom { levels; ty; _ } -> ignore (wf ty levels)
    | Decl.Constructor { levels; ind; ty; n_fields; _ } ->
        ignore (wf ty levels);
        (match Env.lookup env ind with
         | Some (Decl.Inductive i) ->
             let doms, h, es = pi_chain env ty [] in
             if List.length doms <> i.n_params + n_fields then
               raise (TypeError "constructor arity mismatch")
             else if
               (match B.view h with
                | B.Const (n, _) -> not (Name.equal n ind)
                | _ -> true)
               || not (all_args es)
               || List.length es <> i.n_params + i.n_indices
             then raise (TypeError "constructor result mismatch")
         | _ -> raise (TypeError "constructor without inductive"))
    | Decl.Theorem { levels; ty; body; _ } ->
        (* theorem propositions must have sort Prop (arena nonPropThm fixture) *)
        let l = wf ty levels in
        if not (Level.leq l Level.zero && Level.leq Level.zero l) then
          raise (TypeError "theorem outside Prop");
        body_checked levels ty body
    | Decl.Definition { levels; ty; body; _ } ->
        ignore (wf ty levels); body_checked levels ty body
    | Decl.Opaque { levels; ty; body; _ } ->
        (* opaque values: kernel-checked like bodies, defeq-transparent *)
        ignore (wf ty levels); body_checked levels ty body
    | Decl.Inductive { levels; ty; ctors; is_prop; is_k_target; n_params; n_indices; _ }
        ->
        if is_k_target && not is_prop then raise (TypeError "K-target outside Prop");
        ignore (wf ty levels);
        (* the inductive type must be exactly params+indices Pi binders over a
           bare Sort (Lean: "final result must be a sort") *)
        (let doms, h, es = pi_chain env ty [] in
         if List.length doms <> n_params + n_indices || es <> [] then
           raise (TypeError "inductive type arity");
         match B.view h with B.Sort _ -> () | _ -> raise (TypeError "inductive type not sort-valued"));
        (* ctor names distinct: the kernel env has exactly one slot per name *)
        ignore
          (Array.fold_left
             (fun s (c : Decl.ctor) ->
               if List.mem c.ctor_name s then raise (TypeError "duplicate constructor");
               ignore (wf c.ctor_type levels); c.ctor_name :: s)
             [] ctors)
    | Decl.Recursor { levels; ty; ind; rec_fields; _ } ->
        ignore (wf ty levels);
        (match Env.lookup env ind with
         | Some (Decl.Inductive i) ->
             if Array.length rec_fields <> Array.length i.ctors then
               raise (TypeError "recursor/constructor mismatch")
             else
               Array.iteri
                 (fun j rf ->
                   List.iter
                     (fun f ->
                       if f < 0 || f >= i.ctors.(j).n_fields then
                         raise (TypeError "recursive field out of range"))
                     rf)
                 rec_fields
         | _ -> raise (TypeError "recursor without inductive"))
  (* The checked-add entry point — the only way a Decl enters an Env and the
     only place derived (never export-trusted) records are built. Inductives are
     checked *after* insertion (Lean's addInductive): a failed check discards. *)
  let add_checked env n d =
    match d with
    | Decl.Inductive i ->
        let env1 = Env.add env n d in
        let d' = Decl.Inductive (derive_inductive env1 i) in
        check_decl env1 d';
        Env.add env1 n d'
    | Decl.Recursor _ ->
        let d' = derive_recursor env d in
        check_decl env d';
        Env.add env n d'
    | _ ->
        check_decl env d;
        Env.add env n d
  (* Mutual block (lean4export emits types+ctors+recs together): insert all,
     derive, then check — mutual ctor types mention their peers. *)
  let add_block env items =
    let env1 = List.fold_left (fun e (n, d) -> Env.add e n d) env items in
    let env2 =
      List.fold_left
        (fun e (n, d) ->
          match d with
          | Decl.Inductive i -> Env.add e n (Decl.Inductive (derive_inductive e i))
          | Decl.Recursor _ -> Env.add e n (derive_recursor e d)
          | _ -> e)
        env1 items
    in
    List.iter
      (fun (n, _) ->
        match Env.lookup env2 n with
        | Some d -> check_decl env2 d
        | None -> assert false)
      items;
    env2
end
