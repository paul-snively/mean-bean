(* bean_backend.ml — the Stdlib-only hash-consing BACKEND instance of
   Kernel.Make. Bean hides nothing from the kernel; Lean-native numerals and
   string literals live in hidden Other nodes whose kernel semantics (whnf
   fold, defeq offset, iota ctor-form) the backend supplies through the
   BACKEND hooks. Nat arithmetic is a compact decimal-limb implementation,
   policed against GMP by the bean<->mean differential.
   Must build with bare ocamlopt, no findlib:
     ocamlopt -O2 kernel/kernel.ml bean/bean_backend.ml bean/bean_scanner.ml
              bean/bean.ml -o bean *)

module Bean_backend : Kernel.BACKEND = struct
  (* bean's level/level_view are the canonical self-referential variants,
     level_view is identity; levels are canonicalized by the kernel's Level
     smart constructors, so structural equality decides level equality *)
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

  (* Lean-native numerals: decimal limbs, base 10^9, little-endian, empty = 0;
     schoolbook arithmetic, Stdlib-only (Lean's own cap is 128 MB of digits;
     bean's claim is dec_cap digits, enforced at ingest — never silently) *)
  module Nat = struct
    type t = int array
    let base = 1_000_000_000
    let dec_cap = 10_000

    let norm a =
      let k = ref (Array.length a) in
      while !k > 0 && a.(!k - 1) = 0 do decr k done;
      if !k = Array.length a then a else Array.sub a 0 !k

    let of_dec s =
      let n = String.length s in
      if n = 0 || n > dec_cap || not (String.for_all (fun c -> c >= '0' && c <= '9') s)
      then None
      else begin
        let st = ref 0 in
        while !st < n - 1 && s.[!st] = '0' do incr st done;
        let a = Array.make ((n - !st + 8) / 9) 0 in
        let pos = ref n in
        for i = 0 to Array.length a - 1 do
          let len = min 9 (!pos - !st) in
          a.(i) <- int_of_string (String.sub s (!pos - len) len);
          pos := !pos - len
        done;
        Some (norm a)
      end

    let of_int v = norm [| v |]
    let is_zero a = Array.length a = 0

    let cmp a b =
      if Array.length a <> Array.length b then compare (Array.length a) (Array.length b)
      else
        let r = ref 0 in
        for i = Array.length a - 1 downto 0 do if !r = 0 then r := compare a.(i) b.(i) done;
        !r

    let add a b =
      let k = max (Array.length a) (Array.length b) in
      let t = Array.make (k + 1) 0 in
      let c = ref 0 in
      for i = 0 to k do
        let s = !c + (if i < Array.length a then a.(i) else 0)
                + (if i < Array.length b then b.(i) else 0) in
        t.(i) <- s mod base; c := s / base
      done;
      norm t

    (* Lean Nat.sub truncates at zero *)
    let sub a b =
      if cmp a b < 0 then [||]
      else
        let k = Array.length a in
        let t = Array.make k 0 in
        let br = ref 0 in
        for i = 0 to k - 1 do
          let d = a.(i) - (if i < Array.length b then b.(i) else 0) - !br in
          if d < 0 then (t.(i) <- d + base; br := 1) else (t.(i) <- d; br := 0)
        done;
        norm t

    let mul a b =
      let na = Array.length a and nb = Array.length b in
      if na = 0 || nb = 0 then [||]
      else
        let t = Array.make (na + nb) 0 in
        for i = 0 to na - 1 do
          let car = ref 0 in
          for j = 0 to nb - 1 do
            let cur = t.(i + j) + a.(i) * b.(j) + !car in
            t.(i + j) <- cur mod base; car := cur / base
          done;
          t.(i + nb) <- t.(i + nb) + !car
        done;
        norm t

    let pred a = sub a [| 1 |]

    let to_dec a =
      if Array.length a = 0 then "0"
      else
        Buffer.create (9 * Array.length a)
        |> fun b ->
        Buffer.add_string b (string_of_int a.(Array.length a - 1));
        for i = Array.length a - 2 downto 0 do
          let d = string_of_int a.(i) in
          Buffer.add_string b (String.make (9 - String.length d) '0' ^ d)
        done;
        Buffer.contents b
  end

  type opaque = NatLit of Nat.t | StrLit of string

  (* Hash-consing: smart constructors return ONE canonical instance per distinct
     structure, so structural equality is physical (==), identity is an int id,
     and the kernel's memos hit O(1). Without it a Lean arena DAG's sharing
     re-expands into an exponential tree (shared-subterm: bean >300 s). Keys
     are child ids: O(1) insert/lookup; terms immutable, binders cosmetic. *)
  type expr = { id : int; view : view }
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

  let stamp = ref 0
  (* interning is a perf device, not semantics: past the cap new nodes are
     non-canonical — identity fast paths only weaken (the kernel falls back to
     structural checks) and intermediates stay GC-able: arena growth is bounded *)
  let arena_cap = 1_000_000
  let hc k tbl v =
    match Hashtbl.find tbl k with e -> e
    | exception Not_found ->
        let e = { id = (incr stamp; !stamp); view = v } in
        if Hashtbl.length tbl < arena_cap then Hashtbl.add tbl k e; e
  let bv_t = Hashtbl.create 64
  let fv_t = Hashtbl.create 64
  let so_t = Hashtbl.create 64
  let cn_t = Hashtbl.create 1024
  let ap_t = Hashtbl.create 4096
  let lm_t = Hashtbl.create 1024
  let pi_t = Hashtbl.create 1024
  let lt_t = Hashtbl.create 256
  let pj_t = Hashtbl.create 256
  let nl_t = Hashtbl.create 1024
  let sl_t = Hashtbl.create 64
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
  let expr_hash e = e.id

  (* hidden-node equality/typing: literals are rigid (Lean whnf `case Lit:
     return e`, so expand_other is None), inferred as their own type *)
  let def_eq_other o1 o2 =
    match (o1, o2) with
    | NatLit a, NatLit b -> Nat.cmp a b = 0
    | StrLit a, StrLit b -> String.equal a b
    | _ -> false
  let other_type = function NatLit _ -> Some (mk_const "Nat" []) | StrLit _ -> Some (mk_const "String" [])
  let expand_other _ = None

  (* hook result tags (structurally match BACKEND) *)
  type nat_out = N_val of expr | N_not_lit | N_unclaimed
  type offset = O_zero | O_pred of expr | O_none

  (* Lean's full reduce_nat name list gates the whnf seam; bean VERIFIES
     succ/add/sub/mul/beq/ble with its own Nat module; applying any other
     Lean Nat primitive to literals is DECLINED, never approximated.
     Non-literal applications of unclaimed names fall through to ordinary
     definition unfolding, exactly as in Lean. *)
  let nat_arity n =
    match n with
    | "Nat.succ" -> Some 1
    | "Nat.add" | "Nat.sub" | "Nat.mul" | "Nat.pow" | "Nat.gcd" | "Nat.mod" | "Nat.div"
    | "Nat.beq" | "Nat.ble" | "Nat.land" | "Nat.lor" | "Nat.xor"
    | "Nat.shiftLeft" | "Nat.shiftRight" -> Some 2
    | _ -> None
  let nat_unclaimed n =
    match n with
    | "Nat.pow" | "Nat.gcd" | "Nat.mod" | "Nat.div" | "Nat.land" | "Nat.lor"
    | "Nat.xor" | "Nat.shiftLeft" | "Nat.shiftRight" -> true
    | _ -> false
  let lit_of v =
    let k = Nat.to_dec v in
    hc k nl_t (Other (NatLit v))

  let as_nat e =
    match e.view with
    | Other (NatLit v) -> Some v
    | Const ("Nat.zero", []) -> Some [||] (* Lean is_nat_lit_ext *)
    | _ -> None
  let mk_bool b = mk_const (if b then "Bool.true" else "Bool.false") []
  let nat_fold name args =
    match name, List.map as_nat args with
    | "Nat.succ", [ Some a ] -> N_val (lit_of (Nat.add a [| 1 |]))
    | op, [ Some a; Some b ] ->
        if nat_unclaimed op then N_unclaimed
        else
          (match op with
           | "Nat.add" -> N_val (lit_of (Nat.add a b))
           | "Nat.sub" -> N_val (lit_of (Nat.sub a b))
           | "Nat.mul" -> N_val (lit_of (Nat.mul a b))
           | "Nat.beq" -> N_val (mk_bool (Nat.cmp a b = 0))
           | "Nat.ble" -> N_val (mk_bool (Nat.cmp a b <= 0))
           | _ -> N_not_lit)
    | _ -> N_not_lit

  (* Lean is_def_eq_offset's zero/succ patterns (kernel pre-filters spines) *)
  let offset v elims =
    match v, elims with
    | Const ("Nat.zero", []), [] -> O_zero
    | Const ("Nat.succ", []), [ a ] -> O_pred a
    | Other (NatLit c), [] -> if Nat.is_zero c then O_zero else O_pred (lit_of (Nat.pred c))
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
    (* induct436.cpp: r = mk_app(g_list_cons_char, mk_app(g_char_of_nat, lit), r),
       g_list_cons_char = List.cons.{0} Char, base = List.nil Char *)
    let cons c r =
      mk_app (mk_app (mk_app (mk_const "List.cons" [ LZero ]) (mk_const "Char" []))
        (mk_app (mk_const "Char.ofNat" []) (lit_of (Nat.of_int c)))) r
    in
    let r = ref (mk_app (mk_const "List.nil" [ LZero ]) (mk_const "Char" [])) in
    List.iter (fun c -> r := cons c !r) (List.rev (utf8_codes s));
    mk_app (mk_const "String.ofList" []) !r
  let ctor_form o =
    match o with
    | NatLit c ->
        Some (`Direct
          (if Nat.is_zero c then mk_const "Nat.zero" []
           else mk_app (mk_const "Nat.succ" []) (lit_of (Nat.pred c))))
    | StrLit s -> Some (`Whnf (str_chain s))

  let mk_nat_lit s = Option.map (fun v -> lit_of v) (Nat.of_dec s)
  let mk_str_lit s =
    if String.length s > 1_000_000 then None else Some (hc s sl_t (Other (StrLit s)))

  let other_show = function
    | NatLit v -> Some (`Nat (Nat.to_dec v))
    | StrLit s -> Some (`Str s)
end
