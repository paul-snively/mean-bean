(* bean_backend.ml — the Stdlib-only hash-consing BACKEND instance of
   Kernel.Make: numerals/string literals live in hidden Other nodes whose kernel
   semantics the backend supplies through the BACKEND hooks; Nat arithmetic is
   decimal-limb, policed against GMP by the bean<->mean differential. Build:
     ocamlopt -O2 kernel/kernel.ml bean/bean_backend.ml bean/bean_scanner.ml
              bean/bean.ml -o bean *)

module Bean_backend : Kernel.BACKEND = struct
  (* canonical self-referential level variants; level_view is identity *)
  type level_view =
    | LZero | LSucc of level_view | LMax of level_view * level_view
    | LParam of Kernel.Name.t | LIMax of level_view * level_view
  type level = level_view
  let level_view l = l
  let mk_zero_level () = LZero
  let mk_succ_level l = LSucc l
  let mk_max_level a b = LMax (a, b) let mk_param_level p = LParam p
  let mk_imax_level a b = LIMax (a, b)

  let level_eq  (* only canonical levels stored (kernel smart constructors) *) (a : level) (b : level) = a = b
  let level_hash l = Hashtbl.hash l

  (* numerals: decimal limbs base 10^9, little-endian, empty = 0; decimal ingest is unbounded —
     memory is the only limit (ruling 2026-12-12a, PLAN 347).
     Purity contract (PURE_CONTRACT.md): every Nat function is a pure function of its args; the
     carry/borrow/loop refs inside the ops are scratch declared in their own `let .. in` and never
     escape — the textbook bignum loop. cmp/norm are already pure tail recursion. *)
  module Nat = struct
    type t = int array
    let base = 1_000_000_000

    let rec norm_go k a = if k > 0 && a.(k - 1) = 0 then norm_go (k - 1) a else
      if k = Array.length a then a else Array.sub a 0 k
    let norm a = norm_go (Array.length a) a

    let of_dec s =
      let n = String.length s in
      if n = 0 || not (String.for_all (fun c -> c >= '0' && c <= '9') s) then None
      else begin
        let st = ref 0 in while !st < n - 1 && s.[!st] = '0' do incr st done;
        let a = Array.init ((n - !st + 8) / 9) (fun _ -> 0) and pos = ref n in for i = 0 to Array.length a - 1 do
          let len = min 9 (!pos - !st) in
          a.(i) <- int_of_string (String.sub s (!pos - len) len); pos := !pos - len
        done; Some (norm a) end

    let of_int v = norm [| v |] let is_zero a = Array.length a = 0

    (* P-5d (pure tail recursion, early exit): first-difference cmp, top-down, exits at the first
       differing limb; zero ref cells. cmp_go's arg order is the natural (a, b). *)
    let rec cmp_go i a b = if i < 0 then 0 else match compare a.(i) b.(i) with
      | 0 -> cmp_go (i - 1) a b | c -> c
    let cmp a b =
      if Array.length a <> Array.length b then compare (Array.length a) (Array.length b)
      else cmp_go (Array.length a - 1) a b

    let add a b =
      let k = max (Array.length a) (Array.length b) in let t = Array.init (k + 1) (fun _ -> 0) and c = ref 0 in for i = 0 to k do
        let s = !c + (if i < Array.length a then a.(i) else 0)
                + (if i < Array.length b then b.(i) else 0) in t.(i) <- s mod base; c := s / base
      done; norm t

    (* Lean Nat.sub truncates at zero *)
    let sub a b =
      if cmp a b < 0 then [||] else begin
        let k = Array.length a in let t = Array.init k (fun _ -> 0) and br = ref 0 in for i = 0 to k - 1 do
          let d = a.(i) - (if i < Array.length b then b.(i) else 0) - !br in
          if d < 0 then (t.(i) <- d + base; br := 1) else (t.(i) <- d; br := 0) done; norm t
      end

    let mul a b =
      let na = Array.length a and nb = Array.length b in if na = 0 || nb = 0 then [||] else begin
        let t = Array.init (na + nb) (fun _ -> 0) in for i = 0 to na - 1 do
          let car = ref 0 in for j = 0 to nb - 1 do
            let cur = t.(i + j) + a.(i) * b.(j) + !car in t.(i + j) <- cur mod base; car := cur / base
          done; t.(i + nb) <- t.(i + nb) + !car
        done; norm t
      end

    let pred a = sub a [| 1 |]

    (* div/mod/gcd/pow/shifts/bitwise — mirrors Lean's reduce_nat name for name *)
    let mul_small a k =
      let t = Array.init (Array.length a + 1) (fun _ -> 0) and c = ref 0 in for i = 0 to Array.length a - 1 do
        let cur = a.(i) * k + !c in t.(i) <- cur mod base; c := cur / base
      done; t.(Array.length a) <- !c; norm t
    let div_small a k =  (* single-limb divisor k > 0: short division *)
      let q = Array.init (Array.length a) (fun _ -> 0) and r = ref 0 in for i = Array.length a - 1 downto 0 do
        let cur = !r * base + a.(i) in q.(i) <- cur / k; r := cur mod k
      done; (norm q, norm [| !r |]) let le_mul b q rem =  (* b * q <= rem, comparing without extra limbs *)
      let t = Array.init (Array.length b + 1) (fun _ -> 0) and c = ref 0 in for i = 0 to Array.length b - 1 do
        let cur = b.(i) * q + !c in t.(i) <- cur mod base; c := cur / base
      done; t.(Array.length b) <- !c;
      let k = ref (Array.length b + 1) in while !k > 1 && t.(!k - 1) = 0 do decr k done;
      if !k <> Array.length rem then compare !k (Array.length rem) < 0
      else begin let s = ref 0 in
        for i = !k - 1 downto 0 do if !s = 0 then s := compare t.(i) rem.(i) done; !s <= 0 end
    let div_mod a b =  (* truncating quotient and remainder; the caller guards b = 0 *)
      if Array.length b = 1 then div_small a b.(0) else begin
        let q = Array.init (Array.length a) (fun _ -> 0) and rem = ref [||] in for i = Array.length a - 1 downto 0 do
          rem := add (mul_small !rem base) [| a.(i) |];  (* invariant: rem < b *)
          let lo = ref 0 and hi = ref base in while !hi - !lo > 1 do
            let mid = (!lo + !hi) / 2 in if le_mul b mid !rem then lo := mid else hi := mid
          done; q.(i) <- !lo; rem := sub !rem (mul_small b !lo) done; (norm q, !rem) end let gcd a b =
      let rec go x y = if Array.length y = 0 then x else go y (snd (div_mod x y)) in go a b
    let pow_small a k =  (* binary exponentiation; caller bounds k *)
      let r = ref [| 1 |] and bb = ref a and n = ref k in while !n > 0 do
        if !n land 1 = 1 then r := mul !r !bb;
        n := !n lsr 1; if !n > 0 then bb := mul !bb !bb
      done; !r
    (* bitwise and shifts run through a little-endian 26-bit window (2^26 < base) *)
    let b26 = 1 lsl 26
    let to_bin a =
      let out = ref [] and r = ref a in while Array.length !r > 0 do
        let q, rm = div_small !r b26 in out := (if Array.length rm = 0 then 0 else rm.(0)) :: !out; r := q
      done; List.rev !out
    let of_bin l =
      List.fold_left (fun acc k -> add (mul_small acc b26) [| k |]) [||] (List.rev l) let bin_zip f a b =
      let xa = Array.of_list (to_bin a) and xb = Array.of_list (to_bin b) in
      let n = max (Array.length xa) (Array.length xb) in let t = Array.init n (fun _ -> 0) in for i = 0 to n - 1 do
        t.(i) <- f (if i < Array.length xa then xa.(i) else 0)
                   (if i < Array.length xb then xb.(i) else 0) done; of_bin (Array.to_list t)
    let logand a b = bin_zip (fun x y -> x land y) a b
    let logor a b = bin_zip (fun x y -> x lor y) a b
    let logxor a b = bin_zip (fun x y -> x lxor y) a b
    let shift_left a k =
      let b = Array.of_list (to_bin a) in if Array.length b = 0 then [||] else begin
        let n = Array.length b and q = k / 26 and r = k mod 26 in
        let t = Array.init (n + q + 1) (fun _ -> 0) and carry = ref 0 in for i = 0 to n - 1 do
          t.(i + q) <- ((b.(i) lsl r) lor !carry) land (b26 - 1);
          carry := (if r = 0 then 0 else b.(i) lsr (26 - r)) land (b26 - 1)
        done; t.(n + q) <- !carry; of_bin (Array.to_list t) end let shift_right a k =
      let b = Array.of_list (to_bin a) in let n = Array.length b and q = k / 26 and r = k mod 26 in
      if q >= n then [||] else begin
        let t = Array.init (n - q) (fun _ -> 0) in for i = q to n - 1 do
          let hi = if r = 0 || i + 1 >= n then 0 else (b.(i + 1) lsl (26 - r)) land (b26 - 1) in
          t.(i - q) <- b.(i) lsr r lor hi
        done; of_bin (Array.to_list t) end

    let to_dec a =
      if Array.length a = 0 then "0"
      else begin let b = Buffer.create (9 * Array.length a) in
        Buffer.add_string b (string_of_int a.(Array.length a - 1));
        for i = Array.length a - 2 downto 0 do
          let d = string_of_int a.(i) in Buffer.add_string b (String.make (9 - String.length d) '0' ^ d)
        done; Buffer.contents b end end

  type opaque = NatLit of Nat.t | StrLit of string

  (* Hash-consing: ONE canonical node per distinct structure, so structural
     equality is physical (==); without it a Lean arena DAG re-expands. *)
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
  (* cached node flags: closed = contains no BVar node (Lean HAS_LOOSE_BVARS analogue,
     conservative — lets bvar-targeted walks skip the subtree); fvars = has an FVar *)
  let node_closed e = e.closed
  let node_has_fvar e = e.fvars
  (* scan-born-ness (BACKEND contract): the scanner brackets export materialization
     with set_scan_stamp >= 0; nodes interned outside that window are kernel-born *)
  let scan_stamp = ref (-1)
  let set_scan_stamp i = scan_stamp := i
  let node_frag e = e.frag

  let stamp = ref 0
  (* interning is perf, not semantics: at the cap the table resets — released
     nodes are garbage, stale ids only weaken identity paths (kernel rechecks) *)
  let arena_cap = 1_000_000
  (* Content hash per node (exact past the intern cap) with an avalanche mixer:
     equal structure implies equal hash, and buckets must not cluster — weak
     mixing turns the kernel's memo probes into long collision chains. *)
  let hmix a b =
    let x = a * 0x2545F4914F6CDD1D + b in let y = (x lxor (x lsr 30)) * 0x2127599BF4325C37 in
    (y lxor (y lsr 28)) land max_int
  let view_hash v = match v with
    | BVar i -> hmix 11 i
    | FVar (i, _, t) -> hmix (hmix 13 i) t.hash
    | Sort l -> hmix 17 (Hashtbl.hash l) | Const (n, ls) -> hmix 19 (Hashtbl.hash (n, ls))
    | App (f, a) -> hmix f.hash (hmix 23 a.hash) | Lam (_, t, b) -> hmix (hmix 29 t.hash) b.hash
    | Pi (_, d, c) -> hmix (hmix 31 d.hash) c.hash
    | Let (_, t, v, b) -> hmix (hmix (hmix 37 t.hash) v.hash) b.hash
    | Proj (n, i, e') -> hmix (hmix 41 e'.hash) (Hashtbl.hash (n, i)) | Other o -> hmix 43 (Hashtbl.hash o)
  let flags_of v = match v with
    | BVar _ -> (false, false) | FVar _ -> (true, true) | Sort _ | Const _ | Other _ -> (true, false)
    | App (f, a) | Lam (_, f, a) | Pi (_, f, a) -> (f.closed && a.closed, f.fvars || a.fvars)
    | Proj (_, _, f) -> (f.closed, f.fvars)
    | Let (_, f, g, h) -> (f.closed && g.closed && h.closed, f.fvars || g.fvars || h.fvars)
  (* Purity contract (PURE_CONTRACT.md): the 11 intern tables have exactly ONE mutation site, this
     hc; keys are EXACT structural views (no hash shortcuts); the era bool splits scanner-born from
     kernel-born nodes; cap clear at arena_cap is measured verdict-neutral across all pins + fuzz. *)
  let hc k tbl v =
    (* world split: scanner-born export nodes and kernel-born products never
       merge — physical identity (expr_eq is id-based) must carry the era *)
    match Hashtbl.find tbl (!scan_stamp >= 0, k) with e -> e
    | exception Not_found -> let cl, fv = flags_of v in
        let e = { id = (incr stamp; !stamp); hash = view_hash v; closed = cl; fvars = fv;
          frag = !scan_stamp; view = v } in
        (if Hashtbl.length tbl >= arena_cap then Hashtbl.clear tbl); Hashtbl.add tbl (!scan_stamp >= 0, k) e; e
  let bv_t = Hashtbl.create 64 and fv_t = Hashtbl.create 64 and so_t = Hashtbl.create 64
  and sl_t = Hashtbl.create 64 and cn_t = Hashtbl.create 1024 and lm_t = Hashtbl.create 1024
  and pi_t = Hashtbl.create 1024 and nl_t = Hashtbl.create 1024 and lt_t = Hashtbl.create 256
  and pj_t = Hashtbl.create 256 and ap_t = Hashtbl.create 4096
  let mk_bvar i = hc i bv_t (BVar i) let mk_fvar i n t = hc (i, t.id) fv_t (FVar (i, n, t))
  let mk_sort l = hc l so_t (Sort l) let mk_const n ls = hc (n, ls) cn_t (Const (n, ls))
  let mk_app f a = hc (f.id, a.id) ap_t (App (f, a)) let mk_lam _ t b = hc (t.id, b.id) lm_t (Lam ("x", t, b))
  let mk_pi _ d c = hc (d.id, c.id) pi_t (Pi ("x", d, c))
  let mk_let _ t v b = hc (t.id, v.id, b.id) lt_t (Let ("x", t, v, b))
  let mk_proj n i e' = hc (n, i, e'.id) pj_t (Proj (n, i, e'))

  let expr_eq (a : expr) (b : expr) = a.id = b.id
  let expr_hash e = e.hash

  (* literals are rigid (Lean whnf returns Lit as-is), typed as their own type *)
  let def_eq_other o1 o2 =
    match (o1, o2) with
    | NatLit a, NatLit b -> Nat.cmp a b = 0
    | StrLit a, StrLit b -> String.equal a b
    | _ -> false
  let other_type = function NatLit _ -> Some (mk_const "Nat" []) | StrLit _ -> Some (mk_const "String" [])
  let expand_other _ = None

  (* hook result tags (structurally match BACKEND) *)
  type nat_out = N_val of expr | N_not_lit   (* no N_unclaimed: backends never abstain (ruling 12a) *)
  type offset = O_zero | O_pred of expr | O_none

  (* Lean's reduce_nat name list gates the whnf seam; bean VERIFIES all
     fourteen primitives. Guards mirror tc436: pow/shiftLeft take small counts
     (> 10,000,000: DECLINED, never approximated); shiftRight unguarded (huge
     k: exact 0); Nat.div x 0 = Nat.mod x 0 = x. Non-literals fall through. *)
  let nat_arity n =
    match n with
    | "Nat.succ" -> Some 1
    | "Nat.add" | "Nat.sub" | "Nat.mul" | "Nat.pow" | "Nat.gcd" | "Nat.mod" | "Nat.div"
    | "Nat.beq" | "Nat.ble" | "Nat.land" | "Nat.lor" | "Nat.xor"
    | "Nat.shiftLeft" | "Nat.shiftRight" -> Some 2
    | _ -> None
  (* zero is the EMPTY limb array: small_count must recognize it (the pre-12a code abstained on an
     empty exponent, which the old contract tolerated; 12a demands Lean's exact value — e.g. 0^0 = 1,
     GMP reduce_nat convention). int_count already handled | 0 -> Some 0; align. *)
  let small_count v = if Array.length v = 0 then Some 0
                      else if Array.length v = 1 && v.(0) <= 10_000_000 then Some v.(0) else None
  (* tc436:643/696: shiftRight unguarded; k beyond any limb array: exact 0 *)
  let int_count v = match Array.length v with
    | 0 -> Some 0
    | 1 -> Some v.(0) | 2 -> Some (v.(1) * Nat.base + v.(0))  (* < 10^18 < max_int *)
    | _ -> None                             (* k >= 10^18 > bits of any a *)
  (* Ruling 2026-12-12a (PLAN 347): no feasibility DECLINE on unbounded fold results — an unbounded
     pow/shift either computes exactly or grinds into a resource failure (OOM exit 3 / wall 124).
     pow_big: square-and-multiply over the exponent's binary expansion (via audited div_mod by 2);
     squarings double the digit count, so any unrepresentable result OOMs in O(log) steps.
     grind_shift: doubling loop with a Nat counter — digit count grows linearly, so the class is
     timeout or OOM, never a declined verdict. Bases 0/1 are exact fast paths (see arms below). *)
  let pow_big a b =
    let rec go base acc v = if Nat.is_zero v then acc else
      let q, r = Nat.div_mod v [| 2 |] in
      go (Nat.mul base base) (if Nat.is_zero r then acc else Nat.mul acc base) q in
    go a [| 1 |] b
  let rec grind_shift r c b = if Nat.cmp c b >= 0 then r else grind_shift (Nat.add r r) (Nat.add c [| 1 |]) b
  let lit_of v = hc (Nat.to_dec v) nl_t (Other (NatLit v))

  let as_nat e = match e.view with
    | Other (NatLit v) -> Some v
    | Const ("Nat.zero", []) -> Some [||] (* Lean is_nat_lit_ext *)
    | _ -> None
  let mk_bool b = mk_const (if b then "Bool.true" else "Bool.false") [] let nat_fold name args =
    match name, List.map as_nat args with
    | "Nat.succ", [ Some a ] -> N_val (lit_of (Nat.add a [| 1 |])) | op, [ Some a; Some b ] -> (match op with
         | "Nat.add" -> N_val (lit_of (Nat.add a b)) | "Nat.sub" -> N_val (lit_of (Nat.sub a b))
         | "Nat.mul" -> N_val (lit_of (Nat.mul a b)) | "Nat.beq" -> N_val (mk_bool (Nat.cmp a b = 0))
         | "Nat.ble" -> N_val (mk_bool (Nat.cmp a b <= 0)) | "Nat.gcd" -> N_val (lit_of (Nat.gcd a b))
         | "Nat.div" when Nat.is_zero b -> N_val (lit_of a) (* Lean Nat.div x 0 = x *)
         | "Nat.mod" when Nat.is_zero b -> N_val (lit_of a) (* Lean Nat.mod x 0 = x *)
         | "Nat.div" -> N_val (lit_of (fst (Nat.div_mod a b)))
         | "Nat.mod" -> N_val (lit_of (snd (Nat.div_mod a b))) | "Nat.land" -> N_val (lit_of (Nat.logand a b))
         | "Nat.lor" -> N_val (lit_of (Nat.logor a b)) | "Nat.xor" -> N_val (lit_of (Nat.logxor a b))
         | "Nat.pow" -> (match small_count b with
             | Some k -> if Nat.cmp a [| 1 |] = 0 then N_val (lit_of [| 1 |])
                         else if Nat.is_zero a && k > 0 then N_val (lit_of [||])
                         else N_val (lit_of (Nat.pow_small a k))
                         (* 0^0 = 1 (Lean's GMP reduce_nat convention — mean/Zarith agrees; a blanket
                            zero-base fast path would be a bean-only deviation, caught by the
                            nat_props spot battery at landcheck pass 2). pow_small 0 k terminates in
                            O(log k) and yields 0 for k>0, so 0^0 just falls through to it. *)
             (* ruling 12a (PLAN 347): unrepresentable-count pow grinds via square-and-multiply —
                the OOM is the honest outcome; bases 0/1 are exact fast paths. None => k > 10_000_000 > 0. *)
             | None -> if Nat.is_zero a then N_val (lit_of [||]) else if Nat.cmp a [| 1 |] = 0
                       then N_val (lit_of [| 1 |]) else N_val (lit_of (pow_big a b)))
         | "Nat.shiftLeft" -> (match small_count b with
             | Some k -> N_val (lit_of (Nat.shift_left a k))
             (* tc436 measured: the file carries `rfl : 0 <<< 2^64 = 0`. 0 <<< k = 0 for EVERY k,
                so a base of zero needs no count bound; a nonzero base with an unrepresentable
                count grinds (result ~0.3k digits — timeout/OOM, never a decline; ruling 12a). *)
             | None -> if Nat.is_zero a then N_val (lit_of [||])
                       else N_val (lit_of (grind_shift a [| 1 |] b)))
         | "Nat.shiftRight" -> (match int_count b with
             | Some k -> N_val (lit_of (Nat.shift_right a k)) | None -> N_val (lit_of [||])) | _ -> N_not_lit)
    | _ -> N_not_lit

  (* Lean is_def_eq_offset's zero/succ patterns (kernel pre-filters spines) *)
  let offset v elims = match v, elims with
    | Const ("Nat.zero", []), [] -> O_zero
    | Const ("Nat.succ", []), [ a ] -> O_pred a
    | Other (NatLit c), [] -> if Nat.is_zero c then O_zero else O_pred (lit_of (Nat.pred c)) | _ -> O_none

  (* Lean nat_lit_to_constructor / string_lit_to_constructor (inductive.cpp): the
     expand half for try_iota. UTF-8 is validated with the compiler's own decoder
     (Stdlib since 4.14): overlong forms, surrogates, > U+10FFFF, F5+ leads, bad
     continuations and truncated tails are None = outside bean's claims (exit 2),
     never an exception and never a mangled codepoint. *)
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
            (mk_app (mk_const "Char.ofNat" []) (lit_of (Nat.of_int c)))) r in
        Some (mk_app (mk_const "String.ofList" [])
          (List.fold_right cons cs (mk_app (mk_const "List.nil" [ LZero ]) (mk_const "Char" []))))
  let ctor_form o =
    match o with
    | NatLit c -> Some (`Direct (if Nat.is_zero c then mk_const "Nat.zero" []
          else mk_app (mk_const "Nat.succ" []) (lit_of (Nat.pred c))))
    | StrLit s -> match str_chain s with Some c -> Some (`Whnf c) | None -> None

  let mk_nat_lit s = Option.map (fun v -> lit_of v) (Nat.of_dec s) let mk_str_lit s =
    if String.length s > 1_000_000 || not (String.is_valid_utf_8 s) then None
    else Some (hc s sl_t (Other (StrLit s)))
  (* Lean whnfCore string fold: `String.ofList` over a canonical cons/nil chain
     of valid Char.ofNat scalars (OfNat elaboration peeled exactly) folds to a
     literal; every deviation is None, leaving the head as it was before. *)
  let str_oflist n = n = "String.ofList"
  let is_const n e = match e.view with Const (m, _) -> m = n | _ -> false
  let scalar e = match e.view with Other (NatLit v) ->
      if Array.length v = 1 && v.(0) <= 0x10FFFF && (v.(0) < 0xD800 || v.(0) > 0xDFFF)
      then Some v.(0) else None
    | _ -> None
  let app3 e = match e.view with App (x, y) -> (match x.view with App (u, w) ->
      (match u.view with App (p, q) -> Some (p, q, w, y) | _ -> None) | _ -> None) | _ -> None
  let code_of e = match e.view with App (f, a) -> if is_const "Char.ofNat" f then
      (match scalar a with Some c -> Some c | None -> match app3 a with Some (pf, pa, lit, _) ->
        (if is_const "OfNat.ofNat" pf && is_const "Nat" pa then scalar lit else None) | None -> None)
      else None
    | _ -> None
  let rec fold_codes e acc = match app3 e with Some (p, _, elem, rest) ->
      if is_const "List.cons" p then (match code_of elem with Some c -> fold_codes rest (c :: acc)
        | None -> None) else None
    | None -> if (match e.view with App (f, _) -> is_const "List.nil" f | _ -> false)
        then Some (List.rev acc) else None
  let str_fold _ args = match args with [ e ] -> begin match fold_codes e [] with None -> None
      | Some cs -> let b = Buffer.create (List.length cs * 3) in
          List.iter (fun c -> Buffer.add_utf_8_uchar b (Uchar.unsafe_of_int c)) cs;
          mk_str_lit (Buffer.contents b) end | _ -> None

  let other_show = function
    | NatLit v -> Some (`Nat (Nat.to_dec v)) | StrLit s -> Some (`Str s) end
