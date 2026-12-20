(* nat_props.ml — verified-claims differential battery for the Nat fold: bean's native bignum
   fold and mean's Zarith fold must agree with the zarith oracle AND with Lean 4.38.0-rc1's
   reduce_nat guard semantics (P-441s, measured 2026-12-22 against the pinned leanchecker and its
   kernel source, type_checker.cpp): numerals are capped at 128 MB (LEAN_NAT_MAX_SIZE_DEFAULT);
   Nat.pow/Nat.shiftLeft counts must fit UINT32 (get_count_arg) — the count guard runs FIRST in
   reduce_pow, so even 0^k and 1^k with k > UINT32 are REFUSED (measured m04: official rc=1),
   while 0 <<< k = 0 skips both guards for a zero base (tc436 `rfl : 0 <<< 2^64 = 0`, measured
   4.36 and 4.38). Guarded results are REJECTED VERDICTS (Kernel.TypeError), not resource events:
   the ruling-12a grind machinery (pow_big/grind_shift, the 10,000,000 count guards) is retired —
   under the guards every fold either computes exactly (results <= cap, hence machine-feasible)
   or refuses exactly where Lean refuses. Zero-base laws: 0^k = 0 for k > 0, 1^k = 1, and
   0^0 = 1, Lean's native reduce_nat/GMP convention (both checkers route it through their pow). *)

module BE = Bean_backend.Bean_backend
module ME = Mean_backend.Mean_backend

let zbig = Z.of_string "1000001"        (* battery exponent ceiling for EXACT printed values *)

(* Lean's numeral-size machinery, mirrored exactly: cap 128 MB; byte size = mpz_size * 8 over
   64-bit limbs. Guards and caps are verdicts (`Reject), matching bean's and mean's TypeError. *)
let cap_bytes = 128 * 1024 * 1024
let zbytes z = 8 * ((Z.numbits z + 63) / 64)
let uint_max = Z.of_string "4294967295"

(* zarith oracle: the claimed numeric meaning plus Lean's guards, one line per primitive *)
let oracle op a b =
  match op with
  | "Nat.add" -> let r = Z.add a b in if zbytes r > cap_bytes then `Reject
                 else `Val (Z.to_string r)
  | "Nat.sub" -> let d = Z.sub a b in let r = if Z.sign d < 0 then Z.zero else d in
                 if zbytes r > cap_bytes then `Reject else `Val (Z.to_string r)
  | "Nat.mul" -> let r = Z.mul a b in if zbytes r > cap_bytes then `Reject
                 else `Val (Z.to_string r)
  | "Nat.gcd" -> `Val (Z.to_string (Z.gcd a b))
  (* Lean's kernel div on a zero divisor is 0, NOT the dividend: measured by `rfl` under
     4.36.0 and 4.38.0-rc1 (`Nat.div 7 0 = 0` proves, `= 7` fails) and by the Arena's
     bugs/nat-div-zero fixture (PLAN 440). The old `a` here mirrored bean's false-accept bug. *)
  | "Nat.div" -> `Val (Z.to_string (if Z.equal b Z.zero then Z.zero else Z.div a b))
  | "Nat.mod" -> `Val (Z.to_string (if Z.equal b Z.zero then a else Z.rem a b))
  | "Nat.land" -> `Val (Z.to_string (Z.(land) a b))
  | "Nat.lor" -> `Val (Z.to_string (Z.(lor) a b))
  | "Nat.xor" -> `Val (Z.to_string (Z.(lxor) a b))
  | "Nat.pow" ->
      if Z.gt b uint_max then `Reject (* get_count_arg, FIRST: 0^k and 1^k refused too (m04) *)
      else if Z.equal a Z.one then `Val "1"
      else if Z.sign a = 0 then if Z.sign b = 0 then `Val "1" else `Val "0"
      else if Z.sign b > 0 && Z.gt (Z.of_int (zbytes a)) (Z.div (Z.of_int cap_bytes) b) then `Reject (* size(base) > cap/k, Lean's k != 0 guard *)
      else if Z.gt b zbig then `Far (* exact but beyond printing budget: both must still compute *)
      else `Val (Z.to_string (Z.pow a (Z.to_int b)))
  | "Nat.shiftLeft" ->
      if Z.sign a = 0 then `Val "0" (* zero base skips both guards: the tc436 law *)
      else if Z.gt b uint_max then `Reject
      else if Z.gt (Z.add (Z.add (Z.of_int (zbytes a)) (Z.div b (Z.of_int 8))) Z.one)
                   (Z.of_int cap_bytes) then `Reject
      else if Z.gt b zbig then `Far
      else `Val (Z.to_string (Z.shift_left a (Z.to_int b)))
  (* tc436:696: shiftRight is unguarded; shifting past a's bits is exactly 0 *)
  | "Nat.shiftRight" ->
      if Z.leq (Z.of_int (Z.numbits a)) b then `Val "0"
      else `Val (Z.to_string (Z.shift_right a (Z.to_int b)))
  | _ -> `Unreach

let ops2 = [ "Nat.add"; "Nat.sub"; "Nat.mul"; "Nat.gcd"; "Nat.div"; "Nat.mod"
           ; "Nat.land"; "Nat.lor"; "Nat.xor"; "Nat.beq"; "Nat.ble"
           ; "Nat.pow"; "Nat.shiftLeft"; "Nat.shiftRight" ]

let lit_b s = match BE.mk_nat_lit s with Some e -> e | None -> assert false
let lit_m s = match ME.mk_nat_lit s with Some e -> e | None -> assert false

let dec_of e =
  match BE.view e with
  | BE.Other o -> (match BE.other_show o with Some (`Nat d) -> d | _ -> "<other>")
  | BE.Const (n, []) -> n (* Bool literals from beq/ble *)
  | _ -> "<notlit>"

let dec_of_m e =
  match ME.view e with
  | ME.Other o -> (match ME.other_show o with Some (`Nat d) -> d | _ -> "<other>")
  | ME.Const (n, []) -> n
  | _ -> "<notlit>"

let fold_b op a b =
  try match BE.nat_fold op [ lit_b a; lit_b b ] with
  | BE.N_val e -> `Val (dec_of e) | BE.N_not_lit -> `NotLit
  with Kernel.TypeError _ -> `Reject (* P-441s: a guard refusal is a verdict, not a crash *)

let fold_m op a b =
  try match ME.nat_fold op [ lit_m a; lit_m b ] with
  | ME.N_val e -> `Val (dec_of_m e) | ME.N_not_lit -> `NotLit
  with Kernel.TypeError _ -> `Reject

let oracle_bool op a b =
  match op with
  | "Nat.beq" -> `Val (if Z.equal a b then "Bool.true" else "Bool.false")
  | "Nat.ble" -> `Val (if Z.leq a b then "Bool.true" else "Bool.false")
  | _ -> oracle op a b

let check op a b =
  let want = oracle_bool op (Z.of_string a) (Z.of_string b) in
  let rb, rm = fold_b op a b, fold_m op a b in
  match want with
  (* Exactness contract (owner law 2026-12-21): every battery case ends either `Val (the exact
     oracle value from both checkers) or `Reject (both refuse exactly where Lean's guards refuse).
     `Far = exact-compute cases beyond the printing budget: both checkers must produce a value. *)
  | `Val d -> rb = `Val d && rm = `Val d
  | `Reject -> rb = `Reject && rm = `Reject
  | (`Far | `Unreach) -> rb <> `NotLit && rm <> `NotLit

(* ---- spot battery: boundaries, multi-limb, 30-bit window edges, guard verdicts ---- *)

let spots =
  [ ("Nat.gcd", "0", "0"); ("Nat.gcd", "462", "1071"); ("Nat.gcd", "0", "123456789012345678901")
  ; ("Nat.div", "17", "0"); ("Nat.mod", "17", "0"); ("Nat.div", "0", "5"); ("Nat.mod", "0", "5")
  ; ("Nat.div", "1000000000000000007000000005", "10000000000005")
  ; ("Nat.mod", "1000000000000000007000000005", "10000000000005")
  ; ("Nat.div", "999999999999999999999999999", "999999999")
  ; ("Nat.mod", "999999999999999999999999999", "1000000000000000000000000000")
  ; ("Nat.sub", "5", "9"); ("Nat.sub", "1000000000", "1")
  ; ("Nat.pow", "0", "0"); ("Nat.pow", "2", "10"); ("Nat.pow", "10", "9")
  ; ("Nat.pow", "2", "100001"); ("Nat.pow", "2", "100000") (* inside the guards: COMPUTED *)
  (* count guard FIRST, measured m04 (official rc=1): even zero/one bases refused at k > UINT32 *)
  ; ("Nat.pow", "0", "1000000000000000000"); ("Nat.pow", "1", "1000000000000000000")
  ; ("Nat.pow", "2", "4294967296") (* k = 2^32: count refusal *)
  ; ("Nat.pow", "2", "4294967295") (* k = UINT32_MAX: count passes, size(base) 8 > cap/k = 0 *)
  ; ("Nat.pow", "2", "33554432")  (* size(base) 8 > cap/k = 4 *)
  ; ("Nat.pow", "2", "16777217")  (* size(base) 8 > cap/k = 7 — one past the feasible 2^24 edge *)
  ; ("Nat.pow", "10", "100000000") (* 8 > cap/k = 1 *)
  ; ("Nat.land", "2147483648", "2147483647"); ("Nat.lor", "2147483648", "2147483647")
  ; ("Nat.xor", "12345678901234567890", "12345678901234567890")
  ; ("Nat.land", "1073741823", "4294967296"); ("Nat.lor", "0", "12345")
  ; ("Nat.shiftLeft", "1", "100"); ("Nat.shiftLeft", "0", "5000"); ("Nat.shiftLeft", "3", "29")
  ; ("Nat.shiftLeft", "0", "10000001") (* zero-base law, NO count bound: the nat-shift-huge cure *)
  ; ("Nat.shiftLeft", "0", "1000000000000000000") (* zero base skips the count guard too *)
  ; ("Nat.shiftLeft", "1", "4294967296") (* count refusal *)
  ; ("Nat.shiftLeft", "1", "4294967295") (* 8 + k/8 + 1 > cap: size refusal *)
  ; ("Nat.shiftLeft", "2", "1073741824") (* k fits UINT32; 8 + 134217728 + 1 > cap: size refusal *)
  ; ("Nat.shiftLeft", "3", "30"); ("Nat.shiftLeft", "3", "31")
  ; ("Nat.shiftRight", "1099511627776", "40"); ("Nat.shiftRight", "3", "1")
  ; ("Nat.shiftRight", "3", "2"); ("Nat.shiftRight", "3", "3"); ("Nat.shiftRight", "5", "100")
  ; ("Nat.shiftRight", "123456789012345678901234567890", "90")
  ; ("Nat.shiftLeft", "123456789012345678901234567", "89")
  ; ("Nat.shiftRight", "7", "10000001"); ("Nat.shiftLeft", "7", "100001")
  ; ("Nat.beq", "7", "7"); ("Nat.beq", "7", "8"); ("Nat.ble", "7", "7"); ("Nat.ble", "8", "7") ]

(* ---- Slow battery: bigger exact results (bean schoolbook cost ~ limbs^2) ---- *)

let slow_spots =
  [ ("Nat.pow", "2", "1000001"); ("Nat.pow", "3", "100001")
  ; ("Nat.shiftLeft", "7", "1000001"); ("Nat.shiftLeft", "123456789012345678901234567890", "1000001") ]

let grind_note () =
  (* P-441s retires the unbounded-fold resource class for these ops: the Lean guards refuse exactly
     where Lean refuses (exit-1 verdict class), and every guarded result is <= 128 MB — computable.
     No unit test can or should allocate near the cap; near-cap ACCEPT verdicts are witnessed at the
     fixture level instead (bugs/nat-shift-huge official rc=0; the size-guard refusals land on
     bugs/nat-pow-huge, official rc=1 in <10 s). The remaining OOM class lives in the kernel's
     evaluation loop (deep-n36/pair-n21 rows, gf3-matrix-product), not in the fold. *)
  ()

let show_v = function
  | `Val d -> d | `NotLit -> "not-lit" | `Reject -> "REJECTED" | `Far -> "far"
let show_o op a b =
  match oracle_bool op (Z.of_string a) (Z.of_string b) with
  | `Val d -> d | `Reject -> "REJECT (Lean guard)" | `Far -> "exact-beyond-print" | `Unreach -> "battery-unreachable"

let spot_battery () =
  List.iter
    (fun (op, a, b) ->
      if not (check op a b) then
        Alcotest.failf "%s %s %s: bean=%s mean=%s oracle=%s" op a b
          (show_v (fold_b op a b)) (show_v (fold_m op a b)) (show_o op a b))
    spots

let slow_battery () =
  List.iter
    (fun (op, a, b) ->
      if not (check op a b) then
        Alcotest.failf "slow: %s %s %s: bean=%s mean=%s oracle=%s" op a b
          (show_v (fold_b op a b)) (show_v (fold_m op a b)) (show_o op a b))
    slow_spots

(* ---- random differential: small ints and multi-limb decimal strings ---- *)

let gen_dec =
  QCheck2.Gen.oneof_weighted
    [ (3, QCheck2.Gen.map string_of_int (QCheck2.Gen.int_range 0 5000))
    ; (1, QCheck2.Gen.map string_of_int (QCheck2.Gen.int_range 999999990 1000000010))
    ; (2, QCheck2.Gen.map
        (fun (x, y, z) ->
          let s = Printf.sprintf "%d%09d%09d" (x mod 1000) y z in
          if s = "" then "0" else s)
        (QCheck2.Gen.triple QCheck2.Gen.nat QCheck2.Gen.nat QCheck2.Gen.nat)) ]
(* exponents stay feasible; the guard verdicts are exercised by the spot battery *)
let gen_exp = QCheck2.Gen.map string_of_int (QCheck2.Gen.int_range 0 300)

let gen_pair op =
  if op = "Nat.pow" || op = "Nat.shiftLeft" || op = "Nat.shiftRight"
  then QCheck2.Gen.pair gen_dec gen_exp
  else QCheck2.Gen.pair gen_dec gen_dec

let prop op =
  QCheck2.Test.make ~name:op ~count:400 ~print:(fun (a, b) -> op ^ " " ^ a ^ " " ^ b)
    (gen_pair op) (fun (a, b) -> check op a b)

let () =
  let _ = grind_note in
  Alcotest.run "nat_props"
    [ ("nat claims", [ Alcotest.test_case "spot battery" `Quick spot_battery
                     ; Alcotest.test_case "slow spots" `Slow slow_battery ])
    ; ( "nat differential"
      , List.map (fun op -> Alcotest.test_case op `Quick (fun () ->
            QCheck2.Test.check_exn (prop op))) ops2 ) ]
