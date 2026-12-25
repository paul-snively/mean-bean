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

  type opaque = NatLit of Nat.t | StrLit of string | BALit of string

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
  let arena_cap = 2_000_000 (* P-441c: init-scale exports exceed 1M App products; intern resets
    destroy physical identity (Lean's ExprCache amortization) and force re-walks *)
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
  and pj_t = Hashtbl.create 256 and ap_t = Hashtbl.create 4096 and bl_t = Hashtbl.create 64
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
    | StrLit a, StrLit b -> String.equal a b | BALit a, BALit b -> String.equal a b
    | _ -> false
  let other_type = function NatLit _ -> Some (mk_const "Nat" []) | StrLit _ -> Some (mk_const "String" [])
    | BALit _ -> Some (mk_const "ByteArray" [])
  let expand_other _ = None

  (* hook result tags (structurally match BACKEND) *)
  type nat_out = N_val of expr | N_not_lit   (* no N_unclaimed: backends never abstain (ruling 12a) *)
  type offset = O_zero | O_pred of expr | O_none

  (* Lean's reduce_nat name list gates the whnf seam; bean VERIFIES all
     fourteen primitives. P-441s guards mirror tc436 (4.38.0-rc1 as pinned): pow/shiftLeft counts
     must fit UINT32 (refused = REJECT, `get_count_arg`), numerals are 128 MB size-capped verdicts;
     shiftRight unguarded (huge k: exact 0); Nat.mod x 0 = x but Nat.div x 0 = 0 (measured by `rfl` under
     4.36.0 and 4.38.0-rc1; PLAN 440: the old claim was a live false-accept).
     Non-literals fall through. *)
  let nat_arity n =
    match n with
    | "Nat.succ" | "ByteArray.size" -> Some 1
    | "Nat.add" | "Nat.sub" | "Nat.mul" | "Nat.pow" | "Nat.gcd" | "Nat.mod" | "Nat.div"
    | "Nat.beq" | "Nat.ble" | "Nat.land" | "Nat.lor" | "Nat.xor"
    | "Nat.shiftLeft" | "Nat.shiftRight" | "ByteArray.getAsNat!" -> Some 2
    | _ -> None
  (* P-441s: the count guard is now uint32_count (Lean's get_count_arg mirror, defined
     below with the numeral-size caps); the old 10_000_000 small_count is retired. *)
  (* tc436:643/696: shiftRight unguarded; k beyond any limb array: exact 0 *)
  let int_count v = match Array.length v with
    | 0 -> Some 0
    | 1 -> Some v.(0) | 2 -> Some (v.(1) * Nat.base + v.(0))  (* < 10^18 < max_int *)
    | _ -> None                             (* k >= 10^18 > bits of any a *)
  (* P-441s (measured 2026-12-22, pinned leanchecker v4.38.0-rc1): the official kernel enforces a
     128 MB numeral-size cap (LEAN_NAT_MAX_SIZE_DEFAULT, kernel/type_checker.cpp:38) and that cap is
     a VERDICT, not a resource event: count args to Nat.pow/Nat.shiftLeft must fit UINT32
     (get_count_arg, :303); reduce_pow refuses when size(base) > cap/k; reduce_shiftLeft when
     size(v)+k/8+1 > cap (count guard skipped for a zero base); add/sub/mul/succ check the computed
     result; infer_lit caps source literals too. bugs/nat-pow-huge: official rc=1 in <10 s where
     ruling-12a's grind-to-OOM gave bean rc=124 — a timeout divergence, now cured. bean limbs are
     limb-array mirror in nat_bytes below (base-10^9 limbs vs Lean's 64-bit GMP limbs). Ruling 12a's pow_big/grind_shift grind machinery is retired with it. *)
  let nat_cap_bytes = 128 * 1024 * 1024
  (* nat_size_in_bytes mirror: Lean measures mpz_size * 8 (64-bit GMP limbs). bean stores base-10^9
     limbs (30 bits each): value bits = (n-1)*30 + top-limb bits; 8 * ceil(bits/64) is the same
     quantity for the same value, so guard outcomes match Lean bit-for-bit. *)
  let rec limb_bits x k = if x = 0 then k else limb_bits (x lsr 1) (k + 1)
  let nat_bytes v = match Array.length v with
    | 0 -> 0
    | n -> 8 * ((n - 1) * 30 + limb_bits v.(n - 1) 0 + 63) / 64
  let nat_count_reject op = raise (Kernel.TypeError
    ("the kernel refused to evaluate `" ^ op ^ "` because its second argument does not fit in a 32-bit unsigned integer"))
  let nat_size_reject op = raise (Kernel.TypeError
    ("the kernel refused to evaluate `" ^ op ^ "` because the result would exceed the maximum numeral size; increase the LEAN_NAT_MAX_SIZE environment variable to allow it"))
  let check_nat_result op v = if nat_bytes v > nat_cap_bytes then nat_size_reject op else v
  let uint32_count v = match Array.length v with
    (* Lean's get_count_arg tests the VALUE's uint32 range over GMP 64-bit limbs. bean's 10^9-base
       limbs put every count in [10^9, 2^32) in 2 limbs (part 453; other/nat-pow-base-zero-one:
       official accepts the exponent 2^32-1, bean's 1-limb read false-rejected it). 3 limbs >= 10^18
       > 2^32-1, so the window is complete. *)
    | 0 -> Some 0
    | 1 -> Some v.(0)                              (* < 10^9 < 2^32 always *)
    | 2 -> let k = v.(1) * Nat.base + v.(0) in if k <= 4294967295 then Some k else None
    | _ -> None
  let lit_of v = hc (Nat.to_dec v) nl_t (Other (NatLit v))

  let as_nat e = match e.view with
    | Other (NatLit v) -> Some v
    | Const ("Nat.zero", []) -> Some [||] (* Lean is_nat_lit_ext *)
    | _ -> None
  let mk_bool b = mk_const (if b then "Bool.true" else "Bool.false") [] let nat_fold_nat name args =
    match name, List.map as_nat args with
    | "Nat.succ", [ Some a ] -> N_val (lit_of (check_nat_result "Nat.succ" (Nat.add a [| 1 |]))) | op, [ Some a; Some b ] -> (match op with
         | "Nat.add" -> N_val (lit_of (check_nat_result "Nat.add" (Nat.add a b)))
         | "Nat.sub" -> N_val (lit_of (check_nat_result "Nat.sub" (Nat.sub a b)))
         | "Nat.mul" -> N_val (lit_of (check_nat_result "Nat.mul" (Nat.mul a b))) | "Nat.beq" -> N_val (mk_bool (Nat.cmp a b = 0))
         | "Nat.ble" -> N_val (mk_bool (Nat.cmp a b <= 0)) | "Nat.gcd" -> N_val (lit_of (Nat.gcd a b))
         | "Nat.div" when Nat.is_zero b -> N_val (lit_of [||]) (* Lean Nat.div x 0 = 0 *)
         | "Nat.mod" when Nat.is_zero b -> N_val (lit_of a) (* Lean Nat.mod x 0 = x *)
         | "Nat.div" -> N_val (lit_of (fst (Nat.div_mod a b)))
         | "Nat.mod" -> N_val (lit_of (snd (Nat.div_mod a b))) | "Nat.land" -> N_val (lit_of (Nat.logand a b))
         | "Nat.lor" -> N_val (lit_of (Nat.logor a b)) | "Nat.xor" -> N_val (lit_of (Nat.logxor a b))
          | "Nat.pow" -> (match uint32_count b with
              (* P-441s mirrors Lean's reduce_pow: count guard FIRST (Lean throws before any base
                 fast path — 1^(2^32) is refused too), then base 1/0 fast paths (0^0 = 1 stays
                 Lean's GMP convention via pow_small), then the size(base) > cap/k pre-check
                 (Lean's `base > 1 && k != 0`), then compute with a final result cap. *)
              | None -> nat_count_reject "Nat.pow"
              | Some k -> if Nat.cmp a [| 1 |] = 0 then N_val (lit_of [| 1 |])
                          else if Nat.is_zero a && k > 0 then N_val (lit_of [||])
                          else if k > 0 && nat_bytes a > nat_cap_bytes / k then nat_size_reject "Nat.pow"
                          else N_val (lit_of (check_nat_result "Nat.pow" (Nat.pow_small a k))))
          | "Nat.shiftLeft" -> (match uint32_count b with
              (* P-441s mirrors reduce_shiftLeft: the zero base skips the count guard (measured
                 4.36 and 4.38: `rfl : 0 <<< 2^64 = 0` accepts); nonzero base gets the count guard
                 then the size check size(v) + k/8 + 1 <= cap. *)
              | Some k -> if Nat.is_zero a then N_val (lit_of [||])
                          else if nat_bytes a + k / 8 + 1 > nat_cap_bytes then nat_size_reject "Nat.shiftLeft"
                          else N_val (lit_of (check_nat_result "Nat.shiftLeft" (Nat.shift_left a k)))
              | None -> if Nat.is_zero a then N_val (lit_of [||]) else nat_count_reject "Nat.shiftLeft")
         | "Nat.shiftRight" -> (match int_count b with
             | Some k -> N_val (lit_of (Nat.shift_right a k)) | None -> N_val (lit_of [||])) | _ -> N_not_lit)
    | _ -> N_not_lit
  (* PART-451: Lean 4.38 reduce_byte_array_size (type_checker.cpp:685) and reduce_byte_array_get_as_nat
     (:691) ride the same name-keyed fold seam as the Nat ops: the kernel already whnf'd the args,
     so a non-literal head arg means N_not_lit -> ordinary delta of the export's own body.
     getAsNat! is TOTAL in Lean: an out-of-range or non-small index yields the literal 0. *)
  let ba_byte v = match Array.length v with
    | 0 -> Some 0 | 1 -> Some v.(0) | 2 -> Some (v.(1) * Nat.base + v.(0)) | _ -> None
  let nat_fold name args = match name, args with
    | "ByteArray.size", [ e1 ] -> begin match e1.view with Other (BALit b) ->
        N_val (lit_of (Nat.of_int (String.length b))) | _ -> N_not_lit end
    | "ByteArray.getAsNat!", [ e1; e2 ] -> begin match e1.view, as_nat e2 with
        | Other (BALit b), Some v -> begin if Nat.cmp v (Nat.of_int (String.length b)) >= 0
            then N_val (lit_of [||])
            else match ba_byte v with Some i -> N_val (lit_of (Nat.of_int (Char.code b.[i]))) | None -> N_not_lit end
        | _ -> N_not_lit end
    | _ -> nat_fold_nat name args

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
    | StrLit s -> begin match str_chain s with Some c -> Some (`Whnf c) | None -> None end
    | BALit _ -> None (* PART-451: ByteArray literals iota-expand via eta_expand mk(Proj e) exactly
        like Lean 4.38 to_cnstr_when_structure/expand_eta_struct (inductive.h:56-73) — no ctor_form *)

  let mk_nat_lit s = Option.map (fun v ->
    if nat_bytes v > nat_cap_bytes then raise (Kernel.TypeError
      "numeral size exceeds the maximum; increase the LEAN_NAT_MAX_SIZE environment variable to allow it")
    else lit_of v) (Nat.of_dec s) (* P-441s: infer_lit mirror — source literals are size-capped too *)
  (* P-441r (measured 2026-12-22, pinned leanchecker v4.38.0-rc1): Lean's export loader treats
     string literals as byte data — malformed UTF-8 reaches TYPE CHECKING and is rejected there by
     literal comparison (other/str-* battery: official rc=1 quoting the literal; str-nul shows the
     NUL literal accepted as DATA, the decl rejected for a real type mismatch). bean mirrors this
     byte-transparency: the is_valid_utf_8 scan gate used to DECLINE 8 other/str-* fixtures that the
     official kernel REJECTS — same direction, wrong verdict class; now they reject kernel-side on
     their actual defects. bean's claims: literal length <= 1 MB (no board fixture approaches it). *)
  let mk_str_lit s =
    if String.length s > 1_000_000 then None
    else Some (hc s sl_t (Other (StrLit s)))
  (* P-451 (loader semantics from the pinned toolchain, LeanExport/Scan/Records.lean:80,115):
     a byteArrayVal must be a quoted string of LOWERCASE hex digit pairs; anything else is a
     LOAD failure (bean declines — Lean's own reader throws badByteArrayVal, no kernel verdict). *)
  let hex_digit c = if c >= '0' && c <= '9' then Char.code c - 48
    else if c >= 'a' && c <= 'f' then Char.code c - 87 else -1
  let mk_ba_lit s = let n = String.length s in if n mod 2 <> 0 then None else
    let b = Buffer.create (n / 2) in
    let rec go i = if i >= n then Some (Buffer.contents b) else
      let x = hex_digit s.[i] and y = hex_digit s.[i + 1] in
      if x < 0 || y < 0 then None else (Buffer.add_char b (Char.chr (x * 16 + y)); go (i + 2)) in
    match go 0 with Some bytes -> Some (hc bytes bl_t (Other (BALit bytes))) | None -> None
  (* byte_array_lit_data (pinned expr.cpp:1379-1389): the reduct of e.1 on a ByteArray literal is
     Array.mk ∘ List.cons of UInt8.ofNat byte literals, folded from the LAST byte backwards over the
     persistent constants (Level.zero universes, element type UInt8 — :1406-1411). string_lit_bytes
     (:1373): e.1 of a String literal is the ByteArray literal of its UTF-8 bytes — the stored string
     already IS those bytes. *)
  let ba_data b = let cons e r = mk_app (mk_app (mk_app (mk_const "List.cons" [LZero]) (mk_const "UInt8" [])) e) r in
    let rec go i acc = if i < 0 then acc else
      go (i - 1) (cons (mk_app (mk_const "UInt8.ofNat" []) (lit_of (Nat.of_int (Char.code b.[i])))) acc) in
    mk_app (mk_app (mk_const "Array.mk" [LZero]) (mk_const "UInt8" []))
      (go (String.length b - 1) (mk_app (mk_const "List.nil" [LZero]) (mk_const "UInt8" [])))
  let proj_of_other sn i o = match (sn, i, o) with
    | "ByteArray", 0, BALit b -> Some (ba_data b)
    | "String", 0, StrLit s -> Some (hc s bl_t (Other (BALit s)))
    | _ -> None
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
    | NatLit v -> Some (`Nat (Nat.to_dec v)) | StrLit s -> Some (`Str s) | BALit _ -> None end
