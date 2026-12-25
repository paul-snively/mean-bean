(* kernel.ml — the shared Lean 4 kernel: a de Bruijn-complete CIC core as a functor over a pure-Stdlib BACKEND (PLAN.md). Names are concrete strings;
   only kernel functions produce verified `Decl.t` values (mean wraps the env at the P4 layer); `view`'s `Other` hides backend nodes; parsers may hand
   raw levels — the Level module normalizes unconditionally. *)

module Name = struct type t = string let equal = String.equal let compare = String.compare
  (* PART-450 family G (other/names-same-spelling, official rc=0): the export name table distinguishes a
     SINGLE-component name carrying a literal dot (serialized as one str entry with the dot inside —
     Lean displays it «a.b») from the two-component chain `a` + `b`; leanchecker holds them as distinct
     constants (measured probe: re-declaring the same shape throws "Duplicate declaration: «a.b»", the
     two spellings coexist). bean's flat dotted-string name model stays injective by escaping literal
     '.' and '\\' inside each component at scan time, making Name.equal component-list equality. *)
  let esc s = List.fold_left (fun a c -> a ^ (if c = '.' || c = '\\' then "\\" else "") ^ String.make 1 c) "" (List.init (String.length s) (fun i -> s.[i]))
  let suffix s t = let ns = String.length s and nt = String.length t in
    ns >= nt && String.equal (String.sub s (ns - nt) nt) t end

(* Kernel rejections: top-level so drivers can catch them across instances *)
exception TypeError of string
(* a backend refuses to verify a literal operation: drivers map this to exit 2 *)
exception Declined of string

(* ---- raw level interface supplied by a backend ---- *)
module type LEVEL_OPS = sig type level type level_view =
    | LZero | LSucc of level | LMax of level * level | LParam of Name.t
    | LIMax of level * level
  val level_view : level -> level_view
  val mk_zero_level : unit -> level
  val mk_succ_level : level -> level
  val mk_max_level : level -> level -> level
  val mk_param_level : Name.t -> level
  val mk_imax_level : level -> level -> level
  val level_eq : level -> level -> bool
  val level_hash : level -> int end

(* Canonical level algebra: Max-trees of sorted, deduplicated atoms (Succ^k Zero or Succ^k Param p), single atoms collapsed. Smart constructors
   re-normalize, so structural `level_eq` = semantic level equality. *)
module Level (L : LEVEL_OPS) = struct type t = L.level let zero = L.mk_zero_level ()
  (* P-441m (PLAN 441): memoize the level algebra. Levels are immutable; norm/max/geq/
     succ are pure. Keys are (tag, hash) buckets validated by PHYSICAL (==) identity:
     false negatives recompute (no harm), false positives are impossible. Lean gets this
     for free via arena hash-consing of levels. *)
  let lv_tab1 = Hashtbl.create 4096
  let lv_sz = ref 0
  let memo1 tab tag a f =
    let hk = (tag, L.level_hash a) in
    let rec chk = function | [] -> let r = f () in
          if !lv_sz < 2_000_000 then (incr lv_sz;
            Hashtbl.replace tab hk ((a, r) :: (try Hashtbl.find tab hk with Not_found -> []))); r
      | (x, r) :: more -> if x == a then r else chk more in
    chk (try Hashtbl.find tab hk with Not_found -> [])
  let hash = L.level_hash
  let view = L.level_view
  (* BUILD constructors mirror the 4.38 smart constructors (src/kernel/level.cpp mk_max/mk_imax and
     the Lean-side mkLevelMaxCore/mkLevelIMaxCore used by substParams); DECISION procedures mirror
     src/Lean/Level.lean (port below). Construction absorption is only ever semantic — every verdict
     runs through the complete decision procedures. *)
  let rec eqv a b = match (L.level_view a, L.level_view b) with
    | LZero, LZero -> true | LParam p, LParam q -> Name.equal p q | LSucc x, LSucc y -> eqv x y
    | LMax (a1, b1), LMax (a2, b2) | LIMax (a1, b1), LIMax (a2, b2) -> eqv a1 a2 && eqv b1 b2 | _ -> false
  (* C++ is_not_zero: zero/param/mvar are NOT never-zero; succ is; max if either branch is; imax iff its rhs is *)
  let rec never_zero l = match L.level_view l with
    | LSucc _ -> true | LMax (a, b) -> never_zero a || never_zero b | LIMax (_, v) -> never_zero v | _ -> false
  let is_one l = match L.level_view l with
    | LSucc x -> (match L.level_view x with LZero -> true | _ -> false) | _ -> false
  (* P-1 purity: tail-recursive succ peel (parser unary chains can run 200k+) — ocamlopt compiles the
     tail call into a jump; same iterative behavior, no refs *)
  let peel_succ l = let rec go x k = match L.level_view x with LSucc y -> go y (k + 1) | _ -> (x, k) in go l 0
  (* P-1 purity: tail-recursive (k can be 200k+ on unary chains coming from parsers) — jump loop, no refs *)
  let succ_repeat x k = let rec go r i = if i <= 0 then r else go (L.mk_succ_level r) (i - 1) in go x k
  (* P3.2.0-G renovation leg (part 446): the 4.38 DECISION procedures for levels — a faithful port
     of src/Lean/Level.lean @ v4.38.0-rc1 (the 4.37 rewrite after Géran, "A Canonical Form for
     Universe Levels"): lean_level_geq u v = u==v || geq_go u.normalize v.normalize || Canonical
     .normalize v .le Canonical.normalize u; lean_level_is_equiv u v = u==v || normalize u ==
     normalize v || Canonical.normalize (normalize u) == Canonical.normalize (normalize v). The
     Canonical branch is where the imax absorption/distribution laws live. The kernel calls
     is_geq at the ctor-field level gate (inductive.cpp:468) and is_equivalent at Sort defeq
     (type_checker.cpp:815); the 4.36 geq_core this replaces could not prove them. *)
  let view_is_zero l = match L.level_view l with LZero -> true | _ -> false
  let get_offset l = snd (peel_succ l)
  let get_level_offset l = fst (peel_succ l)
  let ctor_to_nat l = match L.level_view l with
    | LZero -> 0 | LParam _ -> 1 | LSucc _ -> 3 | LMax _ -> 4 | LIMax _ -> 5
  (* normLt: Lean's total order for the normalize rebuild (Name.lt is lexicographic; bean names are
     already fully qualified strings, so Name.compare is the same order) *)
  let rec norm_lt_aux l1 k1 l2 k2 = match (L.level_view l1, L.level_view l2) with
    | (LSucc x, _) -> norm_lt_aux x (k1 + 1) l2 k2
    | (_, LSucc y) -> norm_lt_aux l1 k1 y (k2 + 1)
    | (LMax (a1, b1), LMax (a2, b2)) | (LIMax (a1, b1), LIMax (a2, b2)) -> if eqv l1 l2 then k1 < k2
        else if not (eqv a1 a2) then norm_lt_aux a1 0 a2 0 else norm_lt_aux b1 0 b2 0
    | (LParam p, LParam q) -> if Name.equal p q then k1 < k2 else Name.compare p q < 0
    | _ -> if eqv l1 l2 then k1 < k2 else ctor_to_nat l1 < ctor_to_nat l2
  let norm_lt a b = norm_lt_aux a 0 b 0
  (* isAlreadyNormalizedCheap: succ-peel is iterative (parser succ chains run 200k+) *)
  let norm_cheap l = match L.level_view (fst (peel_succ l)) with LZero | LParam _ -> true | _ -> false
  (* mkIMaxAux (normalize-side imax rules: imax u 0 = 0; imax 0 u = u; imax 1 u = u; imax u u = u) *)
  let imax_aux u v = match L.level_view v with | LZero -> zero | _ -> match L.level_view u with
    | LZero -> v | LSucc x -> (match L.level_view x with LZero -> v | _ -> if eqv u v then u else L.mk_imax_level u v)
        | _ -> if eqv u v then u else L.mk_imax_level u v
  (* accMax / mkMaxAux: offsets are pushed INSIDE the max segments; equal bases keep the max offset *)
  let acc_max result prev off =
    if view_is_zero result then succ_repeat prev off else L.mk_max_level result (succ_repeat prev off)
  let rec norm438 l = memo1 lv_tab1 4 l (fun () -> if norm_cheap l then l else
    let k = get_offset l in
    match L.level_view (get_level_offset l) with
    | LMax (a, b) ->
        (* flatten with a reversed accumulator: cons-only, linear in chain size
           (Lean's `a.toList ++ b.toList` rebuild is quadratic on deep left nestings) *)
        let rec collect x acc = match L.level_view x with | LMax (p, q) -> collect p (collect q acc)
          | _ -> let rec flat x acc = match L.level_view x with
                   | LMax (p, q) -> flat p (flat q acc) | _ -> x :: acc in flat (norm438 x) acc in
        let norm_cmp x y = if norm_lt x y then -1 else if norm_lt y x then 1 else 0 in
        let lvls = List.sort norm_cmp (collect a (collect b [])) in
        let rec skip xs i = match xs with
          | x :: rest -> if view_is_zero (get_level_offset x) then skip rest (i + 1) else (i, xs)
          | [] -> (i, xs) in
        let (first_ne, after) = skip lvls 0 in
        let max_expl = if first_ne = 0 then 0 else get_offset (List.nth lvls (first_ne - 1)) in
        let rec sub_aux xs = match xs with
          | x :: rest -> get_offset x >= max_expl || sub_aux rest | [] -> false in
        let subsumed = first_ne > 0 && sub_aux after in
        let (start, rest) =
          if subsumed then (Stdlib.(List.hd after), Stdlib.(List.tl after))
          else if first_ne = 0 then (Stdlib.(List.hd lvls), Stdlib.(List.tl lvls))
          else (List.nth lvls (first_ne - 1), after) in
        let rec max_aux rest prev prevK result = match rest with
          | x :: tl -> let curr = get_level_offset x and currK = get_offset x in
              if eqv curr prev then max_aux tl curr currK result
              else max_aux tl curr currK (acc_max result prev (k + prevK))
          | [] -> acc_max result prev (k + prevK) in
        max_aux rest (get_level_offset start) (get_offset start) zero
    | LIMax (l1, l2) -> if never_zero l2 then succ_repeat (norm438 (L.mk_max_level l1 l2)) k
        else succ_repeat (imax_aux (norm438 l1) (norm438 l2)) k
    | _ -> l)
  (* Canonical (Géran) sublevel map: paths (sorted name lists) to nodes C(const) + V(var,offset);
     Std.TreeMap roles are plain sorted assoc lists (paths and vars stay sorted by Name.compare). *)
  type vnode = { vn : Name.t; vk : int }
  type cnode = { cnst : int; cvars : vnode list }
  type cmap = (Name.t list * cnode) list
  let rec cmp_list a b = match (a, b) with | ([], []) -> 0 | ([], _) -> -1 | (_, []) -> 1
    | (x :: xs, y :: ys) -> let c = Name.compare x y in if c <> 0 then c else cmp_list xs ys
  let rec var_add v k xs = match xs with | [] -> [{ vn = v; vk = k }]
    | x :: rest -> let c = Name.compare v x.vn in
        if c < 0 then { vn = v; vk = k } :: xs
        else if c = 0 then { vn = v; vk = Stdlib.max k x.vk } :: rest
        else x :: var_add v k rest
  let rec map_alter p f m = match m with | [] -> (match f None with None -> [] | Some n -> [(p, n)])
    | (q, n) :: rest -> let c = cmp_list p q in
        if c = 0 then (match f (Some n) with None -> rest | Some n' -> (p, n') :: rest)
        else if c < 0 then (match f None with None -> m | Some n' -> (p, n') :: m)
        else (q, n) :: map_alter p f rest
  let add_const k p acc =
    if k = 0 || (k = 1 && p <> []) then acc (* C(0) is void; C(1) under a condition set is implied by any V *)
    else map_alter p (function None -> Some { cnst = k; cvars = [] }
      | Some n -> Some { n with cnst = Stdlib.max k n.cnst }) acc
  let add_var v k p acc = map_alter p (function None -> Some { cnst = 0; cvars = var_add v k [] }
    | Some n -> Some { n with cvars = var_add v k n.cvars }) acc
  let rec ordered_insert v p = match p with | [] -> Some [v]
    | b :: rest -> let c = Name.compare v b in
        if c < 0 then Some (v :: b :: rest) else if c = 0 then None
        else match ordered_insert v rest with Some q -> Some (b :: q) | None -> None
  (* normalizeAux *)
  let rec c_aux l p k acc = match L.level_view l with | LZero -> add_const k p acc
    | LSucc x -> c_aux x p (k + 1) acc | LMax (a, b) -> c_aux b p k (c_aux a p k acc)
    | LIMax (u, v) -> (match L.level_view v with
        | LZero -> add_const k p acc
        | LSucc w -> c_aux w p (k + 1) (c_aux u p k acc)
        | LMax (w1, w2) -> c_aux (L.mk_imax_level u w2) p k (c_aux (L.mk_imax_level u w1) p k acc)
        | LIMax (w1, w2) -> c_aux (L.mk_imax_level u w2) p k (c_aux (L.mk_imax_level w1 w2) p k acc)
        | LParam w -> (match ordered_insert w p with
            | Some p' -> c_aux u p' k (add_var w k p' (add_const k p acc))
            | None -> c_aux u p k (if k = 0 then acc else add_var w k p acc)))
    | LParam w -> (match ordered_insert w p with
        | Some p' -> add_var w k p' (add_const k p acc)
        | None -> if k = 0 then acc else add_var w k p acc)
  let node_empty n = n.cnst = 0 && n.cvars = []
  let max_off n = List.fold_left (fun m v -> Stdlib.max m v.vk) 0 n.cvars
  (* subsumeBy: C(E,L) dominated by C(F,K) (F⊆E, L≤K) or V(F,x,K) (F⊆E, L≤K+1); V by same var
     with ≥ offset; `same` (self/submap fold) lets a node's V discharge its own C but not its vars *)
  let rec subsume_vars xs ys = match (xs, ys) with | ([], _) -> [] | (_, []) -> xs
    | (x :: a, y :: b) -> let c = Name.compare x.vn y.vn in
        if c < 0 then x :: subsume_vars a (y :: b)
        else if c > 0 then subsume_vars (x :: a) b
        else if x.vk <= y.vk then subsume_vars a b else x :: subsume_vars a b
  let subsume_by same n1 n2 =
    let n1 = if n1.cnst = 0 || ((same || n1.cnst > n2.cnst) && (n2.cvars = [] || n1.cnst > max_off n2 + 1))
      then n1 else { n1 with cnst = 0 } in
    if same || n2.cvars = [] then n1 else { n1 with cvars = subsume_vars n1.cvars n2.cvars }
  let rec subset p q = match (p, q) with (* p ⊆ q over sorted paths *) | ([], _) -> true | (_, []) -> false
    | (x :: xs, y :: ys) -> let c = Name.compare x y in
        if c < 0 then false else if c = 0 then subset xs ys else subset p ys
  let minimize acc p1 n1 = List.fold_left
    (fun n (p2, n2) -> if subset p2 p1 then subsume_by (List.length p1 = List.length p2) n n2 else n) n1 acc
  let subsumption acc = List.fold_left (fun acc' (p1, n1) ->
    let n = minimize acc p1 n1 in
    map_alter p1 (fun _ -> if node_empty n then None else Some n) acc') acc acc
  let cv_tab : (int * int, (L.level * cmap) list) Hashtbl.t = Hashtbl.create 1024
  let c_normalize l = memo1 cv_tab 1 l (fun () -> subsumption (c_aux l [] 0 []))
  (* NormLevel.le (Theorem 39): l₁ ≤ l₂ iff every sublevel of l₁ is discharged by l₂'s entries *)
  let c_le m1 m2 = List.for_all (fun (p1, n1) ->
    let rec go cur m = match m with
      | [] -> false
      | (p2, n2) :: rest -> if subset p2 p1 then
          let n = subsume_by false cur n2 in if node_empty n then true else go n rest
        else go cur rest in
    go n1 m2) m1
  let c_eq m1 m2 = List.length m1 = List.length m2 &&
    List.for_all2 (fun (p1, n1) (p2, n2) -> cmp_list p1 p2 = 0 && n1.cnst = n2.cnst &&
      List.length n1.cvars = List.length n2.cvars &&
      List.for_all2 (fun x y -> Name.equal x.vn y.vn && x.vk = y.vk) n1.cvars n2.cvars) m1 m2
  (* geq.go on normalized levels (4.38; no re-normalizing inner calls) *)
  let rec geq_go u v = if eqv u v then true else
    let k () = match L.level_view v with
      | LIMax (v1, v2) -> geq_go u v1 && geq_go u v2
      | _ -> let v' = get_level_offset v in
          (eqv (get_level_offset u) v' || view_is_zero v') && get_offset u >= get_offset v in
    match (L.level_view u, L.level_view v) with
    | (_, LZero) -> true
    | (_, LMax (v1, v2)) -> geq_go u v1 && geq_go u v2
    | (LMax (u1, u2), _) -> geq_go u1 v || geq_go u2 v || k ()
    | (LIMax (_, u2), _) -> geq_go u2 v
    | (LSucc x, LSucc y) -> geq_go x y
    | _ -> k ()
  let lv_tab3 = Hashtbl.create 1024
  let lv_get3 hk = (try Hashtbl.find lv_tab3 hk with Not_found -> [])
  let geq l1 l2 =
    let hk = (L.level_hash l1 lxor L.level_hash l2) in
    let rec chk = function
      | [] -> let r = eqv l1 l2 || geq_go (norm438 l1) (norm438 l2)
          || c_le (c_normalize l2) (c_normalize l1) in
          if !lv_sz < 2_000_000 then (incr lv_sz; Hashtbl.replace lv_tab3 hk ((l1, l2, r) :: lv_get3 hk)); r
      | (x, y, r) :: more -> if x == l1 && y == l2 then r else chk more in
    chk (lv_get3 hk)
  let leq l1 l2 = geq l2 l1
  (* is_equivalent (lean_level_is_equiv): raw structural, else normalize==normalize, else Canonical==Canonical *)
  let eq a b = eqv a b || (let na = norm438 a in let nb = norm438 b in
    eqv na nb || c_eq (c_normalize na) (c_normalize nb))
  let succ l = L.mk_succ_level l
  let is_zero l = eq l zero let param = L.mk_param_level
  (* 4.38 smart max (level.cpp mk_max / mkLevelMaxCore): absorb only when semantically justified *)
  let rec is_explicit l = match L.level_view l with
    | LZero -> true | LSucc x -> (match L.level_view x with LParam _ -> false | _ -> is_explicit x) | _ -> false
  let max a b = if eqv a b then a
    else if view_is_zero a then b else if view_is_zero b then a
    else let subsumes u v = (is_explicit v && get_offset u >= get_offset v)
        || (match L.level_view u with LMax (u1, u2) -> eqv v u1 || eqv v u2 | _ -> false) in
      if subsumes a b then a else if subsumes b a then b
      else if eqv (get_level_offset a) (get_level_offset b) then if get_offset a >= get_offset b then a else b
      else L.mk_max_level a b
  (* 4.38 smart imax (level.cpp mk_imax / mkLevelIMaxCore) *)
  let imax a b = if never_zero b then max a b
    else if view_is_zero b then b (* imax u 0 = 0 *)
    else if view_is_zero a || is_one a then b (* imax 0 u = imax 1 u = u *)
    else if eqv a b then a else L.mk_imax_level a b
  let norm = norm438
  (* instantiation mirrors 4.38 substParams: updateMax!/updateIMax! re-run the smart rules *)
  let rec subst_param l p repl = match L.level_view l with
    | LParam q -> if Name.equal p q then repl else l
    | LSucc x -> L.mk_succ_level (subst_param x p repl)
    | LMax (a, b) -> max (subst_param a p repl) (subst_param b p repl)
    | LIMax (a, b) -> imax (subst_param a p repl) (subst_param b p repl)
    | _ -> l end

(* ---- backend signature ---- *)
module type BACKEND = sig include LEVEL_OPS type expr
  type opaque (* hidden backend nodes; bean/test backends never build them *)
  type view =
    | BVar of int | FVar of int * Name.t * expr
    | Sort of level | Const of Name.t * level list
    | App of expr * expr | Lam of Name.t * expr * expr
    | Pi of Name.t * expr * expr | Let of Name.t * expr * expr * expr
    (* Lean-faithful proj: structure name (proj_sname), field index, base *)
    | Proj of Name.t * int * expr | Other of opaque
  val view : expr -> view val mk_bvar : int -> expr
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
  (* cached flags: node_closed = no BVar node inside (skip bvar-targeted walks *)
  val node_closed : expr -> bool val node_has_fvar : expr -> bool
  (* scan-born-ness: the scanner stamps nodes it materializes from export data
     (nonnegative frag); kernel-built products keep -1 — the frame-level split between export-telescope ctx slots and synthetic descent binders *)
  val node_frag : expr -> int val set_scan_stamp : int -> unit
  (* hidden-node equality/typing (mean: Z.equal/Nat); kernel stays literal-blind *)
  val def_eq_other : opaque -> opaque -> bool
  (* reduct of `e.i` when e is a hidden literal node (Lean 4.38 reduce_proj_core :415-422 +
     expr.cpp string_lit_bytes/byte_array_lit_data): sname+idx keyed, None = no reduct *)
  val other_type : opaque -> expr option val proj_of_other : Name.t -> int -> opaque -> expr option
  (* transparency hook: whnf unfolds a hidden node when the backend can show it kernel-visibly. None = stuck (Lean whnf: `case Lit: return e`) *)
  val expand_other : opaque -> expr option
  (* Lean's literal machinery (type_checker.cpp reduce_nat / is_def_eq_offset, inductive.h nat_lit_to_constructor): the kernel supplies the POSITION
     (fold before delta in whnf; offset rule in defeq; literal-to-ctor at iota), the backend supplies the MEANING.
     Backends never abstain (ruling 2026-12-12a): nat_fold either computes (N_val) or the name is not a
     literal fold (N_not_lit -> ordinary delta); an unbounded computation grinds into a resource failure. *)
  type nat_out = N_val of expr | N_not_lit
  val nat_arity : Name.t -> int option
  val nat_fold : Name.t -> expr list -> nat_out
  type offset = O_zero | O_pred of expr | O_none
  val offset : view -> expr list -> offset
  (* `Direct: peel WITHOUT re-whnf (re-whnf would refold `Nat.succ (lit c-1)`
     back into a literal); `Whnf: re-whnf, Lean's string_lit_to_constructor *)
  val ctor_form : opaque -> [ `Direct of expr | `Whnf of expr ] option
  (* Lean whnfCore string fold: literal fold ahead of delta (inverse of the ctor_form expansion try_iota uses); deviations must come back None. *)
  val str_oflist : Name.t -> bool
  val str_fold : Name.t -> expr list -> expr option
  (* literal smart constructors for the scanners: decimal string / raw string *)
  val mk_nat_lit : string -> expr option
  val mk_str_lit : string -> expr option val mk_ba_lit : string -> expr option
  (* decode for translation/triage only (differential suite, tests/ scratch harnesses); the kernel itself never calls this *)
  val other_show : opaque -> [ `Nat of string | `Str of string ] option
end
module Make (B : BACKEND) = struct module Level = Level (B) type name = Name.t
  (* Locally nameless fresh supply; one Make instance per domain (see PLAN.md). *)
  let fresh_ctr = ref 0
  let set_fresh_base b = fresh_ctr := b
  let fresh_id () = incr fresh_ctr; !fresh_ctr
  let mk_fvar id name ty = B.mk_fvar id name ty
  (* P-lctx (PLAN 441): a defeq-opened FVar carries its creation-site ambient depth as a home
     tag in the binder name ("e@N"). A FVar's embedded type is a satellite of the host position:
     when the substitution machinery sinks or lifts the host, the tag and the embedded type move
     with it; an infer consumption re-reads the type at the current ctx depth and raises it by
     (len ctx - home). Untagged FVars (scan/positivity/recursor motives) keep legacy behavior. *)
  let fvar_home (nm : Name.t) : int option =
    if String.length nm > 2 && nm.[0] = 'e' && nm.[1] = '@'
    then (try Some (int_of_string (String.sub nm 2 (String.length nm - 2))) with _ -> None) else None
  let tag_home nm h = if fvar_home nm = None then nm else "e@" ^ string_of_int h

  (* `same` is cap-safe structural equality on an explicit stack; hidden Other nodes compare by literal semantics. *)
  let rec same_pair st = match st with
    | [] -> true | (x, y) :: tl -> if x == y then same_pair tl
        else if B.expr_hash x <> B.expr_hash y then false
        else match (B.view x, B.view y) with
          | B.BVar i, B.BVar j -> i = j && same_pair tl | B.FVar (i, _, _), B.FVar (j, _, _) -> i = j && same_pair tl
          | B.Sort l1, B.Sort l2 -> B.level_eq l1 l2 && same_pair tl
          | B.Const (n1, l1), B.Const (n2, l2) -> Name.equal n1 n2 && List.equal B.level_eq l1 l2 && same_pair tl
          | B.App (f1, a1), B.App (f2, a2) -> same_pair ((f1, f2) :: (a1, a2) :: tl)
          | B.Lam (_, d1, b1), B.Lam (_, d2, b2) -> same_pair ((d1, d2) :: (b1, b2) :: tl)
          | B.Pi (_, d1, c1), B.Pi (_, d2, c2) -> same_pair ((d1, d2) :: (c1, c2) :: tl)
          | B.Let (_, t1, v1, b1), B.Let (_, t2, v2, b2) -> same_pair ((t1, t2) :: (v1, v2) :: (b1, b2) :: tl)
          | B.Proj (s1, i1, e1), B.Proj (s2, i2, e2) -> Name.equal s1 s2 && i1 = i2 && same_pair ((e1, e2) :: tl)
          | B.Other o1, B.Other o2 -> B.def_eq_other o1 o2 && same_pair tl | _ -> false
  let same a b = same_pair [ (a, b) ]
  (* Ambient local context — the Lean m_lctx analog: infer arms set it before whnf/is_def_eq touch open terms (112 eta, init-prelude Eq.rec under
     binders). Closed callers keep it empty. *)
  let ambient_ctx = ref ([] : B.expr list)
  (* Lean whnfCore vs whnf: defeq normalizes with delta-free whnf_core and unfolds only at stuck pairs (lazy_delta); delta_on selects the mode. *)
  let delta_on = ref true
  let with_delta b k = let s = !delta_on in delta_on := b; Fun.protect ~finally:(fun () -> delta_on := s) k
  let in_ctx ctx k = let save = !ambient_ctx in ambient_ctx := ctx; Fun.protect ~finally:(fun () -> ambient_ctx := save) k
  let memo_gen = ref 0
  (* Memo verdicts are (env-generation, ambient-ctx, terms) facts: loose BVars
     resolve only through the ctx, FVar ids are globally fresh (id identity IS
     binder identity), and Env.add is the only env mutation. Keys carry a ctx
     content hash and validate structurally — rebuilt cons cells are logically
     equal far more often than physically; retained lists keep cells alive, but correctness never relies on addresses. *)
  (* P-3 purity: fold_left preserves the exact lxor-chain arithmetic order over ctx *)
  let ctx_hash ctx = (List.fold_left (fun h e -> (h * 1000003) lxor B.expr_hash e) 0 ctx) land max_int
  let rec ctx_equal x y = match x, y with
    | [], [] -> true | (a::xs), (b::ys) -> same a b && ctx_equal xs ys | _ -> false
  module WK = struct type t = int * int * B.expr list * B.expr
    let equal (g, cx, x, a) (h, cy, y, b) = g = h && cx = cy && (x == y || ctx_equal x y) && same a b
    let hash (g, cx, _, e) = ((g * 1000003) lxor (cx * 49157) lxor B.expr_hash e) land max_int end
  (* Lean m_success/m_failure: pair verdicts from COMPLETE runs only, both signs (a spec-congruence failure is never a verdict); a verdict is a
     function of (env-gen, ctx, terms), so it is cached under that key. *)
  module DK = struct type t = int * int * int * int * B.expr list * B.expr * B.expr
    let equal (g, i, j, cx, x, a, b) (h, k, l, cy, y, c, d) =
      g = h && i = k && j = l && cx = cy && (x == y || ctx_equal x y) && same a c && same b d
    let hash (g, i, j, cx, _, _, _) = ((g * 1000003) lxor (i * 49157) lxor (j * 7919) lxor cx) land max_int end module PM = Map.Make (Int)
  let wmap = ref PM.empty and cmap = ref PM.empty and dmap = ref PM.empty and fmap = ref PM.empty and ulmap = ref PM.empty and ulmap_n = ref 0
  let wmap_n = ref 0 and cmap_n = ref 0 and dmap_n = ref 0 and fmap_n = ref 0
  let peel_n = ref 0
  let infer_p = ref PM.empty and infer_n = ref 0
  (* P9g C3: stuck-ness memo (PLAN part 435) - the KEY is the fact: on a hit whnf(e)=e,
     so the answer is the CURRENT input, never a stored instance (bean ids are physical;
     returning a structurally-equal old instance breaks whnf-idempotence - the C2 defect).
     Capture only App-headed trivial results (spine stuck), same key shape as wmap *)
  let smap = ref PM.empty and smap_n = ref 0
  (* caches, not truth: full-clear on overflow bounds the live set (costs recompute) *)
  let memo_cap = 300_000 (* EXPERIMENT PLAN441 *)
  (* P-8 (2026-12-12, PLAN parts 310-323): the eviction cliff is real (the 3k window evicts
     per-case working sets: the 20k fuzz campaign UNFINISHED at landed physics after 2.5 h, vs
     12.91 s / 1,003,068 kB completing 10/10 at this shape) — but the cap must be TABLE-GRANULAR.
     The global 1M raise pushed local/bad/perf/loop-unfolded-once-bad from 18.71 s to 21.64 s here
     and past the 30 s lane on CI hardware (~1.6x slower), turning a pinned `reject` into a
     `timeout`: CI red twice (run 48939693610 attempts 1-2). Measured loop rows (lane envelope,
     quiet core 1): landed-3k 18.71, whnf-only 16.61, infer-only 15.49, defeq-only 27.10; 20k
     campaign: whnf-only COMPLETES, infer-only and defeq-only do not. So only the whnf memos get
     the campaign-sized window (call sites below), everything else stays 3_000. V4a (unbounded
     Hashtbl) stays banked: same verdicts, faster campaign, but good-fixture margins breach
     (fueled +60 % vs the same-session control) — rejected by the decision rule, part 319. *)
  (* P-4a1 PARTIAL (2026-12-10 perf differential): ONE entry per hash slot — the functional dual of
     Hashtbl.replace (no duplicate keys, no bucket scans). A collision loses a cached hit, never an
     answer: hits are validated by `equal`. The hot per-run machine tables (Tbl/Memo/Intern) stay
     Hashtbl — the memo layer keeps the pure-Map shape (naive full Map port measured ~2x wall on the
     whnf hot loop — P-4c design work). *)
  let pm_add tbl cnt cap h k v =
    if !cnt > cap then (cnt := 0; tbl := PM.empty);
    incr cnt;
    tbl := PM.add h (k, v) !tbl
  let pm_find tbl h equal k = match PM.find h !tbl with
    | (k', v) -> if equal k k' then v else raise Not_found
  (* Ruling 2026-12-12a (PLAN 347): the depth cap is RETIRED — a built-in constant must not turn a
     file into Declined. rec_depth remains as diagnostics only; real stack exhaustion propagates as
     Stack_overflow, which the drivers report as exit 3 (resource class, never a verdict). *)
  let rec_depth = ref 0
  let enter () = incr rec_depth
  (* P-Q (PLAN 441): closed terms whnf ctx-independently (zeta fires only through BVars;
     FVar ids are global). Keying their whnf at ctx 0 makes descent under growing binders
     hit the same entry — Lean achieves this structurally via absolute local_ctx. *)
  let memo_whnf f e = let closed = B.node_closed e in
    let cx = if closed then 0 else ctx_hash !ambient_ctx in
    let k = if closed then (!memo_gen, 0, [], e) else (!memo_gen, cx, !ambient_ctx, e) in
    match pm_find wmap (WK.hash k) WK.equal k with r -> r
    (* X2: alias write-through DROPPED. In the Hashtbl era it was harmless (buckets hold both);
       in a single-slot map every alias competes for a genuine lookup's slot — eviction churn
       measured at 2x insert volume / +166% alloc on grind. Without the alias, whnf(whnf e)
       recomputes cheaply (peel memo covers the spine). Caches are never truth. *)
    | exception Not_found -> (match pm_find smap (WK.hash k) WK.equal k with _ -> e | exception Not_found -> let r = f e in if r == e then (pm_add smap smap_n 2_000_000 (WK.hash k) k e; r) else (pm_add wmap wmap_n 2_000_000 (WK.hash k) k r; r)) (* P-441t + P-441c: ALL trivial whnf results memoized (Lean caches normal forms); window raised for the init-scale numeral churn (profile K: caps reset mid-declaration) *)
  (* whnf_core memo is a separate table: delta-off results never mix with delta-on *)
  let memo_whnf_core f e = let closed = B.node_closed e in
    let cx = if closed then 0 else ctx_hash !ambient_ctx in
    let k = if closed then (!memo_gen, 0, [], e) else (!memo_gen, cx, !ambient_ctx, e) in
    match pm_find cmap (WK.hash k) WK.equal k with r -> r
    | exception Not_found -> begin
      match pm_find smap (WK.hash k) WK.equal k with
      | _ -> e
      | exception Not_found ->
          let r = f e in pm_add cmap cmap_n 2_000_000 (WK.hash k) k r; r
    end (* P-441t: core consults smap (delta-on trivial implies delta-off trivial) and stores ALL results *)
  let ord_pair a b = let ha = B.expr_hash a and hb = B.expr_hash b in
    if ha <= hb then (ha, hb, a, b) else (hb, ha, b, a) let dq_key a b = let (i, j, ka, kb) = ord_pair a b in
    if B.node_closed ka && B.node_closed kb then (!memo_gen, i, j, 0, [], ka, kb)
    else (!memo_gen, i, j, ctx_hash !ambient_ctx, !ambient_ctx, ka, kb)
  let memo_def_eq f a b =
    let k = dq_key a b in match pm_find dmap (DK.hash k) DK.equal k with r -> r
    | exception Not_found -> let r = f a b in if r then pm_add dmap dmap_n memo_cap (DK.hash k) k r; r (* Lean m_success only *)
  (* Lean m_failure (type_checker.cpp): a failed args-first attempt for this exact
     stuck pair is never retried. ATTEMPT memo only — it never answers a defeq query *)
  let failed_before a b = let k = dq_key a b in
    (try ignore (pm_find fmap (DK.hash k) DK.equal k); true with Not_found -> false)
  let cache_failure a b = let k = dq_key a b in pm_add fmap fmap_n memo_cap (DK.hash k) k ()
  (* Lean m_unit_like (type_checker.h:43-45: is_unit_like memoizes BOTH signs). The unit-like test recurses
     through shared field subterms and Lean re-answers it after every failing is_def_eq, so an unmemoized
     port re-walks the same types exponentially (measured: one unit-like query = 12,582,911 core walks,
     37.7M whnf steps, 17 s, where the pinned official decides the fixture in <1 s). Key shape is WK's:
     (env-gen, ambient ctx, term) — Env.add is the only env mutation and it bumps the generation. *)
  let memo_unit_like f t = let k = if B.node_closed t then (!memo_gen, 0, [], t) else (!memo_gen, ctx_hash !ambient_ctx, !ambient_ctx, t) in match pm_find ulmap (WK.hash k) WK.equal k with r -> r | exception Not_found -> let r = f t in pm_add ulmap ulmap_n memo_cap (WK.hash k) k r; r

  (* ---- declarations & environment ---- *)
  module Decl = struct type ctor = { ctor_name : name; ctor_type : B.expr; n_fields : int }
    (* Derived fields (never export-trusted): is_prop, subsingleton (Prop elimination), is_k_target (K privileges), is_rec (recursive field
       occurs — blocks structure-eta, Lean is_structure_like). `ty` is the inductive's own type, cross-checked by check_decl. *)
    type ind = { ty : B.expr; levels : name list; n_params : int; n_indices : int
      ; ctors : ctor array; is_prop : bool; is_k_target : bool
      ; subsingleton : bool; is_rec : bool
      (* lean4#16595 (export 3.2.0): `flags = Some (isImpredicative, isK, hasProjections, hasEta,
         hasLargeElim)` when the export declares them; `None` for 3.1.0 exports, where every special-case
         property stays DERIVED. When declared, `derive_inductive` validates each flag against Lean's
         admissibility rules and the working fields below (imp, large_elim, is_k_target, has_projs,
         has_eta) carry the DECLARED value — the Arena's contract is "a checker checks that they are
         allowed, and must not recompute them". *)
      ; imp : bool; large_elim : bool; has_projs : bool; has_eta : bool
      ; flags : (bool * bool * bool * bool * bool) option }
    type rec_ = { levels : name list; ty : B.expr; ind : name; n_params : int
      ; rec_fields : int list array
      (* flat (Lean-flattened) shape: n_motives motives and the exported computation rules (major ctor, ctor field count, closed RHS) *)
      ; n_motives : int; n_minors : int; n_indices : int; flat_rules : (name * int * B.expr) array }
    type t =
      | Axiom of { levels : name list; ty : B.expr }
      (* primitive quotient constants (Quot/Quot.mk/Quot.lift/Quot.ind) from `quot` export records: type re-checked, no body; their iota is
         re-derived kernel-side exactly like Lean's hardcoded quot.h rules *)
      | Quot of { levels : name list; ty : B.expr } | Definition of { levels : name list; ty : B.expr; body : B.expr }
      (* opaque-hinted defs: value re-checked, defeq-transparent (export semantics, corpus-pinned); theorem bodies re-checked, never trusted *)
      | Opaque of { levels : name list; ty : B.expr; body : B.expr }
      | Theorem of { levels : name list; ty : B.expr; body : B.expr } | Inductive of ind
      (* ind: the ctor's inductive (Lean stores it; Proj checks name against it) *)
      | Constructor of { levels : name list; ind : name; ty : B.expr; n_fields : int }
      (* rec_fields.(j): structurally-recursive ctor-j fields, aligned with Inductive.ctors; derived here, consulted by iota *)
      | Recursor of rec_
  end module Env = struct module M = Map.Make (Name) type t = Decl.t M.t let empty = M.empty
    let add env n d = incr memo_gen; M.add n d env
    let lookup env n = M.find_opt n env
  end

  (* ---- spines (tail-recursive; chasing-tail.md item 1) ---- *)
  let mk_apps f args = List.fold_left B.mk_app f args

  (* ---- unified tail-recursive tree walker (chasing-tail.md item 2): one instruction/value-stack traversal, no recursion on term size ---- *)
  module Subst = struct
    (* one visitor shape for every traversal: each leaf is offered its view and
       the binder depth crossed; `Keep descends, `Repl substitutes. Polymorphic variant result — no per-operation visitor records *)
    type res = [ `Keep | `Repl of B.expr ]
    (* per-call memo physically keyed on (node, binder depth): corpus terms are sharing DAGs; memo keeps descent linear and the OUTPUT a DAG *)
    module Tbl = Hashtbl.Make (struct type t = B.expr * int
      let equal (e1, d1) (e2, d2) = e1 == e2 && d1 = d2
      let hash (e, d) = ((Obj.magic (Obj.repr e) : int) lsr 3) lxor (d * 0x5bd1e995) end) type instr =
      | Visit of B.expr * int | VisitR of B.expr * int | KStore of B.expr * int
      | BApp | BLam of name | BPi of name | BLet of name | BProj of name * int | BFVar of int * name
    let transform ?(skip_closed = false) ?(fvar_shift = 0) (f : B.view * int -> res) body =
      let memo = Tbl.create 32 in let rec step instrs vals = match instrs with
        | [] -> (match vals with [ r ] -> r | _ -> assert false) | Visit (e, d) :: is -> begin match B.view e with
            | (B.BVar _ | B.Sort _ | B.Const _ | B.Other _) as leaf -> begin
                match f (leaf, d) with `Repl r -> step is (r :: vals) | `Keep -> step is (e :: vals) end
            | B.FVar (i, nm, ty) as leaf -> begin
                match f (leaf, d) with
                | `Repl r -> step is (r :: vals)
                | `Keep when fvar_shift = 0 || fvar_home nm = None || B.node_closed ty -> step is (e :: vals)
                | `Keep -> let h = Option.value (fvar_home nm) ~default:0 in
                    step (Visit (ty, d) :: BFVar (i, tag_home nm (h + fvar_shift)) :: is) vals end
            | (B.App _ | B.Lam _ | B.Pi _ | B.Let _ | B.Proj _) -> begin
                if skip_closed && B.node_closed e then step is (e :: vals)
                else match Tbl.find_opt memo (e, d) with
                  | Some r -> step is (r :: vals) | None -> step (VisitR (e, d) :: KStore (e, d) :: is) vals
              end end | VisitR (e, d) :: is -> begin match B.view e with
            | B.App (f, a) -> step (Visit (f, d) :: Visit (a, d) :: BApp :: is) vals
            | B.Lam (n, ty, bd) -> step (Visit (ty, d) :: Visit (bd, d + 1) :: BLam n :: is) vals
            | B.Pi (n, dom, cod) -> step (Visit (dom, d) :: Visit (cod, d + 1) :: BPi n :: is) vals
            | B.Let (n, ty, val_, bd) -> step (Visit (ty, d) :: Visit (val_, d) :: Visit (bd, d + 1) :: BLet n :: is) vals
            | B.Proj (n, i, e') -> step (Visit (e', d) :: BProj (n, i) :: is) vals | _ -> assert false
          end | KStore (e, d) :: is -> begin match vals with
            | r :: vs -> Tbl.add memo (e, d) r; step is (r :: vs) | _ -> assert false
          end | BApp :: is -> (match vals with a :: f :: vs -> step is (B.mk_app f a :: vs) | _ -> assert false)
        | BLam n :: is -> (match vals with bd :: ty :: vs -> step is (B.mk_lam n ty bd :: vs) | _ -> assert false)
        | BPi n :: is -> (match vals with cod :: dom :: vs -> step is (B.mk_pi n dom cod :: vs) | _ -> assert false)
        | BLet n :: is -> (match vals with bd :: val_ :: ty :: vs -> step is (B.mk_let n ty val_ bd :: vs) | _ -> assert false)
        | BProj (n, i) :: is -> (match vals with e' :: vs -> step is (B.mk_proj n i e' :: vs) | _ -> assert false)
        | BFVar (i, nm) :: is -> (match vals with ty :: vs -> step is (B.mk_fvar i nm ty :: vs) | _ -> assert false) in
      step [ Visit (body, 0) ] [] end
  (* beta/zeta opening (Lean's generalized termSubstTop): BVar k at binder-depth
     d substitutes the outer term shifted by d; removing the binder RE-ANCHORS
     outer refs (k > d → k-1). shift_bvars lifts FREE indices only: k >= d are outer refs; internal ones (k < d) never move (defEqLambda fixture). *)
  let shift_bvars e n = if n = 0 then e else Subst.transform ~skip_closed:true ~fvar_shift:n
      (function (B.BVar k, d) when k >= d -> `Repl (B.mk_bvar (k + n)) | _ -> `Keep) e
  let subst_bvar0 body replacement = Subst.transform ~skip_closed:true ~fvar_shift:(-1) (function
        | (B.BVar k, d) -> if k = d then `Repl (shift_bvars replacement d)
            else if k > d then `Repl (B.mk_bvar (k - 1)) else `Keep | _ -> `Keep) body
  (* The PLAN-418 "C2 world-alignment" pre-lift heuristic (shift replacement by 2 in hybrid
     frames n<=8) was MEASURED OUT (PLAN 441): with the P3.2.0-A consumers shipped, plain
     subst_bvar0 keeps all 233 pinned fixtures green AND fixes the 4.38 export class bean
     previously false-rejected (Array.foldlM_toList.aux._unary — the heuristic minted the
     misaligned BVars that produced its bogus `proj PSigma on Sort` failure). Deleted. *)
  let is_zeta e = match B.view e with
    | B.App (f, _) -> (match B.view f with
        | B.App (g, _) -> (match B.view g with B.Const ("#zeta", _) -> true | _ -> false)
        | _ -> false) | _ -> false

  (* close the outermost binder: FVar id occurrences (at depth d) -> BVar d *)
  let abstract_fvar body id =
    Subst.transform (function (B.FVar (i, _, _), d) when i = id -> `Repl (B.mk_bvar d) | _ -> `Keep) body
  let subst_level_param body p repl = let sp l = Level.subst_param l p repl in Subst.transform (function
        | (B.Sort l, _) -> `Repl (B.mk_sort (sp l)) | (B.Const (n, ls), _) -> `Repl (B.mk_const n (List.map sp ls))
        | _ -> `Keep) body
  let has_fvar e = B.node_has_fvar e
  (* Lean has_loose_bvars: a BVar occurrence beyond the binder depth crossed *)
  let has_loose_bvars e = try ignore (Subst.transform ~skip_closed:true
      (function (B.BVar k, d) when k >= d -> raise Exit | _ -> `Keep) e); false
    with Exit -> true

  (* ---- helpers shared by reduction and inference ---- *)

  (* Simultaneous instantiation in ONE traversal: sequential per-param substitution re-substitutes params freshly introduced from the call site
     (079: rec lparams [u_1,u,v] := [param u,0,0] — the u must survive). *)
  let instantiate_levels e ps ls = if List.length ps <> List.length ls then None
    else let bind = List.combine ps ls in let rec go l = match B.level_view l with
        | B.LParam p -> (match List.assoc p bind with q -> q | exception Not_found -> l)
        | B.LSucc x -> Level.succ (go x) | B.LMax (a, b) -> Level.max (go a) (go b)
        | B.LIMax (a, b) -> Level.imax (go a) (go b) | B.LZero -> l in Some (Subst.transform (function
             | (B.Sort l, _) -> `Repl (B.mk_sort (go l))
             | (B.Const (n, ls), _) -> `Repl (B.mk_const n (List.map go ls)) | _ -> `Keep) e)
  let level_eq l1 l2 = Level.eq l1 l2 (* type_checker.cpp:815 — is_def_eq(level) IS is_equivalent *)

  (* ---- whnf machine ---- (head, elim-stack): App/Proj peel iteratively; beta/zeta/delta/iota continue the same loop. Recursor iota is the only
     recursive call, bounded by nested recursor-majors, not term size. *)
  type elim = SArg of B.expr | SProj of name * int
  let peel_p = ref PM.empty
  (* peel is a pure function of the immutable node; interning makes spine nodes physical, so the memo hits on every re-peel of the same spine
     (the defeq loop peels shared spines millions of times) *)
  (* X1: validation stays PHYSICAL (landed PeelH semantics — immutable cells make `==` sound:
     same address implies same content), the KEY is the content hash (pure, no magic). Hits can
     only be fewer than `same`-validation would give; answers identical. The deep `same` per
     lookup was measured as a suspect in the grind-family tax. *)
  (* P-441d: peel memo validates `a == b || same a b` like WK.equal — init-scale numeral spines are
     re-interned physical-new after backend arena resets (profile K); a purely physical check turned
     every such re-encounter into a miss+recompute (peel_ent 19.8M/100s at the stall). *)
  let peel e = let hh = B.expr_hash e in match pm_find peel_p hh (fun a b -> a == b || same a b) e with r -> r
    | exception Not_found -> let rec go e acc = match B.view e with
          | B.App (f, a) -> go f (SArg a :: acc) | B.Proj (n, i, b) -> go b (SProj (n, i) :: acc)
          | _ -> (e, acc) in let r = go e [] in pm_add peel_p peel_n 6_000_000 hh e r; r (* P-441c: 2M window reset mid-declaration on the init stall (profile K) *) let rebuild head elims = List.fold_left (fun h k ->
        match k with SArg a -> B.mk_app h a | SProj (n, i) -> B.mk_proj n i h) head elims
  (* candidate D2: stuck-with-no-foreign-elims returns the source expr (no re-interning) *)
  let stuck src carried head elims = if carried = [] then src else rebuild head elims
  (* take k leading SArg eliminations; None if the shape does not match *)
  let take_args k elims = let rec go k acc es = if k = 0 then Some (List.rev acc, es) else match es with
        | SArg a :: rest -> go (k - 1) (a :: acc) rest | _ -> None in go k [] elims
  (* (c a1..an).{sname,i} ~> args[n_params + i] — Lean reduce_proj_core: ctor args include params, the index counts fields, ctor must belong to sn *)
  let iota_ctor env ctor_name elims = let rec lead es acc =
      match es with SArg a :: rest -> lead rest (a :: acc) | _ -> (List.rev acc, es) in let args, tl = lead elims [] in
    match tl with SProj (sn, i) :: rest -> begin
        match (Env.lookup env sn, Env.lookup env ctor_name) with
        | ( Some (Decl.Inductive { n_params; flags; has_projs; _ }) , Some (Decl.Constructor { ind; _ }) )
            when Name.equal ind sn && (match flags with Some _ -> has_projs | None -> true) ->
            if n_params + i < List.length args then Some (List.nth args (n_params + i), rest) else None
        | _ -> None end | _ -> None
  let first_n n xs = List.filteri (fun i _ -> i < n) xs
  let drop_n n xs = List.filteri (fun i _ -> i >= n) xs
  let all_args es = List.for_all (fun k -> match k with SArg _ -> true | _ -> false) es
  let unarg k = match k with SArg a -> a | SProj _ -> assert false
  (* The whnf machine and bidirectional inference are mutually recursive exactly
     as in Lean (inductive_reduce_rec infers the major's type; infer whnf's
     types), so they form ONE recursive group; non-function items come first. *)
  exception NotDefEq
  type infer_instr =
    | V of B.expr * B.expr list | KFun of B.expr * B.expr list | KArg of B.expr * B.expr * B.expr * B.expr list
    | KLam1 of name * B.expr * B.expr * B.expr list
    | KLam2 of name * B.expr | KPi0 of name * B.expr * B.expr * B.expr list
    | KPi1 of Level.t * B.expr list | KLet1 of B.expr * B.expr * B.expr * B.expr list
    | KLet2 of B.expr * B.expr * B.expr * B.expr list | KLet3 of B.expr
    | KProj of name * int * B.expr * B.expr list | KStore of B.expr * B.expr list
    | VRaw of B.view * B.expr list (* only compound views are ever wrapped *)
  (* Local context: innermost-first, entries are binder domains as written at
     their home depth — entry k sits k+1 binders above the use site, so lookups
     shift by k+1 (dependent domains make the shift observable in practice). *)
  (* Lean whnf_fvar zeta-expansion: infer_let binds lets as local DEFS with their value; bean encodes a let's ctx entry as a hidden `#zeta ty value`
     marker — ctx_bvar serves the declared type, loop zeta-expands the value. *)
  let zeta_marker ty v = B.mk_app (B.mk_app (B.mk_const "#zeta" []) ty) v
  let as_zeta e = match B.view e with
    | B.App (f, v) -> (match B.view f with
        | B.App (g, ty) -> (match B.view g with B.Const ("#zeta", []) -> Some (ty, v) | _ -> None)
        | _ -> None) | _ -> None
  let zeta_bvar ctx k = if k >= List.length ctx then None
    else match as_zeta (shift_bvars (List.nth ctx k) (k + 1)) with
    | Some (_, v) -> Some v | None -> None
  let ctx_bvar ctx k =
    if k < 0 || k >= List.length ctx then raise (TypeError "unbound de Bruijn index")
    else let e = shift_bvars (List.nth ctx k) (k + 1) in match as_zeta e with Some (ty, _) -> ty | None -> e
  (* Per-call sharing memo, physically keyed: perf fixtures are doubling DAGs (inferring the tree is 2^depth, the DAG linear); interning binder cons
     cells makes physically equal contexts real (expr, ctx) memo hits. *)
  module PtrKey = struct type t = B.expr * B.expr list
    let equal (e1, c1) (e2, c2) = e1 == e2 && c1 == c2
    let hash (e, c) = ((Obj.magic (Obj.repr e) : int) lsr 3) lxor ((Obj.magic (Obj.repr c) : int) lsr 6) end
  module Memo = Hashtbl.Make (PtrKey) module Intern = Hashtbl.Make (PtrKey)
  (* Purity contract (PURE_CONTRACT.md): addresses are HASHED here (Obj.magic, hash-only, never a
     comparison); every hit is validated physically (==), so a stale bucket cannot return a value.
     The design assumes non-compacting GC: gc_compact is recorded in every diag row (measured 0);
     compactions > 0 re-opens this design. *)
  (* Lean's inferType cache; content ctx keys (alpha-opening rebuilds cells). *)
  (* X1: term arm validation restored to the landed InferH semantics (`a == b` physical) —
     subset of hits, identical answers; the deep `same` per infer-memo lookup was a grind suspect. *)
  (* P-441d: term slot validates structurally (a == b || same a b), same rationale as peel keys *)
  let infer_ck_eq (g, p, cx, x, a) (h, q, cy, y, b) = g = h && p = q && cx = cy && (x == y || ctx_equal x y) && (a == b || same a b)
  let infer_ck_hash (g, p, cx, _, e) =
    ((g * 1000003) lxor (cx * 49157) lxor (if p then 7919 else 104729) lxor B.expr_hash e) land max_int
  (* Open proof-irrelevance frames, content-keyed. A pair whose TYPE comparison re-enters the same PI frame (relative-BVar re-relativization
     can close such a loop where Lean's absolute FVars cannot) gets "not via PI" and falls to the structural arms — PI is an oracle-only shortcut, so
     skipping it never changes an accepted verdict, only a solved-by-PI one that would otherwise diverge. *)
  (* Open PI frames: a type comparison that re-enters its own frame (possible with relative BVars, not with Lean's absolute FVars) is "not via PI". *)
  let pi_open = ref ([] : (B.expr * B.expr * B.expr list) list) let pi_member l r cx = List.exists (fun (a, b, y) ->
      a == l && b == r && (y == cx || ctx_equal y cx)) !pi_open
  (* Lean inductive_reduce_rec: `rec ps motive minors ix major` reduces to minor_j fields (rec ps motive minors ix_j (field_j xs))… — K-targets first
     collapse a stuck major to the nullary ctor, structures eta-expand. *)
  let rec whnf' env e =
    let head, elims = peel e in loop env e [] head elims
  and iota_rec env name levels ind _n_params rec_fields elims =
    match Env.lookup env ind with
    | Some (Decl.Inductive { n_params = np; n_indices = ni; ctors; is_k_target; flags; large_elim; _ }) -> begin
        (* Lean 4.38 inductive_reduce_rec (inductive.h): iota fires only for has_large_elim recursors —
           recursors of non-large-elim inductives are STUCK (mk_rec_rules stores rules only for them).
           3.1.0 exports (flags None) keep 4.36's unconditional iota — PLAN 441. *)
        if flags <> None && not large_elim then None else begin
        let nc = Array.length ctors in match take_args (np + 1 + nc + ni) elims with
        | Some (front, SArg major0 :: rest) -> begin let params = first_n np front in
            let motive = List.nth front np in let minors = first_n nc (drop_n (np + 1) front) in
            let major = if is_k_target then k_collapse env np ni ind ctors major0 else major0 in
            (* Lean inductive.h order: whnf major; a literal converts to ctor form and SKIPS structure-eta; Nat form peels without re-whnf (re-whnf
               would refold `Nat.succ (lit c-1)` into a literal), String re-whnfs. 4.38 flags mode: an inductive-predicate major is NOT whnf'd —
               only structure-eta (has_eta) may expose its ctor (PLAN 441). *)
            (* P-441s: a major that already peels to a ctor of `ind` makes the prop/type branches
               provably identical (whnf of a ctor-headed spine is the spine; eta_expand's inner whnf
               is then neutral too), and Lean 4.38 needs is_prop only to decide whether a NON-ctor-headed
               major may be whnf'd at all. Skip the is_prop infer for ctor-headed majors: measured at the
               init stall (Int32.instRxcHasSize_eq: 800K iota steps, prop_true 533 = 0.07%). *)
            let pre = peel major in
            let ctor_major = match B.view (fst pre) with
              | B.Const (c, _) ->
                  let rec go i = i < Array.length ctors
                    && (Name.equal ctors.(i).ctor_name c || go (i + 1)) in go 0
              | _ -> false in
            let prop_skip = not ctor_major && flags <> None
              && (try is_prop env !ambient_ctx (infer env true !ambient_ctx major) with TypeError _ -> false) in
            let mh, margs = if ctor_major then pre
              else if prop_skip then peel (eta_expand env true ind major)
              else let m0 = whnf env major in match B.view (fst (peel m0)) with
              | B.Other o -> begin match B.ctor_form o with
                  | Some `Direct e -> peel e
                  | Some `Whnf e -> peel (whnf env e) | None -> peel (whnf env (eta_expand env false ind m0)) end
              | _ -> peel (whnf env (eta_expand env false ind m0)) in match B.view mh with
            | B.Const (c, _) when all_args margs -> begin
                (* P-2 purity: last-match index scan as a tail-recursive jump loop — identical semantics to
                   the Array.iteri hunt (which kept re-assigning: a malformed export with duplicate ctor
                   names takes the LAST match — preserved), no ref, no := *)
                let rec find_idx i acc =
                  if i >= Array.length ctors then acc
                  else let (ct : Decl.ctor) = ctors.(i) in
                    find_idx (i + 1) (if Name.equal ct.ctor_name c then i else acc) in
                let j = find_idx 0 (-1) in
                let margs = List.map unarg margs in if j < 0 then None
                else if List.length margs < ctors.(j).n_fields then None
                else begin
                  (* Lean: fields are the LAST nfields args of the major *)
                  let fields = drop_n (List.length margs - ctors.(j).n_fields) margs in
                  let minor = List.nth front (np + 1 + j) in try let ihs = List.fold_left (fun acc p ->
                          match rec_ih env ind ctors.(j) name levels motive minors params fields p with
                          | Some ih -> ih :: acc | None -> raise Exit) [] rec_fields.(j) in
                    Some (mk_apps minor (fields @ List.rev ihs), rest) with Exit -> None
                end end | _ -> None
          end | _ -> None
        end end | _ -> None
  (* Lean quot.h quot_reduce_rec: `Quot.lift` (quotient at elim 5, function at 3) and `Quot.ind` (quotient at 4, function at 3) reduce when the WHNF'd
     elim at the quotient position is exactly `Quot.mk` on three args: result is the function applied to mk's last arg, re-applying elims beyond *)
  and quot_reduce env n elims =
    let k = if Name.equal n "Quot.lift" then 5 else if Name.equal n "Quot.ind" then 4 else 0 in if k = 0 then None
    else match take_args k elims with
      | Some (front, SArg q0 :: rest) -> begin let mh, margs = peel (whnf env q0) in match B.view mh with
          | B.Const (m, _) when Name.equal m "Quot.mk" && all_args margs && List.length margs = 3 ->
              Some (B.mk_app (List.nth front 3) (unarg (List.nth margs 2)), rest) | _ -> None
        end | _ -> None
  (* Lean to_cnstr_when_K + mk_nullary_cnstr (DERIVED K-targets only): a stuck
     major of type `I ps ix` normalizes to the sole ctor applied to the FIRST nparams args of its type (args.shrink(nparams)) when the types match —
     099_ruleK (Eq.rec on a variable proof) reduces only through this *)
  and k_collapse env np ni ind ctors major =
    if Array.length ctors <> 1 || ctors.(0).n_fields <> 0 then major
    else let ct = ctors.(0) in try let ty = whnf env (infer env true !ambient_ctx major) in let h, es = peel ty in
        match B.view h with
        | B.Const (n, ls) when Name.equal n ind && all_args es && List.length es = np + ni ->
            let cand = mk_apps (B.mk_const ct.ctor_name ls) (List.map unarg (first_n np es)) in
            if is_def_eq env (infer env true !ambient_ctx cand) ty then cand else major
        | _ -> major
      with TypeError _ -> major
  (* Lean to_cnstr_when_structure. 3.1.0 derived: major whnf'd first; expand only for a non-Prop,
     non-recursive 1-ctor 0-index structure. 3.2.0 flags mode: Lean gates on has_eta alone — a Prop
     structure carrying the flag expands too (4.38 extended eta), and iota's Prop-major path passes the
     raw, never-whnf'd major (no_whnf=true) (PLAN 441). *)
  and eta_expand env no_whnf ind major = let m = if no_whnf then major else whnf env major in
    (match Env.lookup env ind with
    | Some (Decl.Inductive { n_params = np; ctors; has_eta; is_prop; flags; _ })
        when has_eta && (flags <> None || not is_prop) -> begin
        let ct = ctors.(0) in let is_ctor_app = match B.view (fst (peel m)) with
          | B.Const (c, _) -> (match Env.lookup env c with Some (Decl.Constructor _) -> true | _ -> false)
          | _ -> false in if is_ctor_app then m
        else ( try let h, es = peel (whnf env (infer env true !ambient_ctx m)) in match B.view h with
            | B.Const (n, ls) when Name.equal n ind && all_args es && List.length es = np ->
                mk_apps (B.mk_const ct.ctor_name ls)
                  (List.map unarg es @ List.init ct.n_fields (fun i -> B.mk_proj ind i m)) | _ -> m
          with TypeError _ -> m) end | _ -> m)
  (* Lean mk_rec_rules IH: rebuild field p's type by walking the ctor telescope;
     the recursive call re-applies the recursor at the indices that type determines *)
  and rec_ih env ind ct name levels motive minors params fields p = try
      (* P-3 purity: the telescope walk and field-peel threaded as values — identical traversal: walk params,
         for k<p descend fields by subst, at k=p open the field Pi chain with fresh FVars. doms/ids accumulated
         head-cons here == List.rev of the append order passed to fold_left2 before — same lists, same fresh_id
         order. rebuild/infer mutual recursion untouched; TypeError unwinds the whole try as before. *)
      let r0 = List.fold_left (fun r pv -> let _, _, cod = as_pi env r in subst_bvar0 cod pv) ct.ctor_type params in
      let rec peel_fv doms ids dref app =
        match B.view (whnf env dref) with
        | B.Pi _ -> let _, d, cod = as_pi env dref in let id = fresh_id () in let x = mk_fvar id "y" d in
            peel_fv (d :: doms) (id :: ids) (subst_bvar0 cod x) (B.mk_app app x)
        | _ -> let h, es = peel (whnf env dref) in let npl = List.length params in
            let is_ind = match B.view h with B.Const (n, _) -> Name.equal n ind | _ -> false in
            if is_ind && all_args es && List.length es >= npl then begin let elims =
                List.map (fun e -> SArg e) (params @ [motive] @ minors @ List.map unarg (drop_n npl es))
                @ [ SArg app ] in
              (* the wrapped elims are live terms with loose BVars: each field-spine lambda added lifts them one slot, else outer refs land too low *)
              Some (List.fold_left2
                   (fun acc id d -> B.mk_lam "y" d (abstract_fvar (shift_bvars acc 1) id))
                   (rebuild (B.mk_const name levels) elims) ids doms)
            end else None in
      let rec walk k r = if k > p then None else
        let _, dom, cod = as_pi env r in
        if k = p then peel_fv [] [] dom (List.nth fields p)
        else walk (k + 1) (subst_bvar0 cod (List.nth fields k)) in
      walk 0 r0
    with TypeError _ -> None
  (* Lean inductive_reduce_rec for the FLAT export: choose the computation rule
     by the major's ctor name; instantiate the rule's closed RHS (it embeds the recursive/nested re-calls) at the recursor's level args, apply
     params+motives+minors, then the ctor's trailing field args, then re-apply everything beyond the major *)
  and flat_iota env _name ls (r : Decl.rec_) elims =
    match take_args (r.n_params + r.n_motives + r.n_minors) elims with
    | Some (front, SArg major :: rest) -> begin
        let mh, melims = peel (whnf env major) in match B.view mh with
        | B.Const (c, _) when all_args melims -> begin
            (* P-2 purity: last-match scan of the flat rules, tail-recursive — same semantics, no ref *)
            let rec find_idx i acc =
              if i >= Array.length r.flat_rules then acc
              else let (cn, _, _) = r.flat_rules.(i) in find_idx (i + 1) (if Name.equal cn c then i else acc) in
            let j = find_idx 0 (-1) in
            if j < 0 then None else let (_, nf, rhs) = r.flat_rules.(j) in
            match instantiate_levels rhs r.levels ls with
            | None -> None (* Lean: level arity mismatch leaves it stuck *)
            | Some rhs' -> let margs = List.map unarg melims in if nf > List.length margs then None
                else Some (mk_apps rhs' (front @ drop_n (List.length margs - nf) margs), rest) end | _ -> None
      end | _ -> None
  (* every reduction's result must be re-peeled: its head may be an App/Proj node *)
  and step_head env e elims = let h, es = peel e in loop env e elims h (es @ elims)
  and loop env src carried head elims = match B.view head with
    | B.Lam (_, _, body) -> begin match elims with
        | SArg a :: rest -> step_head env (subst_bvar0 body a) rest | _ -> stuck src carried head elims
      end | B.Let (_, _, v, body) -> step_head env (subst_bvar0 body v) elims
    | B.Proj (n, i, base) -> step_head env base (SProj (n, i) :: elims) | B.Const (n, ls) -> begin
        (* Lean whnf: whnf_core, then reduce_nat, then unfold_definition — the literal fold must precede delta, else `Nat.add (lit a) (lit b)`
           walks literal-many unfold/iota steps (10^9 for 1111111110 + 1) *)
        match B.nat_arity n with
        (* P-441v gate: a fold-table name applied to all-literal args runs the built-in fold only over a
           canonical declaration (see the gate block). If the export's declaration CONTRADICTS the built-in
           the application REJECTS — it must not fall back to delta: official 4.38 decides exactly these
           (name, literals) applications with name-keyed reduce_nat (built-in arithmetic), NEVER with the
           export's body, so delta-over-forged-body would ACCEPT export-consistent lies that the pinned
           official measures as reject (local/bad/bugs/nat-add-lie-consistent: `Nat.add := λx y. lit 0` +
           `rfl : Nat.add 123456789 987654321 = 0`, official rc=1, measured 2026-12-22) *)
        | Some k when k = List.length elims && all_args elims -> begin
            if fold_canonical env n then
              match B.nat_fold n (List.map (fun e -> whnf env (unarg e)) elims) with
              | B.N_val e -> step_head env e []
              | B.N_not_lit ->
                const_head env src carried n ls head elims
            else raise (TypeError ("non-canonical prelude: " ^ n ^ " is not the canonical prelude declaration"))
          end
        | _ -> begin if B.str_oflist n && List.length elims = 1 && all_args elims && oflist_canonical env n
            then (let a = whnf env (unarg (List.hd elims)) in
                  if oflist_chars_canonical env a then
                    match B.str_fold n [a] with
                    | Some e -> step_head env e [] | None -> const_head env src carried n ls head elims
                  else const_head env src carried n ls head elims)
            else const_head env src carried n ls head elims end
      end (* PART-451 seam (measured 2026-12-24): a hidden literal directly under a projection
        reduces exactly as Lean 4.38 reduce_proj_core :415-422 (string_lit_bytes / byte_array_lit_data
        via the backend's sname+idx-keyed hook); other elim shapes keep the rigid-literal law *)
      | B.Other o -> begin match B.expand_other o with Some e' -> step_head env e' elims
        | None -> (match elims with SProj (sn, i) :: rest -> begin match B.proj_of_other sn i o with
            Some e' -> step_head env e' rest | None -> stuck src carried head elims end | _ -> stuck src carried head elims) end
      | B.BVar k -> (match zeta_bvar !ambient_ctx k with Some v -> step_head env v elims | None -> stuck src carried head elims)
      | _ -> stuck src carried head elims
  (* A name-keyed fold is sound only if the export's own declaration is canonical: streams CAN
     shadow core names (measured 2026-12-07: the reference beta-reduces a forged `String.ofList :=
     fun _ => lit`; delta must unfold that shadow). canonical = lams, then String.ofByteArray over a spine whose List.utf8Encode head takes the innermost bound var first (wf rejects arity/dangling). *)
  and oflist_canonical env n = match Env.lookup env n with
    (* only a Definition has a δ value in Lean 4.38, so only one can carry the canonical body *)
    | Some (Decl.Definition { body; _ }) -> begin
        let rec unlam e = match B.view e with B.Lam (_, _, b) -> unlam b | _ -> e in
        let hd, args = peel (unlam body) in match B.view hd with
          | B.Const (h, _) when Name.equal h "String.ofByteArray" ->
              List.exists (fun k -> match k with
                | SArg a -> begin let h2, a1 = peel a in match B.view h2 with
                    | B.Const (c, _) when Name.equal c "List.utf8Encode" -> (match a1 with
                        | SArg e1 :: _ -> (match B.view e1 with B.BVar 0 -> true | _ -> false) | _ -> false)
                    | _ -> false end
                | SProj _ -> false) args
          | _ -> false end | _ -> false
  (* P3.2.0-G leg 2 (part 441 §Q: `bugs/string-fold-instance`): the str fold reads the char value from
     the OfNat INDEX argument, but Lean resolves the instance — `OfNat.ofNat Nat lit inst` δ-reduces to
     `inst.0@OfNat` and THAT value is the character (the fixture's `seven = OfNat.mk Nat 65 (lit 7)` has
     value 7; official rejects with a literal read of 65). Gate: every Char element the fold would read
     must resolve, under the export's env, to the same Nat literal the fold reads — a contradicting
     instance loses the shortcut and the export's own bodies decide (mirrors str_fold's cons/nil spine:
     3-arg List.cons chains ending in List.nil; elements Char.ofNat lit or Char.ofNat (OfNat.ofNat Nat
     lit inst)). *)
  and oflist_chars_canonical env e =
    let cname n x = match B.view x with B.Const (m, _) -> Name.equal m n | _ -> false in
    let lit_node x = match B.view x with B.Other o -> Some o | _ -> None in
    let el_char x = match peel x with
      | h, [SArg a] when cname "Char.ofNat" h -> begin
          match lit_node a with
          | Some _ -> true
          | None -> begin match peel a with
              | h3, [SArg t; SArg lit; SArg _inst] when cname "OfNat.ofNat" h3 && cname "Nat" t ->
                  (match lit_node lit with
                    | Some o_lit -> (match B.view (whnf env a) with
                        B.Other o_res -> B.def_eq_other o_lit o_res | _ -> false)
                    | None -> false)
              | _ -> false end end
      | _ -> false in
    let rec spine x = match peel x with
      | h, [SArg _ty; SArg hd; SArg tl] when cname "List.cons" h -> el_char hd && spine tl
      | h, _ -> cname "List.nil" h
    in spine e
  (* ---- P-441v PRELUDE CANONICALITY GATE (owner ruling 2026-12-22, PLAN part 441 §V(e)).
     bean's built-in literal machinery assumes the export's prelude IS the canonical one: the
     name-keyed Nat arithmetic fold (Lean 4.38 whnf runs reduce_nat BEFORE delta) and the Nat/String
     literal objects, whose type the backend supplies as a bare `Nat`/`String` const. The pinned
     official applies reduce_nat with NO environment gate — that is exactly why it ACCEPTS 20 of the
     board's 26 bad-prelude/* mutants (records/441 §Q). Under the ruling bean/mean validate the
     prelude before trusting the shortcuts. Canonical shapes pinned from init-prelude.ndjson at
     4.38.0-rc1; every mutant's deviation is in records/443/census443.md.
     Failure directions are deliberate. The FOLD gate rejects (not merely loses the shortcut) when a
     fold-table name meets all-literal args over a contradicting declaration: official decides exactly
     those applications by name-keyed reduce_nat, so neither folding the built-in nor unfolding the
     forged body can mirror it, and bean refuses instead — bean-accept/official-reject is excluded
     structurally (a fold-site reject mirrors an official decision that is either accept — the blessed
     bad-prelude class — or reject — matched). The LITERAL gate rejects only literals whose type is
     provably broken in that export. Declarations OUTSIDE the fold condition are untouched: their own
     bodies decide, exactly as official unfolds them. *)
  and sort_is_type ty = match B.view ty with
    | B.Sort l -> Level.eq l (Level.succ Level.zero) | _ -> false
  and const_is n e = match B.view e with B.Const (m, []) -> Name.equal m n | _ -> false
  (* a ctor's declared type is nargs Pi binders over the inductive constant (ctor_type is a TELeSCOPE,
     not an application: bean's `peel` only splits App elims, so the binders must be walked) *)
  and binder_shape e nargs res =
    let rec go k t = if k = 0 then const_is res t else match B.view t with
      | B.Pi (_, _, c) -> go (k - 1) c | _ -> false in
    go nargs e
  (* Nat : Type, no level params/params/indices, exactly [Nat.zero : Nat, Nat.succ : Nat → Nat] in
     export order — the shape the literal machinery builds literals from *)
  and nat_canonical env = match Env.lookup env "Nat" with
    | Some (Decl.Inductive i) ->
        i.levels = [] && i.n_params = 0 && i.n_indices = 0 && not i.is_prop && sort_is_type i.ty
        && Array.length i.ctors = 2 && Name.equal i.ctors.(0).ctor_name "Nat.zero" && i.ctors.(0).n_fields = 0 && const_is "Nat" i.ctors.(0).ctor_type
        && Name.equal i.ctors.(1).ctor_name "Nat.succ" && i.ctors.(1).n_fields = 1 && binder_shape i.ctors.(1).ctor_type 1 "Nat"
    | _ -> false
  (* String : Type, no params/indices/level params, exactly one ctor String.ofByteArray taking
     (ByteArray, ByteArray.IsValidUTF8 ·) — the shape bean's str fold rebuilds through *)
  and string_canonical env = match Env.lookup env "String" with
    | Some (Decl.Inductive i) ->
        i.levels = [] && i.n_params = 0 && i.n_indices = 0 && sort_is_type i.ty
        && Array.length i.ctors = 1 && Name.equal i.ctors.(0).ctor_name "String.ofByteArray" && i.ctors.(0).n_fields = 2 && binder_shape i.ctors.(0).ctor_type 2 "String"
    | _ -> false
  (* A name-keyed fold is trusted only when the export's declaration for that name cannot
     contradict the built-in: UNDECLARED (Lean's name-keyed dispatch: nothing to contradict), a
     Constructor of a canonical Nat (zero/succ are how literals are built), or a Definition whose
     body actually computes. The 4.38 canonical op bodies all have a δ-reducible head (Nat.brecOn /
     match_ / dite / ite applications; the 3.1.0-era ones head on Nat.rec) — while every forged op
     bean measures has a trivial head: a closed literal (λx y. lit 0), a constructor (Nat.zero,
     Bool.false), a bare bound variable, or an axiom/opaque/theorem shadow. *)
  (* P-441v coverage (part 453; board bad-prelude/nat-lor-sampled, official rc=0 measured
     2026-12-25): census443 measured that the canonical 4.38.0-rc1 init-prelude DECLARES only
     add/mul/sub/pow/mod/div/beq/ble + zero/succ; gcd/land/lor/xor/shiftLeft/shiftRight appear as
     declarations only in full-closure exports, and a survey of every corpora export declaring them
     (nat-shift-huge, gf3, grind-ring-5, the magma / short-circuit / ite families) shows the canonical core
     bodies head on Nat.bitwise (lor/land/xor), Nat.brecOn (shiftLeft/shiftRight, via .f auxiliaries)
     or Nat.gcd._unary — NEVER raw Nat.rec. The mutant `Nat.lor := λx y. Nat.rec …` (App head that
     the old head test waved through) roots on raw Nat.rec, which cannot be a canonical declaration
     of those six names: for them the head spine's ROOT constant must pass the same δ-root test and
     must not be Nat.rec. Every measured canonical shape passes and folds exactly as the official's
     name-keyed reduce_nat does; the nat-lor-sampled reject is the blessed class. *)
  and ext_fold_name n = match n with | "Nat.gcd" | "Nat.land" | "Nat.lor" | "Nat.xor" | "Nat.shiftLeft" | "Nat.shiftRight" -> true | _ -> false
  and fold_canonical env n = match Env.lookup env n with
    | None -> true
    | Some (Decl.Constructor _) -> not (ext_fold_name n) && nat_canonical env
    | Some (Decl.Definition { body; _ }) -> begin
        let rec head_of k e = match B.view e with | B.Lam (_, _, b) when k > 0 -> head_of (k - 1) b | _ -> e in
        let hd = head_of 2 body in let hd_ok m = match Env.lookup env m with | Some (Decl.Definition _) -> true | Some (Decl.Recursor _) -> true | _ -> false in
        match B.view hd with
        | B.Const (m, _) -> hd_ok m && not (ext_fold_name n && Name.equal m "Nat.rec")
        | B.App _ | B.Proj _ | B.Let _ -> not (ext_fold_name n) || (match B.view (fst (peel hd)) with B.Const (m, _) -> hd_ok m && not (Name.equal m "Nat.rec") | _ -> false)
        | _ -> false end
    | _ -> false
  (* a literal is only honest when the type its backend-supplied `other_type` names is canonical *)
  and literal_canonical env o = match B.other_show o with
    | Some `Nat _ -> nat_canonical env | Some `Str _ -> string_canonical env | None -> true
  and literal_message o = match B.other_show o with
    | Some `Nat _ -> "Nat literal: the export's Nat is not the canonical prelude Nat"
    | Some `Str _ -> "String literal: the export's String is not the canonical prelude String"
    | None -> "cannot infer hidden node"
  (* the lookup-driven Const step: delta-unfold, ctor-proj iota, recursor iota, or stuck *)
  and const_head env src carried n ls head elims = match Env.lookup env n with
    (* Lean 4.38 has_value() = is_definition() (declaration.h:235; "Theorems ... now they are
       treated like opaque declarations"): only DEFINITION bodies unfold, and is_delta requires it
       (type_checker.cpp:572). Opaque and Theorem heads are delta-stuck; !delta_on = whnfCore. *)
    | Some (Decl.Definition { levels; body; _ }) when !delta_on -> begin
        match instantiate_levels body levels ls with
        | Some body' -> step_head env body' elims
        | None -> stuck src carried head elims (* arity mismatch: stuck *)
      end | Some (Decl.Constructor _) -> (match iota_ctor env n elims with Some (h', e') -> step_head env h' e'
        | None -> stuck src carried head elims) | Some (Decl.Recursor r) -> begin
        let red = if r.n_motives > 1 then flat_iota env n ls r elims
          else iota_rec env n ls r.ind r.n_params r.rec_fields elims in match red with
        | Some (h', e') -> step_head env h' e' | None -> stuck src carried head elims
      end | Some (Decl.Quot _) -> (match quot_reduce env n elims with Some (h', e') -> step_head env h' e'
        | None -> stuck src carried head elims) | Some _ | None -> stuck src carried head elims

  (* memo only for closed terms: an open term's whnf is ctx-dependent *)
  and whnf env e = with_delta true (fun () -> memo_whnf (whnf' env) e)
  and whnf_core env e = with_delta false (fun () -> memo_whnf_core (whnf' env) e)
  (* whnf'd term must be a bare `Sort l` / bare function type (no pending elims) *)
  and as_whnf env e = match peel (whnf env e) with
    | h, [] -> B.view h
    | _ -> raise (TypeError "expected a sort or function type")
  and as_sort env e = match as_whnf env e with B.Sort l -> l | _ -> raise (TypeError "expected a sort")
  and as_pi env e = match as_whnf env e with
    | B.Pi (x, dom, cod) -> (x, dom, cod)
    | _ -> raise (TypeError "expected a function type")
  (* ---- is_def_eq (worklist, Lean-style): rigid FVars — distinct ids never
     unify; alpha = opening both sides with the *same* fresh id. No metas. ---- *)
  and infer env io ctx0 e0 = enter ();
    Fun.protect ~finally:(fun () -> decr rec_depth) (fun () -> let ck =
      if B.node_closed e0 then (!memo_gen, io, 0, [], e0)
      else (!memo_gen, io, ctx_hash ctx0, ctx0, e0) in
    let ckh = infer_ck_hash ck in
    match pm_find infer_p ckh infer_ck_eq ck with
    | t -> t | exception Not_found ->
      let memo = Memo.create 256 in let intern = Intern.create 64 in
    let push ctx dom = match Intern.find intern (dom, ctx) with
      | c -> c
      | exception Not_found -> let c = dom :: ctx in Intern.add intern (dom, ctx) c; c in let rec step instrs vals =
      (* consume one value off the stack; `f` closes over the arm's own is *)
      let k1 f = match vals with x :: vs -> f x vs | _ -> assert false in match instrs with
      | [] -> (match vals with [ r ] -> r | _ -> assert false) | V (e, ctx) :: is -> begin match B.view e with
          | (B.App _ | B.Lam _ | B.Pi _ | B.Let _ | B.Proj _) as compound -> begin
              match Memo.find_opt memo (e, ctx) with
              | Some t -> step is (t :: vals) | None -> step (VRaw (compound, ctx) :: KStore (e, ctx) :: is) vals
            end | B.BVar k -> step is (ctx_bvar ctx k :: vals)
          | B.FVar (_, fn, ty) -> let lift = match fvar_home fn with
              | Some h -> List.length ctx - h | None -> 0 in
            let ty = if lift > 0 then shift_bvars ty lift else ty in
            step is (ty :: vals)
          | B.Sort l -> step is (B.mk_sort (Level.succ l) :: vals) | B.Const (n, ls) -> begin
              (* Derived recursors of INDEXED families (below/brecAt/brecOn) are exported as theorems: re-checked at add, opaque during checking —
                 exactly how Lean checks proofs that reference them (congruence + proof-irrelevance; the kernel never δ-unfolds a theorem). *)
              match Env.lookup env n with
              | Some (Decl.Axiom { levels; ty } | Decl.Definition { levels; ty; _ }
              | Decl.Opaque { levels; ty; _ } | Decl.Theorem { levels; ty; _ }
              | Decl.Constructor { levels; ty; _ } | Decl.Recursor { levels; ty; _ }
              | Decl.Quot { levels; ty; _ } | Decl.Inductive { levels; ty; _ }) -> begin
                  match instantiate_levels ty levels ls with
                  | Some ty' -> step is (ty' :: vals) | None -> raise (TypeError "universe level arity mismatch") end
              | None -> raise (TypeError ("unknown constant " ^ n)) end
          | B.Other o -> begin match B.other_type o with
              (* P-441v: a Nat/String literal is only typed by the bare prelude const when the export's
                 Nat/String really is the canonical prelude inductive (owner ruling 2026-12-22) *)
              | Some ty -> if literal_canonical env o then step is (ty :: vals)
                  else raise (TypeError (literal_message o))
              | None -> raise (TypeError "cannot infer hidden node") end end
      | VRaw (B.App (f, a), ctx) :: is -> step (V (f, ctx) :: KFun (a, ctx) :: is) vals
      | VRaw (B.Lam (x, dom, body), ctx) :: is -> step (V (dom, ctx) :: KLam1 (x, dom, body, ctx) :: is) vals
      | VRaw (B.Pi (x, dom, cod), ctx) :: is -> step (V (dom, ctx) :: KPi0 (x, dom, cod, ctx) :: is) vals
      | VRaw (B.Let (_, ty, v, body), ctx) :: is -> step (V (ty, ctx) :: KLet1 (ty, v, body, ctx) :: is) vals
      | VRaw (B.Proj (n, i, base), ctx) :: is -> step (V (base, ctx) :: KProj (n, i, base, ctx) :: is) vals
      | VRaw (_, _) :: _ -> assert false (* only compound views are ever wrapped *)
      | KStore (e, ctx) :: is -> k1 (fun t vs -> Memo.add memo (e, ctx) t; step is (t :: vs))
      | KFun (a, ctx) :: is -> k1 (fun tf vs ->
            (* Lean infer_app's infer_only branch (4.38 type_checker.cpp:177-210, else arm at 193-208): it infers the type of the
               FUNCTION spine only and then instantiates the codomains — argument types are never inferred or
               checked when infer_only is set. bean mirrors it: io mode consumes the codomain directly (KArg's
               io path short-circuited the check and instantiated the same codomain, so the argument infer it
               triggered was pure cost — measured 2026-12-22: perf/args-before-unfold-tree 128.75 s with the
               descent vs 0.27 s without; perf/loop-unfolded-once-bad 63.62 s vs 7.58 s). *)
            if io then begin let (_, _, cod) = in_ctx ctx (fun () -> as_pi env tf) in
              step is (subst_bvar0 cod a :: vs) end
            else let (_, dom, cod) = in_ctx ctx (fun () -> as_pi env tf) in
              step (V (a, ctx) :: KArg (dom, cod, a, ctx) :: is) vs) | KArg (dom, cod, a, ctx) :: is -> k1 (fun ta vs ->
            (* P-2 purity: the anchor chain threaded as values. Identical short-circuit law: the first check
               runs; the lift/re-derive pair runs only if it failed and only in the deep-context case; the lift
               runs before the re-derivation; neither runs when the k/m shape test fails. No refs. *)
            let ok0 = if io then true else in_ctx ctx (fun () -> is_def_eq env ta dom) in
            let ok =
              if ok0 then true
              else if List.length ctx < 4 then false
              else begin
              (* Anchoring at the application check. The descent can push binder slots of its own (kernel
                 whnf/delta/let products, node_frag < 0) above the export telescope, so `ta` — inferred in
                 this frame's context — is k binders deeper than `dom`, which was extracted at the export
                 home. Lift the expected side by k; if that still fails, re-derive the argument at the
                 export home (the frame's export-born slots, in order, ARE the export telescope) and lift
                 that result. A failed check flips only through these two re-derivations; passing checks
                 are never revisited. Lineage: grh-84,681 alignment, re-shaped for grh-632,966 (divergence
                 #2, PLAN part 242). *)
              let n = List.length ctx in
              let ctx_exp = List.filter (fun e -> B.node_frag e >= 0) ctx in
              let m = List.length ctx_exp in let k = n - m in
              if k > 0 && m >= 2 then begin
                let guarded f = (try f () with Out_of_memory -> raise Out_of_memory
                  | Stack_overflow -> raise Stack_overflow | _ -> false) in
                let lifted () = guarded (fun () -> in_ctx ctx (fun () -> is_def_eq env ta (shift_bvars dom k))) in
                let rederived () = guarded (fun () -> in_ctx ctx (fun () ->
                  is_def_eq env (shift_bvars (infer env false ctx_exp a) k) dom)) in
                let u = lifted () in let w = (if u then true else rederived ()) in
                u || w
              end
              else false
              end
              in
            if not ok then raise (TypeError "argument type mismatch")
            else step is (subst_bvar0 cod a :: vs)) | KLam1 (x, dom, body, ctx) :: is -> k1 (fun tdom vs ->
            if not io then in_ctx ctx (fun () -> ignore (as_sort env tdom));
            step (V (body, push ctx dom) :: KLam2 (x, dom) :: is) vs)
      | KLam2 (x, dom) :: is -> k1 (fun cod vs -> step is (B.mk_pi x dom cod :: vs))
      | KPi0 (_, dom, cod, ctx) :: is -> k1 (fun tdom vs -> let s1 = in_ctx ctx (fun () -> as_sort env tdom) in
            let ctx' = push ctx dom in step (V (cod, ctx') :: KPi1 (s1, ctx') :: is) vs)
      (* Lean infer_pi folds telescope levels with imax *)
      | KPi1 (s1, ctx) :: is -> k1 (fun tcod vs ->
            step is (B.mk_sort (Level.imax s1 (in_ctx ctx (fun () -> as_sort env tcod))) :: vs))
      | KLet1 (ty, v, body, ctx) :: is -> k1 (fun tty vs ->
            if not io then in_ctx ctx (fun () -> ignore (as_sort env tty));
            step (V (v, ctx) :: KLet2 (ty, v, body, ctx) :: is) vs)
      | KLet2 (ty, v, body, ctx) :: is -> k1 (fun tv vs ->
            if not io && not (in_ctx ctx (fun () -> is_def_eq env tv ty))
            then raise (TypeError "let value type mismatch")
            else step (V (body, push ctx (zeta_marker ty v)) :: KLet3 v :: is) vs)
      | KLet3 v :: is -> k1 (fun tbody vs -> step is (subst_bvar0 tbody v :: vs))
      | KProj (sn, idx, base, ctx) :: is -> k1 (fun tbase vs ->
            step is (in_ctx ctx (fun () -> infer_proj env ctx sn idx base tbase) :: vs)) in
      let r = step [ V (e0, ctx0) ] [] in pm_add infer_p infer_n 6_000_000 ckh ck r; r) (* P-441c: 1.74M/2M reached on the init stall slice (profile K) *)
  (* Lean is_prop: the inferred sort level normalizes to zero *)
  and is_prop env ctx e = Level.is_zero (as_sort env (infer env true ctx e)) and is_def_eq env a b = enter ();
    Fun.protect ~finally:(fun () -> decr rec_depth) (fun () -> let rec loop pending = match pending with
      | [] -> true | (l, r) :: rest -> if same l r then loop rest
          (* Lean is_def_eq_core ENTRY order (4.38 type_checker.cpp:1246-1266): quick_is_def_eq,
             Bool.true reflection, then is_def_eq_proof_irrel — ALL before whnf_core/lazy_delta.
             PI at the entry is what stops a Prop pair from being descended into: measured 2026-12-22,
             the bean-only `@List α =?= @Quot (List α) (List.Perm α)` carrier pair (probe442/ms_dbg4.err
             DZ442) is never formed by official, which closes the membership-Prop pair on its types.
             quick_is_def_eq (835-857) decides same-kind Lambda/Pi/Sort pairs BEFORE PI, so those pairs
             never reach PI here (bean's structural handlers for them are in decompose, and whnf_core is
             the identity on Lam/Pi/Sort heads). Measured 2026-12-22 on perf/args-before-unfold-tree:
             PI in the fallback 0.20 s; PI at the entry 130.88 s; entry PI with the same-kind gate
             128.75 s — the cost was the entry infer itself, cured by the infer_only law below (0.27 s). *)
          else if bool_refl l r || (match (B.view l, B.view r) with
                | (B.Lam _, B.Lam _) | (B.Pi _, B.Pi _) | (B.Sort _, B.Sort _) -> false
                | _ -> proof_irrel l r) then loop rest
          else begin let l' = whnf_core env l in let r' = whnf_core env r in
            if not (same l l') || not (same r r') then loop ((l', r') :: rest) else lazy_delta l' r' rest end
    (* Lean has_value (type_checker.cpp): only a Definition has a value (4.38 declaration.h:235);
       opaque/theorem heads are delta-stuck, so lazy_delta leaves them for decompose. *)
    and dval env n ls = match Env.lookup env n with
      | Some (Decl.Definition { levels; body; _ }) -> instantiate_levels body levels ls | _ -> None
    and lazy_delta l r rest =
      (* Lean type_checker.cpp lazy_delta_reduction: unfold a valued side (ties:
         left); same head+len: args first, on failure unfold both (Lean's undo) *)
      let hl, sl = peel l in let hr, sr = peel r in
let value h es = match B.view h with
        | B.Const (n, ls) -> begin match dval env n ls with
            | Some b -> Some (n, List.fold_left (fun e k -> match k with
                | SArg a -> B.mk_app e a | SProj (sn, i) -> B.mk_proj sn i e) b es) | None -> None end | _ -> None in
      match (value hl sl, value hr sr) with
      | None, None -> decompose l r rest
      | Some (_, l'), None -> loop ((l', r) :: rest)
      | None, Some (_, r') ->
          loop ((l, r') :: rest)
      | Some (n1, l'), Some (n2, r') -> if not (Name.equal n1 n2) || List.length sl <> List.length sr
          then loop ((l', r) :: rest) else if failed_before l r then loop ((l', r') :: rest)
          else if head_eq hl hr && (try loop (zip_elims sl sr) with NotDefEq -> false) then loop rest
          else begin cache_failure l r; loop ((l', r') :: rest) end and pi_depth = ref 0
    and proof_irrel l r =
      (* Lean is_def_eq_proof_irrel at the entry: if l's type is a Prop, the pair is defeq exactly when their types are — proof structure is never
         compared. PI descent is capped (depth 2 + open-frame re-entry). *)
      let openf () = pi_open := (l, r, !ambient_ctx) :: !pi_open in
      if !pi_depth >= 2 || pi_member l r !ambient_ctx
      then false
      else begin
        openf ();
        Fun.protect ~finally:(fun () -> pi_open := List.tl !pi_open) (fun () ->
      try let tl = infer env true !ambient_ctx l in
        if not (is_prop env !ambient_ctx tl) then false
        else (incr pi_depth; Fun.protect ~finally:(fun () -> decr pi_depth)
            (fun () -> is_def_eq env tl (infer env true !ambient_ctx r))) with TypeError _ -> false) end and bool_refl l r =
      (* Lean reflection: closed t vs Bool.true is decided by whnf head. *)
      match B.view r with
      | B.Const (n, []) when Name.equal n "Bool.true" ->
          (* Lean is_def_eq_core: (!has_fvar t || eager_reduce) && s = Bool.true *)
          not (has_loose_bvars l) && not (has_fvar l) && (match peel (whnf env l) with
           | (h, []) -> (match B.view h with
               | B.Const (m, []) -> Name.equal m "Bool.true" | _ -> false) | _ -> false) | _ -> false
    and decompose l r rest =
      (* l, r are whnf-normal: App/Proj structure sits in the elim stacks *)
      (* Reflection and proof irrelevance are ENTRY-stage tests in Lean 4.38 (is_def_eq_core
         1259-1266); they already ran on this exact pair, because lazy_delta reaches decompose only
         when whnf_core changed neither side. *)
      let h1, s1 = peel l in let h2, s2 = peel r in
        match (B.view h1, B.view h2) with
      | (B.Lam (_, d1, b1), B.Lam (_, d2, b2)) ->
          (* Lean is_def_eq_binding: same fresh id opens both sides — alpha via rigid locally-nameless vars. Lambda binder DOMAINS are not compared:
             def_eq.cpp pushes the domain pair only for Pi (a lambda annotation is not part of the term's value) *)
          let f = fresh_id () in
          let hn = "e@" ^ string_of_int (List.length !ambient_ctx) in loop
            ((subst_bvar0 b1 (mk_fvar f hn d1), subst_bvar0 b2 (mk_fvar f hn d2)) :: zip_elims s1 s2 @ rest)
      | (B.Pi (_, d1, b1), B.Pi (_, d2, b2)) -> let f = fresh_id () in let hn = "e@" ^ string_of_int (List.length !ambient_ctx) in
loop
            ((d1, d2) :: (subst_bvar0 b1 (mk_fvar f hn d1), subst_bvar0 b2 (mk_fvar f hn d2))
            :: zip_elims s1 s2 @ rest) | B.Lam (_, d, b), _ when s1 = [] ->
          let f = fresh_id () in let hn = "e@" ^ string_of_int (List.length !ambient_ctx) in loop ((subst_bvar0 b (mk_fvar f hn d), B.mk_app r (mk_fvar f hn d)) :: rest)
      | _, B.Lam (_, d, b) when s2 = [] ->
          let f = fresh_id () in let hn = "e@" ^ string_of_int (List.length !ambient_ctx) in loop ((B.mk_app l (mk_fvar f hn d), subst_bvar0 b (mk_fvar f hn d)) :: rest) | _ ->
          (* Lean order at the stuck pair: congruence first; failure is not yet non-defeq — try
             structure-eta, then unit-like (is_def_eq_core 1305-1330). Proof irrelevance is not a
             fallback in Lean: it decided the pair already at the entry. *)
          let fallback () = if eta_rec env l r || eta_rec env r l || eta_struct env l r || eta_struct env r l
            || unit_like env l r then loop rest else raise NotDefEq in if head_eq h1 h2 then
            (try loop (zip_elims s1 s2 @ rest)
             with NotDefEq -> fallback ()) else if all_args s1 && all_args s2
               && (match (B.view h1, B.view h2) with B.Other _, B.Other _ -> false | _ -> true) then begin
            (* Lean is_def_eq_offset, after quick's literal-value decision (Other-vs-Other is already decided by def_eq_other above):
               two zeros are defeq; two successors peel one step *)
            match
              (B.offset (B.view h1) (List.map unarg s1), B.offset (B.view h2) (List.map unarg s2)) with
            | (B.O_zero, B.O_zero) -> loop rest
            | (B.O_pred a, B.O_pred b) -> loop ((a, b) :: rest) | _ -> fallback () end else fallback ()
    and fill_tel env ty k acc = if k = 0 then List.rev acc else let _, d, c = as_pi env ty in let x = mk_fvar (fresh_id ()) "e@" d in fill_tel env (whnf env (subst_bvar0 c x)) (k - 1) (x :: acc)
    and eta_rec env t s =
      (* Lean eta_expand_iota_reduce_recursor (4.38 type_checker.cpp:876-902, issue 12520): a PARTIAL
         application of a recursor over a K-target or has_eta structure — fill the telescope slots the major
         needs with fresh fvars, iota-reduce the completed application, and compare `t` applied to those SAME
         fresh vars with the reduct (the eta step: Lean opens the re-lambda'd reduct with the fresh vars, so
         applying both sides to identical fvars is the same comparison). Arity = the slot count bean's own iota
         paths consume (iota_rec: params+1+nctors+indices; flat_iota: params+motives+minors), i.e. Lean's
         major_idx (rec_val.nparams+nmotives+nminors+nindices): a full or over-applied rec is not a candidate. *)
      let h, es = peel s in match (B.view h, all_args es) with
      | (B.Const (n, _), true) -> begin match Env.lookup env n with Some (Decl.Recursor r) -> begin match Env.lookup env r.ind with
          | Some (Decl.Inductive { n_params = np; n_indices = ni; ctors; is_k_target; has_eta; _ }) when is_k_target || has_eta ->
            let k = (if r.n_motives > 1 then r.n_params + r.n_motives + r.n_minors else np + 1 + Array.length ctors + ni) + 1 - List.length es in
            if k < 1 then false else ( try let fs = fill_tel env (whnf env (infer env true !ambient_ctx s)) k [] in is_def_eq env (mk_apps t fs) (whnf env (mk_apps s fs)) with TypeError _ -> false)
          | _ -> false end | _ -> false end | _ -> false
    and eta_struct env l r =
      (* Lean try_eta_struct_core: r fully applied `mk params fields` over an eta-eligible inductive —
         3.1.0: derived structure (1 ctor, 0 indices, non-recursive); 3.2.0: the declared has_eta flag
         (4.38 type_checker.cpp:926) (PLAN 441); types defeq and each field arg defeq to proj_i(l) *)
      let rh, rel = peel r in if not (all_args rel) then false else match B.view rh with
      | B.Const (c, _) -> begin match Env.lookup env c with Some (Decl.Constructor { ind; _ }) -> begin match Env.lookup env ind with
          | Some (Decl.Inductive { n_params = np; ctors; has_eta; _ }) when Array.length ctors = 1 && has_eta ->
            let nf = ctors.(0).n_fields in let npf = np + nf in let na = List.length rel in
            if na > npf then false else ( try let tl = infer env true !ambient_ctx l in let tr = infer env true !ambient_ctx r in
              let fs = fill_tel env tr (npf - na) [] in let l' = mk_apps l fs in
              is_def_eq env tl tr && List.for_all2 (fun i a -> is_def_eq env (B.mk_proj ind i l') a) (List.init nf Fun.id) (List.map unarg (drop_n np (rel @ List.map (fun x -> SArg x) fs))) with TypeError _ -> false)
          | _ -> false end | _ -> false end | _ -> false
    and unit_like env l r =
      (* Lean is_def_eq_unit_like (4.38 type_checker.cpp:1239): l's WHNFED TYPE is unit-like and
         l r have defeq types — any two inhabitants of a unit-like type are defeq. *)
      try let tl = whnf env (infer env true !ambient_ctx l) in unit_like_core env tl && is_def_eq env tl (infer env true !ambient_ctx r) with TypeError _ -> false
    and unit_like_core env t = memo_unit_like (fun t ->
      (* Lean is_unit_like_core (4.38 type_checker.cpp:1195): whnf t; peel arrow binders (each
         instantiated with a fresh fvar, whnf'd); the final codomain must be a has_eta structure
         constant (tc:1213) applied to a spine; its ctor type instantiated at the spine levels and
         params (telescope stripped by SPINE LENGTH, tc:1220); every instantiated field domain must
         be Prop or unit-like (fields opened with fresh fvars, tc:1224-1231). The 4.36-era
         zero-field case is the vacuous one; recursion descends through field subterms. *)
      let rec arrows ty = match B.view ty with | B.Pi (_, d, cod) -> arrows (whnf env (subst_bvar0 cod (mk_fvar (fresh_id ()) "u@" d))) | _ -> ty in
      let h, es = peel (arrows (whnf env t)) in match (B.view h, all_args es) with
      | (B.Const (n, ls), true) -> begin match Env.lookup env n with Some (Decl.Inductive { ctors; has_eta = true; _ }) ->
          begin match Env.lookup env ctors.(0).ctor_name with Some (Decl.Constructor { levels; ty = cty; _ }) ->
            begin match instantiate_levels cty levels ls with | None -> false | Some r0 ->
              let args = List.map unarg es in let np = List.length args in
              let rec walk i r = match B.view r with | B.Pi (_, d, cod) -> if i < np then walk (i + 1) (subst_bvar0 cod (List.nth args i))
                else if is_prop env !ambient_ctx d || unit_like_core env d then walk (i + 1) (whnf env (subst_bvar0 cod (mk_fvar (fresh_id ()) "u@" d))) else false
                | _ -> true in (try walk 0 r0 with TypeError _ -> false) end
              | _ -> false end | _ -> false end | _ -> false) t
    and head_eq h1 h2 = match (B.view h1, B.view h2) with
      | B.BVar i, B.BVar j -> i = j | B.FVar (i, _, _), B.FVar (j, _, _) -> i = j
      | B.Sort l1, B.Sort l2 -> level_eq l1 l2
      | B.Const (n1, ls1), B.Const (n2, ls2) -> Name.equal n1 n2 && List.length ls1 = List.length ls2
          && List.for_all2 level_eq ls1 ls2
      | B.Other o1, B.Other o2 -> B.def_eq_other o1 o2 | _ -> false
    and zip_elims s1 s2 = if List.length s1 <> List.length s2 then raise NotDefEq;
      List.filter_map (fun (k1, k2) -> match (k1, k2) with
          | SArg a, SArg b -> Some (a, b) | SProj (n1, i), SProj (n2, j) when Name.equal n1 n2 && i = j -> None
          (* identical kernel projection elimination *)
          | _ -> raise NotDefEq) (List.combine s1 s2) in
    (* defeq memo also only for closed pairs under an empty ambient ctx *)
    let run a b = try loop [ (a, b) ] with NotDefEq -> false in memo_def_eq run a b)
  (* Lean infer_proj faithfully: base whnf's to `I args`; field type = ctor telescope with params and earlier fields instantiated by projections *)
  and infer_proj env ctx sn idx base tbase = let ty = whnf env tbase in let h, elims = peel ty in
    match (B.view h, Env.lookup env sn) with
    | B.Const (n, ls), Some (Decl.Inductive { n_params; n_indices; ctors; flags; has_projs; _ })
        when Name.equal n sn && (match flags with Some _ -> has_projs | None -> Array.length ctors = 1) ->
        if idx < 0 || not (all_args elims) then raise (TypeError "invalid projection")
        else begin let args = List.map unarg elims in if List.length args <> n_params + n_indices then
            raise (TypeError "projection type arity") else begin let cname = ctors.(0).ctor_name in match Env.lookup env cname with
            | Some (Decl.Constructor { levels; ind; ty = cty; _ }) when Name.equal ind sn ->
                let r0 = (match instantiate_levels cty levels ls with
                     | Some t -> t | None -> raise (TypeError "constructor level arity")) in
                let prop_ty = is_prop env ctx ty in
                (* P-3 purity: the ctor-type walk as tail-recursive jump loops — identical evaluation order:
                   each as_pi sees the r produced by the previous step; empty range = no steps *)
                let rec peel_params i r = if i >= n_params then r else
                  let _, _, cod = as_pi env r in peel_params (i + 1) (subst_bvar0 cod (List.nth args i)) in
                let r1 = peel_params 0 r0 in
                (* Lean instantiates EVERY peeled field with its projection (And.right infers
                   `a` not `b`), and gates each field check on has_loose_bvars of the codomain
                   (tc.cpp:251): ALL Lean locals are de Bruijn, so bean checks loose BVars OR FVars. *)
                let rec peel_fields i r = if i >= idx then r else let _, dom, cod = as_pi env r in
                  if prop_ty && (has_loose_bvars cod || has_fvar cod) && not (is_prop env ctx dom) then
                    raise (TypeError "invalid projection")
                  else peel_fields (i + 1) (subst_bvar0 cod (B.mk_proj sn i base)) in
                let r2 = peel_fields 0 r1 in
                let _, dom, _ = as_pi env r2 in if prop_ty && not (is_prop env ctx dom) then
                  raise (TypeError "projection extracts data from a Prop"); dom
            | _ -> raise (TypeError "unknown projection constructor") end end
    | _ -> raise (TypeError "projection from a non-structure type")

  (* ---- declaration checking: the only way a Decl enters an Env ---- *)
  let is_closed e = not (has_fvar e)
  (* Lean check_level: a declaration may only reference its own level params;
     checked inline during the generic traversal, no level set materialized *)
  let check_levels e allowed = let rec chk l = match B.level_view l with
          | B.LParam p when not (List.exists (Name.equal p) allowed) ->
              raise (TypeError "invalid reference to undefined universe level parameter")
          (* Lean's check_level walks the whole level tree, so a param smuggled inside a max
             or imax must be checked too (PLAN 440, bugs/def-undeclared-universe-imax) *)
          | B.LSucc x -> chk x | B.LMax (u, v) -> chk u; chk v | B.LIMax (u, v) -> chk u; chk v
          | _ -> () in ignore (Subst.transform (function
           | (B.Sort l, _) -> chk l; `Keep | (B.Const (_, ls), _) -> List.iter chk ls; `Keep | _ -> `Keep) e)
  (* Peel top-level Pi telescopes of whnf'd types: (domains, head, spine) *)
  let rec pi_chain env e acc = let h, elims = peel (whnf env e) in match (elims, B.view h) with
    | ([], B.Pi (_, dom, cod)) -> pi_chain env cod (dom :: acc) | _ -> (List.rev acc, h, elims)
  (* Lean's isProp for an inductive's kind: the final codomain of the whnf'd telescope must normalize to Sort 0 — never a syntactic match (#14613). *)
  let is_prop_kind env e = let _, h, elims = pi_chain env e [] in match (elims, B.view h) with
    | ([], B.Sort l) -> Level.is_zero l | _ -> false
  (* Prop-ness/subsingleton/K-target DERIVED, export flags ignored; subsingleton
     conservative (never grants). K-target = Lean init_K_target: a single nullary
     constructor of an inductive predicate — grants the K collapse in iota. *)
  (* ---- addInductive internals (faithful single-inductive port of Lean v4.29.1
     insert_inductive_fn): positivity, eliminator level, full recursor SYNTHESIS.
     Export `k`/`num*` metadata never grants acceptance: the kernel rebuilds each
     recursor type from its own telescope analysis and requires is_def_eq with
     the export. Mutual/nested blocks stay declined by the scanner (P2-C2/C3). *)
  let is_not_zero = Level.never_zero let has_occ name e = try
      ignore (Subst.transform (function (B.Const (n, _), _) when Name.equal n name -> raise Exit | _ -> `Keep) e); false
    with Exit -> true
  let same_var a b =
    match (B.view a, B.view b) with B.FVar (i, _, _), B.FVar (j, _, _) -> i = j | _ -> false
  let fv_id e = match B.view e with B.FVar (i, _, _) -> i | _ -> assert false
  (* Lean is_valid_ind_app: `I ps ix` with exact level args, LITERAL param vars, and index args that mention no declared inductive (lean#2125: such
     occurrences are unsound) *)
  let valid_ind env name np ni ivls ps t = let h, es = peel (whnf env t) in match B.view h with
    | B.Const (n, ls) -> Name.equal n name && all_args es && List.length es = np + ni
        && List.length ls = List.length ivls
        && List.for_all2 Level.eq ls (List.map Level.param ivls)
        && List.for_all2 same_var (List.map unarg (first_n np es)) ps
        && List.for_all (fun x -> not (has_occ name x)) (List.map unarg (drop_n np es)) | _ -> false
  (* Open a Pi telescope under instantiation: the first |ps| binders take the
     given param vars, the rest fresh FVars; doms come back with earlier binders already instantiated (Lean's local-ctx discipline, cf infer_proj). *)
  let open_telescope env e ps = let np = List.length ps in let rec go k e pdoms fields = match B.view (whnf env e) with
      | B.Pi (_, dom, cod) -> if k < np
          then go (k + 1) (subst_bvar0 cod (List.nth ps k)) (dom :: pdoms) fields
          else let v = mk_fvar (fresh_id ()) "x" dom in go (k + 1) (subst_bvar0 cod v) pdoms ((dom, v) :: fields)
      | _ -> (e, List.rev pdoms, List.rev fields) in go 0 e [] []
  (* The inductive's own telescope: (param doms, param vars, index doms, index
     vars, result level); guards keep malformed exports rejecting, not crashing *)
  let ind_telescope env (i : Decl.ind) = let np = i.n_params and ni = i.n_indices in
    let rec go k e pdoms ps idoms ix = if k = np + ni then match B.view (whnf env e) with
        | B.Sort l -> (pdoms, ps, idoms, ix, l) | _ -> raise (TypeError "inductive type not sort-valued")
      else match B.view (whnf env e) with
        | B.Pi (_, dom, cod) -> let v = mk_fvar (fresh_id ()) "p" dom in if k < np
            then go (k + 1) (subst_bvar0 cod v) (pdoms @ [dom]) (ps @ [v]) idoms ix
            else go (k + 1) (subst_bvar0 cod v) pdoms ps (idoms @ [dom]) (ix @ [v])
        | _ -> raise (TypeError "inductive type arity") in go 0 i.ty [] [] [] []
  (* Lean is_nested_inductive_app (inductive436.cpp:1011): an occurrence `C Ds`
     of a PREVIOUSLY declared inductive C is NESTED — legal, resolved by the flattening machinery — iff C's parametric args Ds mention a type being
     declared and carry no loose locals; anything else is a positivity violation *)
  let nested_ind env name t = let h, es = peel t in match B.view h with
    | B.Const (c, _) -> not (Name.equal c name) && all_args es
        && (match Env.lookup env c with
            | Some (Decl.Inductive { n_params = np; _ }) -> np <= List.length es
                && (let args = List.map unarg (first_n np es) in
                    if not (List.exists (fun a -> has_occ name a) args) then false
                    else if List.exists has_loose_bvars args then
                      raise (TypeError "nested inductive parameters cannot contain local variables")
                    else true) | _ -> false) | _ -> false
  (* Lean check_positivity fused with is_rec_argument: returns true iff the field is structurally recursive (its fully-Pi-opened type is a valid
     `I ps ix`) or a valid nested occurrence; every other occurrence of a declared inductive is rejected.
     P-441p (closes the PLAN-440 known gap): a leaf nested occurrence `C Ds` is NOT accepted on sight. Lean's
     `elim_nested_inductive_fn` (4.38 inductive.cpp:1147-1177) rewrites each ctor with `replace_all_nested`
     (occurrences replaced by an auxiliary family registered in `m_nested_aux`, deduped by STRUCTURAL equality,
     requeued until fixpoint) and `check_positivity` then runs on the flattened ctors' field domains — for a
     0-shared-param block the aux fields are exactly C's own field telescopes instantiated at `Ds`. Measured
     4.38 verdict: `Bad.mk : Fn Bad Prop -> Bad` rejects AT THE AUX: "arg #1 of '_nested.Fn_1.mk' has a non
     positive occurrence" (field `Bad -> Prop`). bean reproduces the verdict by descending positivity into
     C's instantiated field domains before accepting the occurrence. Termination = aux dedup (same (C, Ds) key
     reused, cf `is_equal(p.first, Iparams, true)`) plus a hard expansion budget as belt-and-braces. *)
  let rec positivity env imp name np ni ivls ps rlvl seen t = if not (has_occ name t) then false
    else (scan_nested env imp name np ni ivls ps rlvl seen t; let t = whnf env t in
      (* P-445 (corner-cases/vanishing-occurrence, official ACCEPT): an occurrence that whnf erases
         (beta-redex argument) makes the field NON-recursive — false, not a violation *)
      if not (has_occ name t) then false
      else match B.view t with
      | B.Pi (_, dom, cod) -> if has_occ name dom
          then raise (TypeError "constructor field has a non-positive occurrence")
          else positivity env imp name np ni ivls ps rlvl seen (subst_bvar0 cod (mk_fvar (fresh_id ()) "x" dom))
      | _ -> if valid_ind env name np ni ivls ps t then true
          else if nested_ind env name t
          then let h, es = peel t in match B.view h with
            | B.Const (c, us) -> descend_nested env imp name np ni ivls ps rlvl seen c (List.map unarg es) us; true
            | _ -> true
          else raise (TypeError "constructor field has a non-valid occurrence"))
  (* aux descent: expand `C Ds` like Lean's aux ctor — open C's ctor telescope with params at Ds, positivity-check
     every FIELD domain (the ctor result is the aux return: never positivity-checked, cf is_valid_ind_app(t, idx)).
     PART-450 family E (renovation/bad/105_NPImpTree, official rc=1 "impredicative types cannot have projections"):
     the aux copy carries hasProjections/isK from the NESTED inductive but the block's imp tag
     (elim_nested_inductive_fn:1122 `m_new_types[0].is_impredicative(), J_info.is_k(), J_info.has_projections()`)
     — init_projs_eta:595 rejects imp × projections; init_K_target:556-559/562 rejects a K aux copy in every
     shape (block-first tag mismatch, or K × multi-type aux block). *)
  and descend_nested env imp name np ni ivls ps rlvl seen c dargs us = match Env.lookup env c with
    | Some (Decl.Inductive { n_params = np'; ctors; ty = cty; levels = c_lvls; has_projs; is_k_target; _ }) ->
        if imp && has_projs then raise (TypeError "impredicative types cannot have projections");
        if is_k_target then raise (TypeError "auxiliary nested type cannot be K-like"); let ds = first_n np' dargs in
        (* P3.2.0-G leg 3 (part 445; corner-cases/nested-arg-under-var-head, official "unknown constant 'T'"):
           4.38 flattening builds the auxiliary family `C ds` BEFORE the block's types are registered; if the
           family's own TYPE mentions a declared type (param-dependent result: `Fam T : T -> Type`), the kernel
           hits unknown-constant during flattening. Families whose result is closed under the params
           (List/Array/Prod/Fn-at-full-params ...) instantiate to param-free kinds and pass. *)
        let kind = List.fold_left (fun r pv -> let _, _, cod = as_pi env r in subst_bvar0 cod pv) cty ds in
        if has_occ name kind then raise (TypeError ("auxiliary nested type '" ^ c ^ "' mentions the type being declared"))
        else if List.length seen > 1000 then raise (TypeError "nested positivity descent budget")
        (* P-453 cluster-universe law (inductive.cpp check_inductive_types:277-288: the nested-elimination AUX
           inductives join the block cluster and every member needs is_equivalent(sort_level, block result level);
           bugs/nested-in-prop-container official rc=1 "mutually defined inductive types must live in the same
           universe" — aux for the `Nonempty T` occurrence lives in Prop while T : Sort (succ …); calibration
           4.38.0-rc1: Prop-block + Nonempty occurrence ACCEPT, Type1-block + Nonempty occurrence REJECT,
           Type-block + List occurrence ACCEPT). kind = the aux family's instantiated return sort (cty opened at
           the occurrence args); instantiate C's level params at the occurrence's level args, then compare. *)
        else if not (match B.view (whnf env kind) with B.Sort kl -> List.length us = List.length c_lvls && Level.eq (List.fold_left2 (fun acc p x -> Level.subst_param acc p x) kl c_lvls us) rlvl | _ -> false) then raise (TypeError "mutually defined inductive types must live in the same universe")
        else if List.exists (fun (cn, ks) -> Name.equal cn c && List.length ks = List.length ds
                 && List.for_all2 (fun a b -> same a b) ks ds) seen then ()
        else let seen' = (c, ds) :: seen in
          Array.iter (fun (ctor : Decl.ctor) ->
            (* P-453: 4.38 flatten builds each aux ctor type as instantiate_lparams(J_cnstr_type, J_lparams,
               occurrence levels) BEFORE instantiating the term params (inductive.cpp:1110-1111). bean must see
               the same expr: a family ctor's generic level params (Array.mk `data : List.{u} α`) get the
               occurrence's level args (u := 0 for `@Array Syntax`), else the nested occurrence's levels stay
               free and the cluster comparison below misfires (Lean.Syntax in every full-prelude export). *)
            let _, _, flds = open_telescope env (List.fold_left2 (fun acc p x -> subst_level_param acc p x) ctor.ctor_type c_lvls us) ds in
            List.iter (fun (dom, _) ->
              (* 4.38 collects nested occurrences SYNTACTICALLY (replace_all_nested), including ones a whnf
                 would erase inside `let` values — scan before positivity, mirroring the collection order *)
              scan_nested env imp name np ni ivls ps rlvl seen' dom;
              ignore (positivity env imp name np ni ivls ps rlvl seen' dom)) flds
          ) ctors
    | _ -> ()
  (* Part 445: syntactic nested-occurrence walk mirroring Lean's replace_all_nested collection (NOT
     whnf-driven): every occurrence `C Ds` — head a previously-declared inductive with ≥1 param, saturated,
     param args mentioning the declared type, no loose locals — descends through descend_nested, where the
     aux-kind check runs; every App/Pi/Let/Lam/Proj subterm is walked too. *)
  and scan_nested env imp name np ni ivls ps rlvl seen t =
    (let h, es = peel t in match B.view h with
      | B.Const (c, us) when not (Name.equal c name) && all_args es -> begin
          match Env.lookup env c with
          | Some (Decl.Inductive { n_params = np'; _ }) when np' > 0 && np' <= List.length es ->
              let dargs = List.map unarg es in let ds = first_n np' dargs in
              if List.exists (fun a -> has_occ name a) ds && not (List.exists has_loose_bvars ds)
              then descend_nested env imp name np ni ivls ps rlvl seen c dargs us
          | _ -> () end
      | _ -> ());
    match B.view t with
    | B.App (f, a) -> scan_nested env imp name np ni ivls ps rlvl seen f; scan_nested env imp name np ni ivls ps rlvl seen a
    | B.Lam (_, _, b) -> scan_nested env imp name np ni ivls ps rlvl seen b
    | B.Pi (_, d, b) -> scan_nested env imp name np ni ivls ps rlvl seen d; scan_nested env imp name np ni ivls ps rlvl seen b
    | B.Let (_, _, v, b) -> scan_nested env imp name np ni ivls ps rlvl seen v; scan_nested env imp name np ni ivls ps rlvl seen b
    | B.Proj (_, _, s) -> scan_nested env imp name np ni ivls ps rlvl seen s
    | _ -> ()
  (* The ONE constructor of Inductive records (add_checked/add_block): every special-case flag DERIVED — Prop-ness, ctor field counts (arity minus
     n_params, Lean declare_constructors), subsingleton, K-target, and is_rec (a ctor field occurrence of the inductive — blocks structure-eta, cf.
     Lean is_structure_like) *)
  (* Declared-flag path (lean4#16595): each flag is CHECKED against the admissibility rules Lean's
     add_inductive_fn enforces (kernel/inductive.cpp: init_projs_eta, init_K_target, check_large_elim and
     the impredicativity gates) and then USED. A flag may always be off; an inadmissible one rejects. *)
  let derive_inductive env name mutual (i : Decl.ind) =
    (* P3.2.0-G leg 3 (part 445; corner-cases/nested-arg-names-ctor, official "unknown constant 'T.base'"):
       4.38 checks a block's CONSTRUCTOR types before the constructors are declared — a constructor type
       referencing a constructor constant of the same block (`mk : Phantom T T.base -> T`) rejects. *)
    let cnames = Array.map (fun (c : Decl.ctor) -> c.ctor_name) i.ctors in
    let rec refs_ctor e = match B.view e with
      | B.Const (n, _) -> Array.exists (fun cn -> Name.equal cn n) cnames
      | B.App (f, a) -> refs_ctor f || refs_ctor a
      | B.Lam (_, _, b) -> refs_ctor b
      | B.Pi (_, d, b) -> refs_ctor d || refs_ctor b
      | B.Let (_, _, v, b) -> refs_ctor v || refs_ctor b
      | B.Proj (_, _, s) -> refs_ctor s
      | _ -> false in
    Array.iter (fun (c : Decl.ctor) -> if refs_ctor c.ctor_type then raise (TypeError
      ("constructor '" ^ c.ctor_name ^ "' refers to a constructor of the type being declared"))) i.ctors;
    let is_prop = is_prop_kind env i.ty in
    let _, ps, _, _, result = ind_telescope env i in let ctors = Array.map
        (fun (c : Decl.ctor) -> let _, _, flds = open_telescope env c.ctor_type ps in
          { c with n_fields = List.length flds }) i.ctors in let is_rec = Array.exists
        (fun (c : Decl.ctor) -> let _, _, flds = open_telescope env c.ctor_type ps in
          List.exists (fun (dom, _) -> has_occ name dom) flds) i.ctors in
    let nc = Array.length ctors in
    let base = { i with ctors ; is_prop ; is_rec ; subsingleton = is_prop && nc <= 1
      ; is_k_target = is_prop && nc = 1 && ctors.(0).n_fields = 0
      ; has_projs = nc = 1 && i.n_indices = 0 ; has_eta = nc = 1 && i.n_indices = 0 && not is_rec } in
    match i.flags with
    | None -> base
    | Some (imp, ik, projs, eta, large) ->
        if imp && not is_prop then
          raise (TypeError "inductive datatype marked as impredicative must always live in Prop");
        let hp, he =
          if not projs then (if eta then raise (TypeError "type cannot have eta with no projections")
            else false, false)
          else if nc <> 1 then raise (TypeError "type cannot have projections: it doesn't have exactly one constructor")
          else if i.n_indices <> 0 then raise (TypeError "types cannot have projections: it has indices")
          else if imp then raise (TypeError "impredicative types cannot have projections")
          else if eta && is_rec then raise (TypeError "recursive types cannot be eta-expandable")
          else true, eta in
        if ik then begin
          if mutual then raise (TypeError "type is incorrectly marked as K-like: mutual types cannot be K-like");
          if not is_prop then raise (TypeError "type is incorrectly marked as K-like: It doesn't always live in Prop");
          if nc <> 1 then raise (TypeError "type is incorrectly marked as K-like: It does not have exactly 1 constructor");
          if ctors.(0).n_fields <> 0 then raise (TypeError "type is incorrectly marked as K-like: Its constructor has arguments")
        end;
        if large then begin
          if imp then raise (TypeError "type is incorrectly marked as having large elimination: impredicative types only eliminate to Prop");
          if not (is_not_zero result) then
            if mutual then
              raise (TypeError "type is incorrectly marked as having large elimination: mutually recursive inductive predicates only eliminate to Prop")
            else if nc = 1 && not (he || ik) then
              raise (TypeError "type is incorrectly marked as having large elimination: It can live in Prop and has one constructor, but is neither a K-like type or eta-expandable")
            else if nc > 1 then
              raise (TypeError "type is incorrectly marked as having large elimination: It can live in Prop but has more than one constructor")
        end;
        { base with imp ; large_elim = large ; is_k_target = ik ; has_projs = hp ; has_eta = he }
  (* Lean init_elim_level. 3.1.0 derived (4.36): the motive lands in Prop only for a multi-ctor
     inductive predicate, or a single-ctor predicate whose data fields are recoverable from the return
     args (Coq's non-uniform params). Otherwise a fresh level param: u, u_1, u_2, ... avoiding the
     inductive's. 3.2.0 (4.38 inductive.cpp:537): the motive level is the declared hasLargeElim flag
     itself — zero motive without it, a fresh param with it (validated admissible by derive) (PLAN 441). *)
  let eliminator env (i : Decl.ind) result = let nc = Array.length i.ctors in
    if i.flags <> None then if i.large_elim then `Param else `Zero
    else if is_not_zero result || nc = 0 then `Param else if nc > 1 then `Zero else begin
      (* one constructor: every field whose type lives above Prop must occur literally in the RETURN application (Lean's non-uniform-param check).
         Lean shares ONE local-context telescope between the ctor fields and the return application; FVar identity is meaningless across telescope
         calls, so the fields here come from the same open_telescope as tail. *)
      let _, ps, _, _, _ = ind_telescope env i in let tail, _, flds = open_telescope env i.ctors.(0).ctor_type ps in
      let _, elims = peel (whnf env tail) in let args = if all_args elims then List.map unarg elims else [] in
      let ok = List.for_all (fun (dom, v) ->
            Level.is_zero (as_sort env (infer env false [] dom)) || List.exists (same_var v) args) flds in
      if ok then `Param else `Zero
    end let elim_param_name levels = let rec go n =
      let nm = if n = 0 then "u" else Printf.sprintf "u_%d" n in
      if List.exists (Name.equal nm) levels then go (n + 1) else nm in go 0
  (* Full recursor synthesis (Lean mk_rec_infos + declare_recursors): motive = indices → major argument → Sort elim; each minor = ctor fields → IHs →
     motive applied to the RETURN indices and the ctor application; the IH for a
     recursive field u is xs → motive ix (u xs), ix being what u's own type determines. rec_ty = params → motive → minors → indices → major →
     motive indices major — all from kernel-derived telescope data. *)
  let synth_recursor env ind (i : Decl.ind) : Decl.rec_ =
    let np = i.n_params and ni = i.n_indices and ivls = i.levels in let ilvls = List.map Level.param ivls in
    let pdoms, ps, idoms, ixs, result = ind_telescope env i in
    let cdatas = Array.map (fun (c : Decl.ctor) -> open_telescope env c.ctor_type ps) i.ctors in
    let mot = mk_fvar (fresh_id ()) "motive" (B.mk_sort Level.zero) in
    (* the embedded type is never observed: every occurrence of `mot` is abstracted by the motive binder before rec_ty closes *)
    (* IH type for one recursive field: open its Pi chain with fresh vars, then close xs innermost-out; doms only mention still-open outer vars *)
    let field_ih dom v =
      (* P-3 purity: Pi-chain peel threaded as values — head-cons doms/ids == List.rev of the old append
         order at the fold; same fresh_id order, same whnf/peel evaluation points, same raise on failure *)
      let rec go doms ids dref app =
        match B.view (whnf env dref) with
        | B.Pi _ -> let _, d, cod = as_pi env dref in let id = fresh_id () in let x = mk_fvar id "y" d in
            go (d :: doms) (id :: ids) (subst_bvar0 cod x) (B.mk_app app x)
        | _ -> let h, es = peel (whnf env dref) in match B.view h with
            | B.Const (n, _) when Name.equal n ind && all_args es && List.length es = np + ni ->
                let ix = List.map unarg (drop_n np es) in List.fold_left2
                  (fun acc id d -> B.mk_pi "y" d (abstract_fvar acc id))
                  (mk_apps mot (ix @ [app])) ids doms
            | _ -> raise (TypeError "recursor field is not a valid recursive occurrence") in
      go [] [] dom v in
    (* per-ctor: minor type + derived recursive field indices *)
    let cinfo = Array.map2
        (fun (c : Decl.ctor) (h, _, flds) -> let _, hargs = peel (whnf env h) in
          if not (all_args hargs) then raise (TypeError "constructor result mismatch");
          let capp = mk_apps mot (List.map unarg (drop_n np hargs)
               @ [mk_apps (B.mk_const c.ctor_name ilvls) (ps @ List.map snd flds)]) in
          let ft = List.map (fun (dom, v) -> (dom, v, positivity env i.imp ind np ni ivls ps result [] dom)) flds in let rf =
            List.init (List.length ft) (fun k -> k) |> List.filter (fun k -> let _, _, r = List.nth ft k in r) in
          let minor_ty = let t = List.fold_left
                (fun acc (dom, v, r) -> if r then B.mk_pi "ih" (field_ih dom v) acc else acc)
                capp (List.rev (List.filter (fun (_, _, r) -> r) ft)) in List.fold_left
              (fun acc (dom, v, _) -> B.mk_pi "x" dom (abstract_fvar acc (fv_id v))) t (List.rev ft) in
          (minor_ty, rf) ) i.ctors cdatas in let major_ty = mk_apps (B.mk_const ind ilvls) (ps @ ixs) in
    let major = mk_fvar (fresh_id ()) "t" major_ty in
    (* motive: its OWN index binders → its own major binder → Sort elim. The indices are re-bound (Lean re-opens them inside C's type), so C is self-
       contained apart from the still-open param vars. *)
    let elim_z = eliminator env i result in let elim_lv, rec_lvls = match elim_z with
      | `Zero -> (Level.zero, ivls) | `Param ->
          (* Lean init_elim_level + get_rec_lparams: fresh "u"/"u_1"/… (collision- checked against the inductive's own names) prepended to the level
             list ONLY when the motive may land above Prop *)
          let nm = elim_param_name ivls in (Level.param nm, nm :: ivls) in
    let _, _, iflds = open_telescope env i.ty ps in let c_ty = List.fold_left
        (fun acc (d, v) -> B.mk_pi "i" d (abstract_fvar acc (fv_id v)))
        (B.mk_pi "t" (mk_apps (B.mk_const ind ilvls) (ps @ List.map snd iflds)) (B.mk_sort elim_lv))
        (List.rev iflds) in
    (* close the telescope innermost-out: every dom only references binders
     * that are still open at its wrap, so abstract_fvar catches all occurrences *)
    let rec_ty =
      let t = B.mk_pi "t" major_ty (abstract_fvar (mk_apps mot (ixs @ [major])) (fv_id major)) in let t =
        List.fold_left (fun acc (d, v) -> B.mk_pi "i" d (abstract_fvar acc (fv_id v))) t
          (List.rev (List.combine idoms ixs)) in
      let t = List.fold_left (fun acc (mt, _) -> B.mk_pi "h" mt acc) t (List.rev (Array.to_list cinfo)) in
      let t = B.mk_pi "motive" c_ty (abstract_fvar t (fv_id mot)) in
      List.fold_left (fun acc (d, v) -> B.mk_pi "p" d (abstract_fvar acc (fv_id v))) t
        (List.rev (List.combine pdoms ps)) in
    { levels = rec_lvls; ty = rec_ty; ind; n_params = np; rec_fields = Array.map snd cinfo
    ; n_motives = 1; n_minors = 0; n_indices = ni; flat_rules = [||] }
  (* Lean check_recursors (kernel/inductive.cpp @ v4.36, post add_inductive_fn): (1) the recursor type is well typed; (2) EVERY computation rule is
     type-preserving — reducing the recursor applied to a constructor yields a reduct whose type is defeq to that of the unreduced application. bean
     replicates both checks using the export's rule RHS as the reduct, so bean's
     re-verification is strictly stronger than what Lean performs.
     PART-450 family F supersedes the part-388 blanket "never over an indexed inductive" ruling: the pinned 4.38 replay (Lean/Replay.lean
     checkPostponedRecursors) REBUILDS each recursor from the inductive declaration (declare_recursors, inductive.cpp:807 stores m_nindices[d_idx])
     and requires the stored ConstantInfo to EQUAL the built one ("Invalid recursor X"). Measured on other/nested-binder-index (official rc=0):
     Reach (numParams=1, numIndices=1, 2 ctors, nested occurrence) exports Reach.rec numIndices=1 numMotives=2 numMinors=3 and the
     nested-elimination aux recursor Reach.rec_1 numIndices=0 numMotives=2 numMinors=3 — both legitimate 4.38 shapes. Mutations
     numIndices 1->2, numMotives 2->3, numMinors 3->2, aux numIndices 0->1 are all official rc=1 "Invalid recursor" (p450 m1-m4). bean's mirror:
     a primary-name recursor (X.rec) must carry the member's own index count; auxiliary recursors (X.rec_<digits>, scanner-gated) are index-free. *)
  let derive_flat env n (r : Decl.rec_) (i : Decl.ind) =
    if r.n_params <> i.n_params then raise (TypeError "recursor arity mismatch")
    else begin (* PART-450 family B: `rules:[]` is the 4.38 DERIVED-flat form (export carries type +
      telescope + motives; iota bodies are kernel-generated) — the rule loop below is vacuous and the
      certificate stays type-well-formed + levels + telescope arity + motive-distinctness. *)
      let _, ps, _, _, result = ind_telescope env i in let rec_lvls = match eliminator env i result with
        | `Zero -> i.levels | `Param -> let nm = elim_param_name i.levels in nm :: i.levels in
      if not (List.equal Name.equal rec_lvls r.levels) then raise (TypeError "recursor level parameter mismatch")
      else begin
        check_levels r.ty r.levels; ignore (infer env false [] r.ty); (* Lean (1): the recursor type is well typed *)
        let doms, _, _ = pi_chain env r.ty [] in let nmin = List.length doms - i.n_params - r.n_motives - 1 in
        (* PART-450 family F gate: mirror Replay.lean checkPostponedRecursors — the stored ConstantInfo must EQUAL the kernel-built one.
           The built telescope is params+motives+minors+indices+major, so the exported layout fields must partition the type's binder count
           exactly, and the index count must match the member (primary X.rec) or vanish (auxiliary X.rec_<digits>, the nested-elimination recursor). *)
        if List.length doms <> i.n_params + r.n_motives + r.n_minors + r.n_indices + 1 || (if Name.equal n (r.ind ^ ".rec") then r.n_indices <> i.n_indices else r.n_indices <> 0)
          || nmin < 0 then raise (TypeError ("Invalid recursor " ^ n)) else begin
          (* P3.2.0-G leg 3 (part 445; corner-cases/nested-duplicate-aux, official "Invalid inductive type MdNest"):
             flattening dedups auxiliary families by STRUCTURAL equality, so no Lean-generated flat layout can
             record two identical motives; a duplicate (`motive_2 = motive_3 = List MdNest` over two identical
             fields) contradicts the regenerated block and rejects. *)
          (* PART-450 family C (nested-via-second-mutual, official rc=0): the raw pi_chain doms are OPEN —
             a parametric recursor's deeper motive/major doms carry dangling de Bruijn indices, and whnf'ing
             the major dom at ctx=[] explodes with a spurious "unbound de Bruijn index" (false reject). Lean
             opens the telescope with instantiation before iota validation (add_inductive_fn rec_info); bean
             opens it once via open_go and runs motive-distinctness and the major peel on the SUBSTITUTED doms. *)
          (* open the recursor telescope once: param slots take the inductive's own param vars; motives and minors become FVars (shared lhs/reduct) *)
          (* P-3 purity: the telescope open threaded as values — append-order args/doms preserved exactly
             (args @ [v] each step), same as_pi/fresh_id evaluation order; e is the major-Pi tail *)
          let rec open_go k e args ds = if k > i.n_params + r.n_motives + nmin - 1 then (ds, e, args) else let _, dom, cod = as_pi env e in
            let v = if k < i.n_params then List.nth ps k else mk_fvar (fresh_id ()) "m" dom in
            open_go (k + 1) (subst_bvar0 cod v) (args @ [v]) (ds @ [dom]) in
          let (odoms, e_maj, args) = open_go 0 r.ty [] [] in let lvls = List.map Level.param rec_lvls in
          let mdoms = first_n r.n_motives (drop_n i.n_params odoms) in
          (for a = 0 to List.length mdoms - 1 do for b = a + 1 to List.length mdoms - 1 do if same (List.nth mdoms a) (List.nth mdoms b) then raise (TypeError "flat recursor motives repeat: flattened auxiliary types must be distinct")
           done done);
          let _, dmaj, _ = as_pi env e_maj in let mh, melims = peel (whnf env dmaj) in
          Array.iter (fun (cn, nf, rhs) -> check_levels rhs r.levels; match (B.view mh, Env.lookup env cn) with
            | (B.Const (v, mls), Some (Decl.Constructor { ind = cind; ty = cty; levels = clv; _ }))
                when all_args melims && Name.equal cind v && List.length mls = List.length clv -> begin
                let vargs = List.map unarg melims in
                (* open the ctor AT the levels its type was instantiated to in this block (the major domain shows them); the export's rule
                   binder doms use those concrete levels *)
                match instantiate_levels cty clv mls with
                | None -> raise (TypeError "flat recursor constructor level mismatch") | Some cty' ->
                let _, _, flds = open_telescope env cty' vargs in
                if List.length flds <> nf then raise (TypeError "flat recursor rule field mismatch")
                else begin
                  let intro = mk_apps (B.mk_const cn mls) (vargs @ List.map snd flds) in
                  let lhs = mk_apps (B.mk_const n lvls) (args @ [intro]) in
                  match instantiate_levels rhs r.levels lvls with
                  | None -> raise (TypeError "flat recursor level arity mismatch") | Some rhs' ->
                      let reduct = mk_apps rhs' (args @ List.map snd flds) in
                      if not (is_def_eq env (infer env false [] reduct) (infer env false [] lhs)) then raise (TypeError
                          ("flat recursor computation rule for '" ^ cn ^ "' is not type-preserving")) end end
            | _ -> raise (TypeError "flat recursor rule outside the major constructor set")) r.flat_rules;
          (* array rule: frozen array via Array.init — same value as the old Array.make (immutable [] shared) *)
              Decl.Recursor { r with n_minors = nmin; rec_fields = Array.init (Array.length i.ctors) (fun _ -> []) }
        end end end
  (* The gate for exported recursors, replacing any metadata check: rebuild the
     kernel's own recursor type and require is_def_eq against the export, plus
     the exact derived level-parameter list. The ONLY way a recursor enters. *)
  (* α-rename level parameters by POSITION. Substituting one after another aliases when the two
     lists are a permutation of each other: after `u -> v` the occurrences that were already `v` cannot be
     told apart from the ones just renamed, and the next substitution rewrites both. So the rename goes
     through fresh intermediates that collide with neither list — the same collision-checked generator
     `eliminator` uses to invent its own elim level name. *)
  let rec fresh_level_names avoid = function
    | 0 -> [] | k -> let nm = elim_param_name avoid in nm :: fresh_level_names (nm :: avoid) (k - 1)
  let rename_level_params from_ to_ ty =
    let fs = fresh_level_names (from_ @ to_) (List.length from_) in
    let t = List.fold_left2 (fun acc a f -> subst_level_param acc a (Level.param f)) ty from_ fs in
    List.fold_left2 (fun acc f b -> subst_level_param acc f (Level.param b)) t fs to_
  let derive_recursor env n d = match d with
    | Decl.Recursor r -> begin match Env.lookup env r.ind with
        | Some (Decl.Inductive i) -> if r.n_motives > 1 then derive_flat env n r i
          else begin let s = synth_recursor env r.ind i in
            (* Lean's check_recursors states the level-parameter count as a fact about the declaration
               ("incorrect number of universe levels parameters for 'I.rec', #1 expected, #2 provided"). bean
               has both lists, so it asks that first: a count disagreement is a certified defect in the export,
               whereas a defeq failure between differently-levelled types proves only that bean cannot compare
               them, which is the honest abstention. Same order the flat path already uses (kernel.ml:994). *)
            if List.length s.levels <> List.length r.levels then raise (TypeError ("recursor level parameter count mismatch for '" ^ n ^ "': #" ^ string_of_int (List.length s.levels) ^ " expected, #"
                ^ string_of_int (List.length r.levels) ^ " provided"))
            (* A declaration's universe-parameter NAMES belong to the declaration: Lean's own recursor has
               whatever name the file gives its `levelParams`, and bean's `eliminator` invents one. Comparing
               the two by name makes bean abstain on its own naming, so compare by POSITION: rename bean's
               parameters onto the export's, in order, then compare the types. `levels` and `ty` are renamed
               together, and what is installed is bean's shape under the export's names, so every later
               `I.rec <levels>` in the same file resolves against the file. *)
            else let ty_r = rename_level_params s.levels r.levels s.ty in
            (* CANDIDATE (divergence #8, PLAN part 273). Ground truth measured 2026-12-09 with the arena
               reference at its official envelope: on `bad/bugs/rec-type-proof-irrel` the truncated export
               (inductive + its recursor, theorem removed) gives `leanchecker --from-export` rc=1 with
               "Invalid recursor Q.rec", and the full export rc=1 at the theorem. Lean treats a recursor whose
               declared type is not the one its kernel derives as a defect in the export; bean detecting the
               same mismatch and calling it an abstention is the divergence (bean 0.02 s / 6.8 MB, mean the
               same — no resource excuse). Lean's message shape is kept. *)
            if not (is_def_eq env ty_r r.ty) then raise (TypeError
                ("invalid recursor " ^ n))
            else Decl.Recursor { s with levels = r.levels; ty = ty_r } end
        | _ -> raise (TypeError "recursor without inductive") end | _ -> d

  (* Lean rejects a declaration listing the same universe parameter twice *)
  let no_dup_levels ls =
    if List.length (List.sort_uniq Name.compare ls) <> List.length ls then
      raise (TypeError "duplicate level parameter")
  (* Lean's check_constructors for one constructor, named so an inductive BLOCK can apply it at the point the
     export states its constructors — before any recursor is re-derived. Lean's own order in
     kernel/inductive.cpp add_inductive_fn is: validate the block's types and constructors, then its recursors.
     No wf here: check_decl still runs the full well-typedness check on the final env; what this ordering buys
     is that a defective exported constructor is rejected on bean's own evidence instead of surfacing later as a
     recursor-synthesis abstention. *)
  let check_ctor_shape env d = match d with
    | Decl.Constructor { levels; ind; ty; n_fields; _ } -> (match Env.lookup env ind with
         | Some (Decl.Inductive i) ->
             if not (List.equal Name.equal levels i.levels) then
               raise (TypeError "constructor level parameters mismatch");
             let pdoms, ps, _, _, result = ind_telescope env i in
             let h, cpdoms, flds = open_telescope env ty ps in
             if List.length pdoms <> i.n_params || List.length cpdoms <> i.n_params || List.length flds <> n_fields
             then raise (TypeError "constructor arity mismatch") else begin List.iter2
                 (fun a b -> if not (is_def_eq env a b) then raise (TypeError "constructor parameter mismatch"))
                 pdoms cpdoms; let imp_field_ok = match i.flags with
                     Some (imp, _, _, _, _) -> imp (* 4.38: an impredicative type admits any field sort *)
                   | None -> Level.is_zero result (* 4.36: inductive predicates admit any field sort *) in
                 List.iter (fun (dom, _) -> if
                     not (Level.leq (as_sort env (infer env false [] dom)) result || imp_field_ok) then
                     raise (TypeError "constructor field universe level too big");
                   ignore (positivity env (match i.flags with Some (imp, _, _, _, _) -> imp | None -> false) ind i.n_params i.n_indices i.levels ps result [] dom)) flds;
               if not (valid_ind env ind i.n_params i.n_indices i.levels ps h) then
                 raise (TypeError "constructor result mismatch") end
         | _ -> raise (TypeError "constructor without inductive"))
    | _ -> ()
  let check_decl env d : unit =
    (* TYPE well-formed = closed + own unique level params + sort-of-sort *)
    let wf ty levels =
      if not (is_closed ty) then raise (TypeError "open declaration");
      no_dup_levels levels;
      check_levels ty levels; as_sort env (infer env false [] ty) in
    (* body: level-checked, inferred, and defeq-verified against the type *)
    let body_checked levels ty body =
      if not (is_closed body) then raise (TypeError "open declaration");
      check_levels body levels;
      if not (is_def_eq env (infer env false [] body) ty) then raise (TypeError "body type mismatch") in match d with
    | Decl.Axiom { levels; ty; _ } -> ignore (wf ty levels) | Decl.Quot { levels; ty; _ } -> ignore (wf ty levels)
    | Decl.Constructor { levels; ty; _ } -> ignore (wf ty levels); check_ctor_shape env d
    | Decl.Theorem { levels; ty; body; _ } ->
        (* theorem propositions must have sort Prop (arena nonPropThm fixture) *)
        let l = wf ty levels in if not (Level.leq l Level.zero && Level.leq Level.zero l) then
          raise (TypeError "theorem outside Prop"); body_checked levels ty body
    | Decl.Definition { levels; ty; body; _ } | Decl.Opaque { levels; ty; body; _ } ->
        ignore (wf ty levels); body_checked levels ty body
    | Decl.Inductive { levels; ty; ctors; is_prop; is_k_target; n_params; n_indices; _ } ->
        if is_k_target && not is_prop then raise (TypeError "K-target outside Prop");
        ignore (wf ty levels); (* the inductive type must be exactly params+indices Pi binders over a
           bare Sort (Lean: "final result must be a sort") *)
        (let doms, h, es = pi_chain env ty [] in if List.length doms <> n_params + n_indices || es <> [] then
           raise (TypeError "inductive type arity");
         match B.view h with B.Sort _ -> () | _ -> raise (TypeError "inductive type not sort-valued"));
        (* ctor names distinct: the kernel env has exactly one slot per name *)
        ignore (Array.fold_left (fun s (c : Decl.ctor) ->
               if List.mem c.ctor_name s then raise (TypeError "duplicate constructor");
               ignore (wf c.ctor_type levels); c.ctor_name :: s) [] ctors)
    | Decl.Recursor { levels; ty; ind; rec_fields; _ } -> ignore (wf ty levels); (match Env.lookup env ind with
         | Some (Decl.Inductive i) -> if Array.length rec_fields <> Array.length i.ctors then
               raise (TypeError "recursor/constructor mismatch") else Array.iteri (fun j rf -> List.iter
                     (fun f -> if f < 0 || f >= i.ctors.(j).n_fields then raise (TypeError "recursive field out of range"))
                     rf) rec_fields
         | _ -> raise (TypeError "recursor without inductive"))
  (* Lean hardcodes the four primitive quotient constants' types (Init.Quot); the canonical
     towers below mirror the 4.36 kernel so an export cannot lie about quot types (fix 2). *)
  let canon_quot fmt kind lv =
    let z = B.mk_zero_level () in
    let rel = B.mk_pi "a" (B.mk_bvar 0) (B.mk_pi "a" (B.mk_bvar 1) (B.mk_sort z)) in
    (* the Quot primitive's result sort is a Lean-version fact: 4.36 declares `Sort u`
       (quot.cpp@v4.36:66), 4.38 declares `Sort (max 1 u)` (quot.cpp@v4.38:67, lean4#15023).
       The export's format version selects the primitive to demand (PLAN 441). *)
    match kind, lv with
    | "type", [u] -> let quot_sort = if fmt >= "3.2"
        then Level.max (Level.succ Level.zero) (Level.param u) (* the SAME canonical rebuild the export
           levels go through (bean_scanner add_level uses K.Level.max) — level_eq is structural on
           canonically built levels, and canonically built means THROUGH this module *)
        else Level.param u in
      B.mk_pi "α" (B.mk_sort (Level.param u)) (B.mk_pi "r" rel (B.mk_sort quot_sort))
    | "ctor", [u] -> B.mk_pi "α" (B.mk_sort (B.mk_param_level u))
        (B.mk_pi "r" rel (B.mk_pi "a" (B.mk_bvar 1)
          (B.mk_app (B.mk_app (B.mk_const "Quot" [B.mk_param_level u]) (B.mk_bvar 2)) (B.mk_bvar 1))))
    | "lift", [u; v] -> B.mk_pi "α" (B.mk_sort (B.mk_param_level u))
        (B.mk_pi "r" rel (B.mk_pi "β" (B.mk_sort (B.mk_param_level v))
          (B.mk_pi "f" (B.mk_pi "a" (B.mk_bvar 2) (B.mk_bvar 1))
            (B.mk_pi "h" (B.mk_pi "a" (B.mk_bvar 3) (B.mk_pi "b" (B.mk_bvar 4)
              (B.mk_pi "p" (B.mk_app (B.mk_app (B.mk_bvar 4) (B.mk_bvar 1)) (B.mk_bvar 0))
                (B.mk_app (B.mk_app (B.mk_app (B.mk_const "Eq" [B.mk_param_level v]) (B.mk_bvar 4))
                  (B.mk_app (B.mk_bvar 3) (B.mk_bvar 2))) (B.mk_app (B.mk_bvar 3) (B.mk_bvar 1))))))
            (B.mk_pi "q" (B.mk_app (B.mk_app (B.mk_const "Quot" [B.mk_param_level u]) (B.mk_bvar 4))
              (B.mk_bvar 3)) (B.mk_bvar 3))))))
    | "ind", [u] -> B.mk_pi "α" (B.mk_sort (B.mk_param_level u))
        (B.mk_pi "r" rel (B.mk_pi "β"
          (B.mk_pi "a" (B.mk_app (B.mk_app (B.mk_const "Quot" [B.mk_param_level u]) (B.mk_bvar 1))
            (B.mk_bvar 0)) (B.mk_sort z))
          (B.mk_pi "mk" (B.mk_pi "a" (B.mk_bvar 2)
            (B.mk_app (B.mk_bvar 1) (B.mk_app (B.mk_app
              (B.mk_app (B.mk_const "Quot.mk" [B.mk_param_level u]) (B.mk_bvar 3)) (B.mk_bvar 2))
              (B.mk_bvar 0))))
            (B.mk_pi "q" (B.mk_app (B.mk_app (B.mk_const "Quot" [B.mk_param_level u]) (B.mk_bvar 3))
              (B.mk_bvar 2)) (B.mk_app (B.mk_bvar 2) (B.mk_bvar 0))))))
    | _, _ -> raise (TypeError "quot level parameters do not match the primitive")
  let check_quot fmt kind lv ty =
    if not (same (canon_quot fmt kind lv) ty) then raise (TypeError
      ("quot record type does not match the primitive (fmt=" ^ fmt ^ " kind=" ^ kind ^ ")"))
  (* Checked add — the only way a Decl enters an Env, and the only place derived
     (never export-trusted) records are built. Ordinary decls check WITHOUT themselves (014_selfProof pins this); inductives/recursors use the
     insert-first path (Lean's addInductive). *)
  let add_checked env n d = match d with
    | Decl.Inductive i -> let env1 = Env.add env n d in
        let d' = Decl.Inductive (derive_inductive env1 n false i) in check_decl env1 d'; Env.add env1 n d'
    | Decl.Recursor _ -> let d' = derive_recursor env n d in check_decl env d'; Env.add env n d'
    | _ -> check_decl env d; Env.add env n d
  (* Lean check_uniform_ind_occs (inductive.cpp @4.38:118-146; runs in the environment::add_inductive preamble before every structural
     check): each SYNTACTIC occurrence of a type being declared inside a constructor type must apply it to exactly the enclosing parameter
     binders (de Bruijn offset-1-i) at the declaration's own levels; an exact application spine is checked and its children skipped, an
     over-applied spine descends (index arguments get checked), so head-atom subterms of a saturated spine are never re-visited. Measured:
     corner-cases/nested-nonuniform-param official rc=1 "invalid occurrence of datatype 'E' being declared: it must be applied to the
     parameters and universe levels of the mutual declaration" — bean had only rejected that fixture by the accidental part-388 flat-recursor
     gate, which PART-450 families B/C supersede for official rc=0 shapes, so the uniformity guard must be bean's own. *)
  let check_uniform items : unit =
    let ind = List.filter_map (fun (n, d) -> match d with Decl.Inductive i -> Some (n, i) | _ -> None) items in
    let names = List.map fst ind in let np = match ind with (_, i) :: _ -> i.n_params | _ -> 0 in
    let rec spine e n a = match B.view e with B.App (f, x) -> spine f (n + 1) (x :: a) | v -> (v, n, a) in
    let rec chk t d lv = let rec args_ok i a = a = [] || (match B.view (List.hd a) with B.BVar k -> k = d - 1 - i && args_ok (i + 1) (List.tl a) | _ -> false) in
      match spine t 0 [] with
      | (B.Const (c, cls), n, a) when List.mem c names && n <= np -> if n <> np || d < np || not (List.equal B.level_eq cls lv)
          || not (args_ok 0 a) then raise (TypeError ("invalid occurrence of datatype '" ^ c ^ "' being declared: it must be applied to the parameters and universe levels of the mutual declaration"))
      | _ -> match B.view t with
          | B.Pi (_, ty, co) -> chk ty d lv; chk co (d + 1) lv | B.Lam (_, ty, bd) -> chk ty d lv; chk bd (d + 1) lv
          | B.Let (_, ty, v, b) -> chk ty d lv; chk v d lv; chk b (d + 1) lv | B.Proj (_, _, s) -> chk s d lv | B.App (f, a) -> chk f d lv; chk a d lv | _ -> () in
    List.iter (fun (_, d) -> match d with Decl.Constructor { ty = ct; levels = clv; _ } -> chk ct 0 (List.map Level.param clv) | _ -> ()) items
  (* Mutual block (lean4export emits types+ctors+recs together): insert all, derive, then check — mutual ctor types mention their peers. *)
  let add_block env items =
    check_uniform items; let env1 = List.fold_left (fun e (n, d) -> Env.add e n d) env items in
    (* Lean 4.38 add_inductive_fn::check_inductive_types (inductive.cpp:325-337): per-block gates run
       before any structural flag validation — each member's result universe must be EQUIVALENT
       (is_equivalent; bean level_eq) to the first member's, and the block tags imp/hasLargeElim must
       agree (the isK tag is validated per-declaration in init_K_target:551; hasProjections/hasEta in
       init_projs_eta:579 — mutual members are INDEPENDENT declarations, flattening is elaborator-side).
       PART-450 family B: mutual-structure-member/nested-via-second-mutual (official rc=0) declare
       hasProjections=true for the single-ctor knot and false for its peers. Family D:
       nested-container-universe (official rc=1, "mutually defined inductive types must live in the
       same universe"). The member levels come from ind_telescope — the same result level the kernel
       uses downstream for the large-elimination gate. *)
    let fdata = List.filter_map (fun (_, d) -> match d with
      | Decl.Inductive i -> let _, _, _, _, r = ind_telescope env i in Some (i.flags, r) | _ -> None) items in
    let aglue f g = match (f, g) with | (Some (i1, k1, _, _, l1), Some (i2, k2, _, _, l2)) -> i1 = i2 && k1 = k2 && l1 = l2 | (None, None) -> true | _ -> false in
    (match fdata with
     | [] -> ()
     | (f0, l0) :: tl -> if not (List.for_all (fun (_, l) -> level_eq l l0) tl) then raise (TypeError "mutually defined inductive types must live in the same universe");
       if not (List.for_all (fun (f, _) -> aglue f f0) tl) then raise (TypeError "mutually defined inductive types must all have the same feature flags"));
    let mutual = List.length fdata > 1 in
    (* Lean's order: a block's constructors are validated before its recursors are re-derived. env1 has every
       block peer already, which is exactly what mutual constructor types need. *)
    List.iter (fun (_, d) -> match d with Decl.Constructor _ -> check_ctor_shape env1 d | _ -> ()) items;
    let env2 = List.fold_left (fun e (n, d) -> match d with
          | Decl.Inductive i -> Env.add e n (Decl.Inductive (derive_inductive e n mutual i))
          (* the recursor fold reads the inductive through the accumulator, so it sees the DERIVED
             record (flags applied) — items are types@ctors@recs, every inductive precedes every rec *)
          | Decl.Recursor _ -> Env.add e n (derive_recursor e n d) | _ -> e) env1 items in
    List.iter (fun (n, _) -> match Env.lookup env2 n with Some d -> check_decl env2 d | None -> assert false) items;
    env2
end
