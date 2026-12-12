(* nat_props.ml — verified-claims differential battery for bean's Nat module:
   every reduce_nat primitive bean claims must agree with the zarith oracle,
   with mean (GMP) as the second witness. Contract per owner ruling 2026-12-12a
   (PLAN 347): the fold NEVER refuses and never abstains — it computes the exact
   value or (for results larger than a machine's memory) grinds into a resource
   failure; the old "claimed envelope" refusals (10,000-digit dec_cap, the
   10,000,000 pow/shift guards) are retired with the guards. The battery thus
   tests exact agreement on every input both checkers can compute in test time
   (Quick: results up to ~10^5 digits; Slow: up to ~10^6 digits, bean's
   schoolbook cost grows quadratically in limbs) plus a witnessed resource
   case: bean's pow_big on an unrepresentable exponent must raise Out_of_memory
   (exit-3 class in the drivers), and the zero-base laws stay unbounded:
   0 <<< k = 0 for every k (tc436 `rfl : 0 <<< 2^64 = 0`); 0^k = 0 for k > 0,
   1^k = 1 for every k — and 0^0 = 1, Lean's native reduce_nat/GMP convention
   (mean agrees; bean's fast paths must route 0^0 through pow_small). *)

module BE = Bean_backend.Bean_backend
module ME = Mean_backend.Mean_backend

let zbig = Z.of_string "1000001"        (* battery exponent ceiling (see header) *)

(* zarith oracle: the claimed numeric meaning, one line per primitive *)
let oracle op a b =
  match op with
  | "Nat.add" -> Some (Z.to_string (Z.add a b))
  | "Nat.sub" -> let d = Z.sub a b in Some (Z.to_string (if Z.sign d < 0 then Z.zero else d))
  | "Nat.mul" -> Some (Z.to_string (Z.mul a b))
  | "Nat.gcd" -> Some (Z.to_string (Z.gcd a b))
  | "Nat.div" -> Some (Z.to_string (if Z.equal b Z.zero then a else Z.div a b))
  | "Nat.mod" -> Some (Z.to_string (if Z.equal b Z.zero then a else Z.rem a b))
  | "Nat.land" -> Some (Z.to_string (Z.(land) a b))
  | "Nat.lor" -> Some (Z.to_string (Z.(lor) a b))
  | "Nat.xor" -> Some (Z.to_string (Z.(lxor) a b))
  | "Nat.pow" ->
      if Z.leq b zbig then Some (Z.to_string (Z.pow a (Z.to_int b)))
      else if Z.sign a = 0 then Some "0" else if Z.equal a Z.one then Some "1"
      else None (* beyond battery reach: exercised by the grind battery instead *)
  | "Nat.shiftLeft" ->
      if Z.sign a = 0 then Some "0" (* tc436: 0 <<< k = 0 for EVERY k, no count bound *)
      else if Z.leq b zbig then Some (Z.to_string (Z.shift_left a (Z.to_int b)))
      else None
  (* tc436:696: shiftRight is unguarded; shifting past a's bits is exactly 0 *)
  | "Nat.shiftRight" ->
      if Z.leq (Z.of_int (Z.numbits a)) b then Some "0"
      else Some (Z.to_string (Z.shift_right a (Z.to_int b)))
  | _ -> None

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
  match BE.nat_fold op [ lit_b a; lit_b b ] with
  | BE.N_val e -> `Val (dec_of e) | BE.N_not_lit -> `NotLit

let fold_m op a b =
  match ME.nat_fold op [ lit_m a; lit_m b ] with
  | ME.N_val e -> `Val (dec_of_m e) | ME.N_not_lit -> `NotLit

let oracle_bool op a b =
  match op with
  | "Nat.beq" -> Some (if Z.equal a b then "Bool.true" else "Bool.false")
  | "Nat.ble" -> Some (if Z.leq a b then "Bool.true" else "Bool.false")
  | _ -> oracle op a b

let check op a b =
  let want = oracle_bool op (Z.of_string a) (Z.of_string b) in
  let rb, rm = fold_b op a b, fold_m op a b in
  match want with
  (* Ruling 12a: both checkers must produce the exact value for every battery
     case — the fold computes or grinds, never refuses, never guesses. Oracle
     None marks cases outside battery reach (handled by the grind battery),
     never a license for abstention. *)
  | Some d -> rb = `Val d && rm = `Val d
  | None -> rb <> `NotLit && rm <> `NotLit

(* ---- spot battery: boundaries, multi-limb, 30-bit window edges, unbounded laws ---- *)

let spots =
  [ ("Nat.gcd", "0", "0"); ("Nat.gcd", "462", "1071"); ("Nat.gcd", "0", "123456789012345678901")
  ; ("Nat.div", "17", "0"); ("Nat.mod", "17", "0"); ("Nat.div", "0", "5"); ("Nat.mod", "0", "5")
  ; ("Nat.div", "1000000000000000007000000005", "10000000000005")
  ; ("Nat.mod", "1000000000000000007000000005", "10000000000005")
  ; ("Nat.div", "999999999999999999999999999", "999999999")
  ; ("Nat.mod", "999999999999999999999999999", "1000000000000000000000000000")
  ; ("Nat.sub", "5", "9"); ("Nat.sub", "1000000000", "1")
  ; ("Nat.pow", "0", "0"); ("Nat.pow", "2", "10"); ("Nat.pow", "10", "9")
  ; ("Nat.pow", "2", "100001"); ("Nat.pow", "2", "100000") (* old guard boundaries: now COMPUTED *)
  ; ("Nat.pow", "0", "1000000000000000000"); ("Nat.pow", "1", "1000000000000000000")
  ; ("Nat.land", "2147483648", "2147483647"); ("Nat.lor", "2147483648", "2147483647")
  ; ("Nat.xor", "12345678901234567890", "12345678901234567890")
  ; ("Nat.land", "1073741823", "4294967296"); ("Nat.lor", "0", "12345")
  ; ("Nat.shiftLeft", "1", "100"); ("Nat.shiftLeft", "0", "5000"); ("Nat.shiftLeft", "3", "29")
  ; ("Nat.shiftLeft", "0", "10000001") (* zero-base law, no count bound: the nat-shift-huge cure *)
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
  (* The unbounded-fold resource class (bean pow_big on 2^(10^18) raising Out_of_memory; mean/GMP
     aborting) is NOT a unit test: the allocation attempts would transiently consume the CI runner
     and GMP's abort is uncatchable in-process. It is witnessed instead at the P9 torture legs
     (deep-n36/pair-n21 OOM-class rows and the gf3-matrix-product paired run, PLAN 347/349).
     Structurally the contract is compile-enforced: nat_out has no abstention constructor. *)
  ()

let show_v = function
  | `Val d -> d | `NotLit -> "not-lit"
let show_o op a b =
  match oracle_bool op (Z.of_string a) (Z.of_string b) with
  | Some d -> d | None -> "battery-unreachable"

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
(* exponents stay feasible; unbounded behavior is the grind battery's job *)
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
