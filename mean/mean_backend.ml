(* mean_backend.ml — Mean_backend for Kernel.Make: the scalable backend's
   semantic core. Closed Nat literals live in hidden `Other` nodes carrying
   Zarith Z.t values, so the kernel functor stays literal-blind (kernel.ml
   design note).

   P4 (hc-ized per PLAN part 133): nodes are hash-consed — ONE canonical node
   per distinct structure per era, hc supplying the table and the identity —
   because a Lean export is an arena
   DAG and a plain ADT re-expands it on every rebuild (measured: mean v0
   timed out on church-numerals at 12 MB peak where bean accepts in 0.08 s:
   no sharing, exponential beta duplication). Zarith literals keep mean's
   arith claims exact; the differential suite polices this backend against
   bean on every literal it touches.

   Honest-gate note (edge-case ledger "Nat spoofing"): `other_type` reports
   literals as `Nat` by name. That is sound only because mean_scanner gates
   literal desugaring on a genuine, kernel-checked Nat in the environment. *)

(* no `: Kernel.BACKEND` ascription: mean exposes mk_nat beyond the functor
   interface (kernel instantiation checks compatibility structurally).
   Functorized per part-117/118 (C kept for the driver's instantiation sites):
   with hc the instance separation is BY CONSTRUCTION — each instantiation owns
   its tables and node identity is physical, so K>1 instances can never collide. *)
module Make (C : sig end) = struct
  (* plain-ADT levels: small, canonical by construction (smart constructors
     normalize); id-keyed intern lands only if profiles demand it *)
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

  type opaque = NatLit of Z.t | StrLit of string | BALit of string

  (* Hash-consing (P4): canonical node per structure; id-keyed equality and
     an exact content hash with an avalanche mixer — weak mixing turns the
     kernel's memo probes into long collision chains. *)
  type expr = key Hc.hash_consed
  and key = { era : bool; view : view; closed : bool; fvars : bool; frag : int; hash : int }
  and view =
      BVar of int
    | FVar of int * Kernel.Name.t * expr | Sort of level
    | Const of Kernel.Name.t * level list | App of expr * expr
    | Lam of Kernel.Name.t * expr * expr | Pi of Kernel.Name.t * expr * expr
    | Let of Kernel.Name.t * expr * expr * expr | Proj of Kernel.Name.t * int * expr
    | Other of opaque
  let view (e : expr) = e.node.view
  (* cached flags: closed = no BVar (Lean HAS_LOOSE_BVARS analogue);
     fvars = has an FVar — guards bvar-targeted walks and the bool_refl path *)
  let node_closed (e : expr) = e.node.closed
  let node_has_fvar (e : expr) = e.node.fvars
  let scan_stamp = ref (-1)
  let set_scan_stamp i = scan_stamp := i
  let node_frag (e : expr) = e.node.frag
  let hmix a b =
    let x = a * 0x2545F4914F6CDD1D + b in
    let y = (x lxor (x lsr 30)) * 0x2127599BF4325C37 in
    (y lxor (y lsr 28)) land max_int
  (* hc key semantics (contracted TCB, PLAN part 133): equal/hash over (era, content).
     era = the world split (scanner-born export nodes and kernel-born products never
     merge — the divergence #1/#4 cure); content equality recurses on child PHYSICALITY
     (hc equal->physical is its own invariant), Nat literals by Z-value, Strings by
     string — the exact keys mean hand-rolled per-ctor Hashtbls used, so identity is
     preserved line-for-line. Derived flags and frag ride in the hash-consed value:
     first construction wins, exactly as the old table semantics. *)
  let view_eq a b = match a, b with
    | BVar i, BVar j -> i = j
    | FVar (i, _, t1), FVar (j, _, t2) -> i = j && t1 == t2
    | Sort l1, Sort l2 -> l1 = l2
    | Const (n1, ls1), Const (n2, ls2) -> n1 = n2 && ls1 = ls2
    | App (f1, a1), App (f2, a2) -> f1 == f2 && a1 == a2
    | Lam (_, t1, b1), Lam (_, t2, b2) -> t1 == t2 && b1 == b2
    | Pi (_, d1, c1), Pi (_, d2, c2) -> d1 == d2 && c1 == c2
    | Let (_, t1, v1, b1), Let (_, t2, v2, b2) -> t1 == t2 && v1 == v2 && b1 == b2
    | Proj (n1, i1, e1), Proj (n2, i2, e2) -> n1 = n2 && i1 = i2 && e1 == e2
    | Other (NatLit a), Other (NatLit b) -> Z.equal a b
    | Other (StrLit a), Other (StrLit b) -> String.equal a b
    | Other (BALit a), Other (BALit b) -> String.equal a b
    | _ -> false
  (* stored content-hash contract (kernel memo law: structurally-equal nodes must
     share hash buckets — the old mean's e.hash field, now riding the hc key) *)
  let view_hash v = match v with
    | BVar i -> hmix 11 i | FVar (i, _, t) -> hmix (hmix 13 i) t.node.hash
    | Sort l -> hmix 17 (Hashtbl.hash l) | Const (n, ls) -> hmix 19 (Hashtbl.hash (n, ls))
    | App (f, a) -> hmix f.node.hash (hmix 23 a.node.hash) | Lam (_, t, b) -> hmix (hmix 29 t.node.hash) b.node.hash
    | Pi (_, d, c) -> hmix (hmix 31 d.node.hash) c.node.hash | Let (_, t, v, b) -> hmix (hmix (hmix 37 t.node.hash) v.node.hash) b.node.hash
    | Proj (n, i, e') -> hmix (hmix 41 e'.node.hash) (Hashtbl.hash (n, i))
    | Other (NatLit z) -> hmix 43 (Hashtbl.hash z) | Other (StrLit s) -> hmix 43 (Hashtbl.hash s) | Other (BALit b) -> hmix 43 (Hashtbl.hash b)
  let flags_of v = match v with
    | BVar _ -> (false, false) | FVar _ -> (true, true) | Sort _ | Const _ | Other _ -> (true, false)
    | App (f, a) | Lam (_, f, a) | Pi (_, f, a) ->
        (f.node.closed && a.node.closed, f.node.fvars || a.node.fvars)
    | Proj (_, _, f) -> (f.node.closed, f.node.fvars)
    | Let (_, f, g, h) ->
        (f.node.closed && g.node.closed && h.node.closed, f.node.fvars || g.node.fvars || h.node.fvars)
  (* TWO hc tables, mirroring the old per-constructor granularity: grind-class
     fixtures flood the Nat-literal class with kernel-generated temporaries that
     the old capped nl_t released; one global table either pins them forever or
     clear-storms everything. Class split restores per-class reset semantics.
     Make_strong (Hashtbl-based) — the Ephemeron variant measured 2.5x per-entry
     retention with no collectability benefit for us (values hold keys strongly). *)
  module KeyTable = struct type t = key
    let equal a b = a.era = b.era && view_eq a.view b.view
    let hash k = hmix (if k.era then 7 else 11) k.hash end
  module Intern = Hc.Make_strong_thread_safe (KeyTable)
  module Lintern = Hc.Make_strong_thread_safe (KeyTable)
  (* hc's cache holds values strongly, so hc'd nodes are only collectable through
     hc's OWN clear API (TCB internals, exempt): the old arena_cap discipline —
     "interning is perf, not semantics" — transfers from our deleted Hashtbls. *)
  let cap_struct = 6_000_000 and cap_lit = 1_000_000
  let intern v =
    let cl, fv = flags_of v in
    let k = { era = !scan_stamp >= 0; view = v; closed = cl; fvars = fv; frag = !scan_stamp; hash = view_hash v } in
    match v with
    | Other _ -> if Lintern.length () > cap_lit then Lintern.clear (); Lintern.hashcons k
    | _ -> if Intern.length () > cap_struct then Intern.clear (); Intern.hashcons k
  let mk_bvar i = intern (BVar i)
  let mk_fvar i n t = intern (FVar (i, n, t))
  let mk_sort l = intern (Sort l)
  let mk_const n ls = intern (Const (n, ls))
  let mk_app f a = intern (App (f, a))
  let mk_lam x t b = intern (Lam (x, t, b))
  let mk_pi x d c = intern (Pi (x, d, c))
  let mk_let x t v b = intern (Let (x, t, v, b))
  let mk_proj n i e' = intern (Proj (n, i, e'))
  (* node identity = hc physicality: content-equal nodes ARE one node *)
  let expr_eq (a : expr) (b : expr) = a == b
  (* expr_hash returns the STORED content hash — the kernel memo contract *)
  let expr_hash (e : expr) = e.node.hash

  (* backend-extension (not part of BACKEND): the literal smart constructor
     the mean scanner uses *)
  let mk_nat (z : Z.t) : expr = intern (Other (NatLit z))

  (* literals are rigid (Lean whnf `case Lit: return e`); the kernel drives
     them through the nat_fold/offset/ctor_form hooks below *)
  let def_eq_other o1 o2 =
    match (o1, o2) with
    | NatLit a, NatLit b -> Z.equal a b | StrLit a, StrLit b -> String.equal a b | BALit a, BALit b -> String.equal a b
    | _ -> false
  let other_type = function
    | NatLit _ -> Some (mk_const "Nat" [])
    | StrLit _ -> Some (mk_const "String" []) | BALit _ -> Some (mk_const "ByteArray" [])
  let expand_other _ = None

  (* hook result tags (structurally match BACKEND) *)
  type nat_out = N_val of expr | N_not_lit   (* no N_unclaimed: backends never abstain (ruling 12a) *)
  type offset = O_zero | O_pred of expr | O_none

  (* Lean reduce_nat's name list; mean claims every primitive with Z *)
  let nat_arity n =
    match n with
    | "Nat.succ" | "ByteArray.size" -> Some 1
    | "Nat.add" | "Nat.sub" | "Nat.mul" | "Nat.pow" | "Nat.gcd" | "Nat.mod" | "Nat.div"
    | "Nat.beq" | "Nat.ble" | "Nat.land" | "Nat.lor" | "Nat.xor"
    | "Nat.shiftLeft" | "Nat.shiftRight" | "ByteArray.getAsNat!" -> Some 2 | _ -> None
  let as_nat (e : expr) =
    match view e with
    | Other (NatLit v) -> Some v
    | Const ("Nat.zero", []) -> Some Z.zero (* Lean is_nat_lit_ext *) | _ -> None
  (* P-441s mirror of bean/bean_backend.ml (measured 2026-12-22, pinned leanchecker v4.38.0-rc1):
     the official kernel caps numerals at 128 MB (LEAN_NAT_MAX_SIZE_DEFAULT, type_checker.cpp:38)
     and exceeding it is a REJECTED VERDICT, not a resource failure: get_count_arg (UINT32 counts
     for pow/shiftLeft), pre-computation size checks, result checks for add/sub/mul/succ, and
     infer_lit caps source literals. The 12a grind machinery is retired for fold ops: under the
     exactness law (owner 2026-12-21) the official's measured REJECT beats mean's grind-to-OOM
     (bugs/nat-pow-huge: official rc=1 in <10 s). byte bound: Z.numbits/8 (exact lower bound of
     the numeral's size; Lean uses its limb-array bound). *)
  let nat_cap_bytes = 128 * 1024 * 1024
  let nat_bytes z = 8 * ((Z.numbits z + 63) / 64) (* Lean's mpz_size * 8: 64-bit GMP limbs *)
  let nat_count_reject op = raise (Kernel.TypeError
    ("the kernel refused to evaluate `" ^ op ^ "` because its second argument does not fit in a 32-bit unsigned integer"))
  let nat_size_reject op = raise (Kernel.TypeError
    ("the kernel refused to evaluate `" ^ op ^ "` because the result would exceed the maximum numeral size; increase the LEAN_NAT_MAX_SIZE environment variable to allow it"))
  let check_nat_result op v = if nat_bytes v > nat_cap_bytes then nat_size_reject op else v
  let uint32_count z = if Z.sign z >= 0 && Z.leq z (Z.of_string "4294967295") then Some (Z.to_int z) else None
  let mk_bool b = mk_const (if b then "Bool.true" else "Bool.false") []
  let nat_fold_nat name args =
    match name, List.map as_nat args with
    | "Nat.succ", [ Some a ] -> N_val (mk_nat (check_nat_result "Nat.succ" (Z.succ a)))
    | op, [ Some a; Some b ] ->
        (match op with
         | "Nat.add" -> N_val (mk_nat (check_nat_result "Nat.add" (Z.add a b)))
         | "Nat.sub" -> let d = Z.sub a b in N_val (mk_nat (check_nat_result "Nat.sub" (if Z.sign d < 0 then Z.zero else d)))
         | "Nat.mul" -> N_val (mk_nat (check_nat_result "Nat.mul" (Z.mul a b)))
         | "Nat.gcd" -> N_val (mk_nat (Z.gcd a b))
         | "Nat.div" when Z.equal b Z.zero -> N_val (mk_nat Z.zero) (* Lean Nat.div x 0 = 0 *)
         | "Nat.mod" when Z.equal b Z.zero -> N_val (mk_nat a) (* Lean Nat.mod x 0 = x *)
         | "Nat.div" -> N_val (mk_nat (Z.div a b))
         | "Nat.mod" -> N_val (mk_nat (Z.rem a b)) (* nonneg operands: Z.rem = Lean Nat.mod *)
         (* Z.(op): reserved-operator names (land/lor/lxor) need the
            parenthesized longident form on OCaml >= 5.2+ox; portable everywhere *)
         | "Nat.land" -> N_val (mk_nat (Z.(land) a b))
         | "Nat.lor" -> N_val (mk_nat (Z.(lor) a b))
         | "Nat.xor" -> N_val (mk_nat (Z.(lxor) a b))
         | "Nat.beq" -> N_val (mk_bool (Z.equal a b))
         | "Nat.ble" -> N_val (mk_bool (Z.leq a b))
         | "Nat.pow" ->
             (match uint32_count b with
              (* P-441s mirrors reduce_pow: count guard FIRST (1^(2^32) refused too), base 1/0 fast
                 paths (0^0 = 1 via Z.pow), then size(base) > cap/k, then compute with result cap. *)
              | None -> nat_count_reject "Nat.pow"
              | Some k -> if Z.equal a Z.one then N_val (mk_nat Z.one)
                          else if Z.sign a = 0 && k > 0 then N_val (mk_nat Z.zero)
                          else if k > 0 && nat_bytes a > nat_cap_bytes / k then nat_size_reject "Nat.pow"
                          else N_val (mk_nat (check_nat_result "Nat.pow" (Z.pow a k))))
         | "Nat.shiftLeft" ->
             (match uint32_count b with
              (* P-441s mirrors reduce_shiftLeft: zero base skips the count guard (measured 4.36/4.38:
                 `rfl : 0 <<< 2^64 = 0` accepts); nonzero base: count guard (UINT32), then the size
                 check size(v) + k/8 + 1 <= cap. nat-shift-huge stays an exact accept: its result is
                 inside the cap, measured official rc=0. *)
              | Some k -> if Z.sign a = 0 then N_val (mk_nat Z.zero)
                          else if nat_bytes a + k / 8 + 1 > nat_cap_bytes then nat_size_reject "Nat.shiftLeft"
                          else N_val (mk_nat (check_nat_result "Nat.shiftLeft" (Z.shift_left a k)))
              | None -> if Z.sign a = 0 then N_val (mk_nat Z.zero) else nat_count_reject "Nat.shiftLeft")
         | "Nat.shiftRight" -> if Z.leq (Z.of_int (Z.numbits a)) b then N_val (mk_nat Z.zero)
              else N_val (mk_nat (Z.shift_right a (Z.to_int b)))
         | _ -> N_not_lit)
    | _ -> N_not_lit
  (* PART-451: mirror of bean/bean_backend.ml — Lean 4.38 reduce_byte_array_size (type_checker.cpp:685)
     and reduce_byte_array_get_as_nat (:691) on the name-keyed fold seam (args already whnf'd by the
     kernel; non-literal head = N_not_lit -> ordinary delta; getAsNat! is TOTAL: out-of-range reads 0). *)
  let nat_fold name args = match name, args with
    | "ByteArray.size", [ e1 ] -> begin match view e1 with Other (BALit b) -> N_val (mk_nat (Z.of_int (String.length b)))
        | _ -> N_not_lit end
    | "ByteArray.getAsNat!", [ e1; e2 ] -> begin match view e1, as_nat e2 with
        | Other (BALit b), Some v -> if Z.leq (Z.of_int (String.length b)) v then N_val (mk_nat Z.zero)
            else N_val (mk_nat (Z.of_int (Char.code b.[Z.to_int v]))) | _ -> N_not_lit end
    | _ -> nat_fold_nat name args

  (* Lean is_def_eq_offset zero/succ patterns *)
  let offset v elims =
    match v, elims with
    | Const ("Nat.zero", []), [] -> O_zero
    | Const ("Nat.succ", []), [ a ] -> O_pred a
    | Other (NatLit c), [] -> if Z.equal c Z.zero then O_zero else O_pred (mk_nat (Z.pred c)) | _ -> O_none

  (* inductive.cpp nat_lit/string_lit_to_constructor (expand half): UTF-8 validated by Stdlib's decoder; malformed = None (exit 2) *)
  let utf8_codes s =
    let n = String.length s in
    let rec go i acc =
      if i >= n then Some (List.rev acc) else
      let d = String.get_utf_8_uchar s i in
      if Uchar.utf_decode_is_valid d then
        go (i + Uchar.utf_decode_length d) (Uchar.to_int (Uchar.utf_decode_uchar d) :: acc)
      else None in
    go 0 []
  let str_chain s =
    match utf8_codes s with
    | None -> None
    | Some cs ->
        let cons c r =
          mk_app (mk_app (mk_app (mk_const "List.cons" [ LZero ]) (mk_const "Char" []))
            (mk_app (mk_const "Char.ofNat" []) (mk_nat (Z.of_int c)))) r in
        Some (mk_app (mk_const "String.ofList" [])
          (List.fold_right cons cs (mk_app (mk_const "List.nil" [ LZero ]) (mk_const "Char" []))))
  let ctor_form o = match o with
    | NatLit c -> Some (`Direct (if Z.equal c Z.zero then mk_const "Nat.zero" []
          else mk_app (mk_const "Nat.succ" []) (mk_nat (Z.pred c))))
    | StrLit s -> begin match str_chain s with Some c -> Some (`Whnf c) | None -> None end
    | BALit _ -> None (* PART-451: ByteArray literals iota-expand via eta mk(Proj e), Lean 4.38
        to_cnstr_when_structure/expand_eta_struct (inductive.h:56-73) — no ctor_form *)
  let mk_nat_lit s =
    if String.length s > 0 && String.for_all (fun c -> c >= '0' && c <= '9') s then
      Some (mk_nat (if nat_bytes (Z.of_string s) > nat_cap_bytes then raise (Kernel.TypeError
        "numeral size exceeds the maximum; increase the LEAN_NAT_MAX_SIZE environment variable to allow it")
        else Z.of_string s)) (* P-441s: infer_lit caps source literals *)
    else None
  (* P-441r (measured 2026-12-22, pinned leanchecker v4.38.0-rc1): byte-transparent string literals,
     mirroring Lean's loader: malformed UTF-8 literal bytes reach kernel comparison and reject there
     (official rc=1 on other/str-*; str-nul's NUL literal is accepted DATA). mean's is_valid_utf_8
     scan gate declined 8 fixtures the official kernel rejects. Claim: literal length <= 128 MB. *)
  let mk_str_lit s =
    if String.length s <= 128_000_000
    then Some (intern (Other (StrLit s))) else None
  (* P-451 (pinned LeanExport/Scan/Records.lean:80,115): a byteArrayVal must be a quoted string of
     LOWERCASE hex digit pairs — anything else is a LOAD failure (badByteArrayVal), bean/mean decline. *)
  let hex_digit c = if c >= '0' && c <= '9' then Char.code c - 48 else if c >= 'a' && c <= 'f' then Char.code c - 87 else -1
  let mk_ba_lit s = let n = String.length s in if n mod 2 <> 0 then None else
    let b = Buffer.create (n / 2) in let rec go i = if i >= n then Some (Buffer.contents b) else
      let x = hex_digit s.[i] and y = hex_digit s.[i + 1] in
      if x < 0 || y < 0 then None else (Buffer.add_char b (Char.chr (x * 16 + y)); go (i + 2)) in
    match go 0 with Some bytes -> Some (intern (Other (BALit bytes))) | None -> None
  (* byte_array_lit_data (pinned expr.cpp:1379-1389): e.1 of a ByteArray literal is Array.mk  cons of
     UInt8.ofNat byte literals, folded from the LAST byte backwards (Level.zero, UInt8 — :1406-1411);
     string_lit_bytes (:1373): e.1 of a String literal is the ByteArray literal of its UTF-8 bytes. *)
  let ba_data b = let cons e r = mk_app (mk_app (mk_app (mk_const "List.cons" [ LZero ]) (mk_const "UInt8" [])) e) r in
    let rec go i acc = if i < 0 then acc else go (i - 1) (cons (mk_app (mk_const "UInt8.ofNat" []) (mk_nat (Z.of_int (Char.code b.[i])))) acc) in
    mk_app (mk_app (mk_const "Array.mk" [ LZero ]) (mk_const "UInt8" [])) (go (String.length b - 1) (mk_app (mk_const "List.nil" [ LZero ]) (mk_const "UInt8" [])))
  let proj_of_other sn i o = match (sn, i, o) with
    | "ByteArray", 0, BALit b -> Some (ba_data b) | "String", 0, StrLit s -> Some (intern (Other (BALit s)))
    | _ -> None
  (* Lean whnfCore string fold: canonical valid Char.ofNat cons/nil chain -> literal; else None *)
  let str_oflist n = n = "String.ofList"
  let is_const n e = match view e with Const (m, _) -> m = n | _ -> false
  let scalar e = match view e with Other (NatLit v) -> if Z.leq Z.zero v && Z.leq v (Z.of_int 0x10FFFF)
      then (let c = Z.to_int v in if c >= 0xD800 && c <= 0xDFFF then None else Some c) else None | _ -> None
  let app3 e = match view e with App (x, y) -> (match view x with App (u, w) ->
      (match view u with App (p, q) -> Some (p, q, w, y) | _ -> None) | _ -> None) | _ -> None
  let code_of e = match view e with App (f, a) -> if is_const "Char.ofNat" f then (match scalar a with
      Some c -> Some c | None -> match app3 a with Some (pf, pa, lit, _) ->
        (if is_const "OfNat.ofNat" pf && is_const "Nat" pa then scalar lit else None) | None -> None) else None | _ -> None
  let rec fold_codes e acc = match app3 e with Some (p, _, elem, rest) -> if is_const "List.cons" p then
      (match code_of elem with Some c -> fold_codes rest (c :: acc) | None -> None) else None
    | None -> if (match view e with App (f, _) -> is_const "List.nil" f | _ -> false) then Some (List.rev acc) else None
  let str_fold _ args = match args with [ e ] -> begin match fold_codes e [] with None -> None
      | Some cs -> let b = Buffer.create (List.length cs * 3) in List.iter
          (fun c -> Buffer.add_utf_8_uchar b (Uchar.unsafe_of_int c)) cs; mk_str_lit (Buffer.contents b) end | _ -> None
  let other_show = function
    | NatLit v -> Some (`Nat (Z.to_string v)) | StrLit s -> Some (`Str s) | BALit _ -> None end

module Mean_backend = Make (struct end)
