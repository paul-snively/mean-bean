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

  type opaque = NatLit of Z.t | StrLit of string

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

  (* flags recomputed on demand: mean's flat view nodes carry no cache yet (P4) *)
  let rec node_closed = function
    | BVar _ -> false
    | FVar _ | Sort _ | Const _ | Other _ -> true
    | App (f, a) | Lam (_, f, a) | Pi (_, f, a) -> node_closed f && node_closed a
    | Proj (_, _, f) -> node_closed f
    | Let (_, f, g, h) -> node_closed f && node_closed g && node_closed h
  let rec node_has_fvar = function
    | FVar _ -> true
    | BVar _ | Sort _ | Const _ | Other _ -> false
    | App (f, a) | Lam (_, f, a) | Pi (_, f, a) -> node_has_fvar f || node_has_fvar a
    | Proj (_, _, f) -> node_has_fvar f
    | Let (_, f, g, h) -> node_has_fvar f || node_has_fvar g || node_has_fvar h
  let expr_eq (a : expr) (b : expr) = a = b
  let expr_hash (e : expr) = Hashtbl.hash e

  (* literals are rigid (Lean whnf `case Lit: return e`); the kernel drives
     them through the nat_fold/offset/ctor_form hooks below. bean implements
     the same hooks with its Stdlib decimal-limb Nat module; the differential
     polices bean's arithmetic against this Zarith (GMP) implementation *)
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
    match e with
    | Other (NatLit v) -> Some v
    | Const ("Nat.zero", []) -> Some Z.zero (* Lean is_nat_lit_ext *)
    | _ -> None
  let small_count z =
    if Z.sign z >= 0 && Z.leq z (Z.of_int 10_000_000) then Some (Z.to_int z) else None
  let mk_bool b = Const ((if b then "Bool.true" else "Bool.false"), [])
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
         | "Nat.shiftRight" ->
             if Z.leq (Z.of_int (Z.numbits a)) b then N_val (mk_nat Z.zero)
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
    let out = ref [] in
    let i = ref 0 in
    while !i < n do
      let b = Char.code s.[!i] in
      let c, k =
        if b < 0x80 then b, 1
        else if b < 0xE0 then ((b land 0x1F) lsl 6) lor (Char.code s.[!i + 1] land 0x3F), 2
        else if b < 0xF0 then
          ((b land 0xF) lsl 12) lor ((Char.code s.[!i + 1] land 0x3F) lsl 6)
          lor (Char.code s.[!i + 2] land 0x3F), 3
        else
          ((b land 0x7) lsl 18) lor ((Char.code s.[!i + 1] land 0x3F) lsl 12)
          lor ((Char.code s.[!i + 2] land 0x3F) lsl 6) lor (Char.code s.[!i + 3] land 0x3F), 4
      in
      out := c :: !out;
      i := !i + k
    done;
    List.rev !out
  let str_chain s =
    let cons c r =
      mk_app (mk_app (mk_app (mk_const "List.cons" [ LZero ]) (mk_const "Char" []))
        (mk_app (mk_const "Char.ofNat" []) (mk_nat (Z.of_int c)))) r
    in
    let r = ref (mk_app (mk_const "List.nil" [ LZero ]) (mk_const "Char" [])) in
    List.iter (fun c -> r := cons c !r) (List.rev (utf8_codes s));
    mk_app (mk_const "String.ofList" []) !r
  let ctor_form o =
    match o with
    | NatLit c ->
        Some (`Direct
          (if Z.equal c Z.zero then mk_const "Nat.zero" []
           else mk_app (mk_const "Nat.succ" []) (mk_nat (Z.pred c))))
    | StrLit s -> Some (`Whnf (str_chain s))

  let mk_nat_lit s =
    if String.length s > 0
       && String.for_all (fun c -> c >= '0' && c <= '9') s
    then Some (mk_nat (Z.of_string s))
    else None
  let mk_str_lit s = if String.length s <= 128_000_000 then Some (Other (StrLit s)) else None
  let other_show = function
    | NatLit v -> Some (`Nat (Z.to_string v))
    | StrLit s -> Some (`Str s)
end
