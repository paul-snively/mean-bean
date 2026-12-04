(* mean_backend.ml — Mean_backend for Kernel.Make: the scalable backend's
   semantic core. Closed Nat literals live in hidden `Other` nodes carrying
   Zarith Z.t values, so the kernel functor stays literal-blind (kernel.ml
   design note).

   P4: nodes are hash-consed exactly as bean's — ONE canonical node per
   distinct structure, id-keyed equality — because a Lean export is an arena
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
   Functorized per part-117/118: node ids start at C.base so parallel instances
   (K>1) can never collide in the id-keyed hash-cons/eq machinery; the serial
   default instantiates at base 0 = the historic behavior. *)
module Make (C : sig val base : int end) = struct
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

  type opaque = NatLit of Z.t | StrLit of string

  (* Hash-consing (P4): canonical node per structure; id-keyed equality and
     an exact content hash with an avalanche mixer — weak mixing turns the
     kernel's memo probes into long collision chains. *)
  type expr = { id : int; hash : int; closed : bool; fvars : bool; frag : int; view : view }
  and view =
      BVar of int
    | FVar of int * Kernel.Name.t * expr
    | Sort of level
    | Const of Kernel.Name.t * level list
    | App of expr * expr
    | Lam of Kernel.Name.t * expr * expr
    | Pi of Kernel.Name.t * expr * expr
    | Let of Kernel.Name.t * expr * expr * expr
    | Proj of Kernel.Name.t * int * expr
    | Other of opaque
  let view e = e.view
  (* cached node flags: closed = no BVar (Lean HAS_LOOSE_BVARS analogue);
     fvars = has an FVar — guards bvar-targeted walks and the bool_refl path *)
  let node_closed e = e.closed
  let node_has_fvar e = e.fvars
  (* scan-born-ness: see BACKEND contract; scanner brackets export materialization *)
  let scan_stamp = ref (-1)
  let set_scan_stamp i = scan_stamp := i
  let node_frag e = e.frag

  let stamp = ref C.base
  (* interning is perf, not semantics: at the cap the table resets — released
     nodes are garbage, stale ids only weaken identity paths (kernel rechecks) *)
  let arena_cap = 1_000_000
  let hmix a b =
    let x = a * 0x2545F4914F6CDD1D + b in
    let y = (x lxor (x lsr 30)) * 0x2127599BF4325C37 in
    (y lxor (y lsr 28)) land max_int
  let view_hash v = match v with
    | BVar i -> hmix 11 i
    | FVar (i, _, t) -> hmix (hmix 13 i) t.hash
    | Sort l -> hmix 17 (Hashtbl.hash l)
    | Const (n, ls) -> hmix 19 (Hashtbl.hash (n, ls))
    | App (f, a) -> hmix f.hash (hmix 23 a.hash)
    | Lam (_, t, b) -> hmix (hmix 29 t.hash) b.hash
    | Pi (_, d, c) -> hmix (hmix 31 d.hash) c.hash
    | Let (_, t, v, b) -> hmix (hmix (hmix 37 t.hash) v.hash) b.hash
    | Proj (n, i, e') -> hmix (hmix 41 e'.hash) (Hashtbl.hash (n, i))
    | Other o -> hmix 43 (Hashtbl.hash o)
  let flags_of v = match v with
    | BVar _ -> (false, false) | FVar _ -> (true, true)
    | Sort _ | Const _ | Other _ -> (true, false)
    | App (f, a) | Lam (_, f, a) | Pi (_, f, a) -> (f.closed && a.closed, f.fvars || a.fvars)
    | Proj (_, _, f) -> (f.closed, f.fvars)
    | Let (_, f, g, h) -> (f.closed && g.closed && h.closed, f.fvars || g.fvars || h.fvars)
  let hc k tbl v =
    (* world split: scanner-born export nodes and kernel-born products never
       merge — physical identity (expr_eq is id-based) must carry the era *)
    match Hashtbl.find tbl (!scan_stamp >= 0, k) with e -> e
    | exception Not_found ->
        let cl, fv = flags_of v in
        let e = { id = (incr stamp; !stamp); hash = view_hash v; closed = cl; fvars = fv;
          frag = !scan_stamp; view = v } in
        (if Hashtbl.length tbl >= arena_cap then Hashtbl.clear tbl); Hashtbl.add tbl (!scan_stamp >= 0, k) e; e
  let bv_t = Hashtbl.create 64 and fv_t = Hashtbl.create 64 and so_t = Hashtbl.create 64
  and sl_t = Hashtbl.create 64 and cn_t = Hashtbl.create 1024 and lm_t = Hashtbl.create 1024
  and pi_t = Hashtbl.create 1024 and nl_t = Hashtbl.create 1024 and lt_t = Hashtbl.create 256
  and pj_t = Hashtbl.create 256 and ap_t = Hashtbl.create 4096
  let mk_bvar i = hc i bv_t (BVar i)
  let mk_fvar i n t = hc (i, t.id) fv_t (FVar (i, n, t))
  let mk_sort l = hc l so_t (Sort l)
  let mk_const n ls = hc (n, ls) cn_t (Const (n, ls))
  let mk_app f a = hc (f.id, a.id) ap_t (App (f, a))
  let mk_lam _ t b = hc (t.id, b.id) lm_t (Lam ("x", t, b))
  let mk_pi _ d c = hc (d.id, c.id) pi_t (Pi ("x", d, c))
  let mk_let _ t v b = hc (t.id, v.id, b.id) lt_t (Let ("x", t, v, b))
  let mk_proj n i e' = hc (n, i, e'.id) pj_t (Proj (n, i, e'))

  let expr_eq (a : expr) (b : expr) = a.id = b.id
  let expr_hash e = e.hash

  (* backend-extension (not part of BACKEND): the literal smart constructor
     the mean scanner uses *)
  let mk_nat (z : Z.t) : expr = hc (Z.to_string z) nl_t (Other (NatLit z))

  (* literals are rigid (Lean whnf `case Lit: return e`); the kernel drives
     them through the nat_fold/offset/ctor_form hooks below *)
  let def_eq_other o1 o2 =
    match (o1, o2) with
    | NatLit a, NatLit b -> Z.equal a b
    | StrLit a, StrLit b -> String.equal a b
    | _ -> false
  let other_type = function
    | NatLit _ -> Some (mk_const "Nat" [])
    | StrLit _ -> Some (mk_const "String" [])
  let expand_other _ = None

  (* hook result tags (structurally match BACKEND) *)
  type nat_out = N_val of expr | N_not_lit | N_unclaimed
  type offset = O_zero | O_pred of expr | O_none

  (* Lean reduce_nat's name list; mean claims every primitive with Z *)
  let nat_arity n =
    match n with
    | "Nat.succ" -> Some 1
    | "Nat.add" | "Nat.sub" | "Nat.mul" | "Nat.pow" | "Nat.gcd" | "Nat.mod" | "Nat.div"
    | "Nat.beq" | "Nat.ble" | "Nat.land" | "Nat.lor" | "Nat.xor"
    | "Nat.shiftLeft" | "Nat.shiftRight" -> Some 2
    | _ -> None
  let as_nat e =
    match e.view with
    | Other (NatLit v) -> Some v
    | Const ("Nat.zero", []) -> Some Z.zero (* Lean is_nat_lit_ext *)
    | _ -> None
  let small_count z =
    if Z.sign z >= 0 && Z.leq z (Z.of_int 10_000_000) then Some (Z.to_int z) else None
  let mk_bool b = mk_const (if b then "Bool.true" else "Bool.false") []
  let nat_fold name args =
    match name, List.map as_nat args with
    | "Nat.succ", [ Some a ] -> N_val (mk_nat (Z.succ a))
    | op, [ Some a; Some b ] ->
        (match op with
         | "Nat.add" -> N_val (mk_nat (Z.add a b))
         | "Nat.sub" -> let d = Z.sub a b in N_val (mk_nat (if Z.sign d < 0 then Z.zero else d))
         | "Nat.mul" -> N_val (mk_nat (Z.mul a b))
         | "Nat.gcd" -> N_val (mk_nat (Z.gcd a b))
         | "Nat.div" when Z.equal b Z.zero -> N_val (mk_nat a) (* Lean Nat.div x 0 = x *)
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
             (match small_count b with
              | Some k -> N_val (mk_nat (Z.pow a k))
              | None -> raise (Kernel.Declined "Nat.pow exponent outside mean's claims"))
         | "Nat.shiftLeft" ->
             (match small_count b with Some k -> N_val (mk_nat (Z.shift_left a k)) | None -> N_unclaimed)
         (* tc436:696 shifts unguarded; a shift by >= a's bit-length is 0 *)
         | "Nat.shiftRight" -> if Z.leq (Z.of_int (Z.numbits a)) b then N_val (mk_nat Z.zero)
              else N_val (mk_nat (Z.shift_right a (Z.to_int b)))
         | _ -> N_not_lit)
    | _ -> N_not_lit

  (* Lean is_def_eq_offset zero/succ patterns *)
  let offset v elims =
    match v, elims with
    | Const ("Nat.zero", []), [] -> O_zero
    | Const ("Nat.succ", []), [ a ] -> O_pred a
    | Other (NatLit c), [] -> if Z.equal c Z.zero then O_zero else O_pred (mk_nat (Z.pred c))
    | _ -> O_none

  (* Lean nat_lit_to_constructor / string_lit_to_constructor (inductive.cpp) *)
  let utf8_codes s =
    let n = String.length s in
    let rec go i acc =
      if i >= n then List.rev acc
      else begin
        let b = Char.code s.[i] in
        let (mask, k) =
          if b < 0x80 then (b, 1)
          else if b < 0xE0 then (b land 0x1F, 2)
          else if b < 0xF0 then (b land 0xF, 3)
          else (b land 0x7, 4) in
        let c = List.fold_left (fun a j -> (a lsl 6) lor (Char.code s.[i + j] land 0x3F))
          mask (List.init (k - 1) (fun j -> j + 1)) in
        go (i + k) (c :: acc)
      end
    in go 0 []
  let str_chain s =
    let cons c r = mk_app (mk_app (mk_app (mk_const "List.cons" [ LZero ]) (mk_const "Char" []))
        (mk_app (mk_const "Char.ofNat" []) (mk_nat (Z.of_int c)))) r in
    let r = ref (mk_app (mk_const "List.nil" [ LZero ]) (mk_const "Char" [])) in
    List.iter (fun c -> r := cons c !r) (List.rev (utf8_codes s));
    mk_app (mk_const "String.ofList" []) !r
  let ctor_form o = match o with
    | NatLit c -> Some (`Direct (if Z.equal c Z.zero then mk_const "Nat.zero" []
          else mk_app (mk_const "Nat.succ" []) (mk_nat (Z.pred c))))
    | StrLit s -> Some (`Whnf (str_chain s))

  let mk_nat_lit s =
    if String.length s > 0 && String.for_all (fun c -> c >= '0' && c <= '9') s
    then Some (mk_nat (Z.of_string s)) else None
  let mk_str_lit s =
    if String.length s <= 128_000_000 then Some (hc s sl_t (Other (StrLit s))) else None
  let other_show = function
    | NatLit v -> Some (`Nat (Z.to_string v))
    | StrLit s -> Some (`Str s)
end

module Mean_backend = Make (struct let base = 0 end)
