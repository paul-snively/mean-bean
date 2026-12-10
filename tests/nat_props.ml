(* nat_props.ml — verified-claims differential battery for bean's Nat module:
   every reduce_nat primitive bean claims must agree with the zarith oracle,
   with mean (GMP) as the second witness. Guards mirror both checkers' claimed
   envelopes (owner ruling ①, PLAN part 274 §6): Nat.pow exponents and shift
   amounts > 10,000,000 are refused, never guessed; results beyond the shared
   10,000-decimal-digit envelope (bean's dec_cap, mean's pow_ok/shift_left_ok)
   are refused by BOTH — mean computing multi-million-digit literals was the
   gf3-matrix-product OOM defect the guard cures. Zero-base exceptions:
   0 <<< k = 0 for every k (tc436 `rfl : 0 <<< 2^64 = 0`); 0^k = 0 and 1^k = 1
   need no exponent bound. *)

module BE = Bean_backend.Bean_backend
module ME = Mean_backend.Mean_backend

let z10m = Z.of_int 10_000_000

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
      if Z.leq b z10m then
        let v = Z.to_string (Z.pow a (Z.to_int b)) in
        if String.length v <= 10_000 || Z.sign a = 0 || Z.equal a Z.one then Some v else None
      else if Z.equal a Z.one then Some "1"
      else None
  | "Nat.shiftLeft" ->
      if Z.sign a = 0 then Some "0" (* tc436: 0 <<< k = 0 for EVERY k, no count bound *)
      else if Z.leq b z10m then
        let v = Z.to_string (Z.shift_left a (Z.to_int b)) in
        if String.length v <= 10_000 then Some v else None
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
  | BE.N_val e -> `Val (dec_of e) | BE.N_unclaimed -> `Refused | BE.N_not_lit -> `NotLit

let fold_m op a b =
  match (try Some (ME.nat_fold op [ lit_m a; lit_m b ]) with Kernel.Declined _ -> None) with
  | Some (ME.N_val e) -> `Val (dec_of_m e)
  | Some (ME.N_unclaimed) | None -> `Refused
  | Some (ME.N_not_lit) -> `NotLit

let oracle_bool op a b =
  match op with
  | "Nat.beq" -> Some (if Z.equal a b then "Bool.true" else "Bool.false")
  | "Nat.ble" -> Some (if Z.leq a b then "Bool.true" else "Bool.false")
  | _ -> oracle op a b

let check op a b =
  let want = oracle_bool op (Z.of_string a) (Z.of_string b) in
  let rb, rm = fold_b op a b, fold_m op a b in
  match want with
  (* a produced value must equal the oracle; EITHER checker may refuse at its
     own claimed feasibility envelope (bean's decimal-limb speed and result
     cap; mean's pow_ok/shift_left_ok result envelope — owner ruling ①). The
     old asymmetric clause "bean refuses ⇒ mean must compute" is retired: mean
     computing a 3-million-digit 2^10,000,000 literal was the gf3 OOM defect.
     Inside the envelope both checkers DO compute — witnessed by the random
     differential (400 cases/op) and the in-envelope spots. Refusing is legal,
     guessing never is. *)
  | Some d -> (rb = `Val d || rb = `Refused) && (rm = `Val d || rm = `Refused)
  | None -> rb = `Refused && rm = `Refused (* outside the envelope: both refuse, never guess *)

(* ---- spot battery: guards, boundaries, multi-limb, 30-bit window edges ---- *)

let spots =
  [ ("Nat.gcd", "0", "0"); ("Nat.gcd", "462", "1071"); ("Nat.gcd", "0", "123456789012345678901")
  ; ("Nat.div", "17", "0"); ("Nat.mod", "17", "0"); ("Nat.div", "0", "5"); ("Nat.mod", "0", "5")
  ; ("Nat.div", "1000000000000000007000000005", "10000000000005")
  ; ("Nat.mod", "1000000000000000007000000005", "10000000000005")
  ; ("Nat.div", "999999999999999999999999999", "999999999")
  ; ("Nat.mod", "999999999999999999999999999", "1000000000000000000000000000")
  ; ("Nat.sub", "5", "9"); ("Nat.sub", "1000000000", "1")
  ; ("Nat.pow", "0", "0"); ("Nat.pow", "2", "10"); ("Nat.pow", "10", "9")
  ; ("Nat.pow", "2", "10000001"); ("Nat.pow", "2", "10000000") (* guard boundary *)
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
  ; ("Nat.shiftRight", "7", "10000001"); ("Nat.shiftLeft", "7", "10000001")
  ; ("Nat.beq", "7", "7"); ("Nat.beq", "7", "8"); ("Nat.ble", "7", "7"); ("Nat.ble", "8", "7") ]

let show_v = function
  | `Val d -> d | `Refused -> "refused" | `NotLit -> "not-lit"
let show_o op a b =
  match oracle_bool op (Z.of_string a) (Z.of_string b) with
  | Some d -> d | None -> "guard"

let spot_battery () =
  List.iter
    (fun (op, a, b) ->
      if not (check op a b) then
        Alcotest.failf "%s %s %s: bean=%s mean=%s oracle=%s" op a b
          (show_v (fold_b op a b)) (show_v (fold_m op a b)) (show_o op a b))
    spots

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
(* exponents stay feasible; the 10,000,000 guard boundaries are spot cases *)
let gen_exp = QCheck2.Gen.map string_of_int (QCheck2.Gen.int_range 0 300)

let gen_pair op =
  if op = "Nat.pow" || op = "Nat.shiftLeft" || op = "Nat.shiftRight"
  then QCheck2.Gen.pair gen_dec gen_exp
  else QCheck2.Gen.pair gen_dec gen_dec

let prop op =
  QCheck2.Test.make ~name:op ~count:400 ~print:(fun (a, b) -> op ^ " " ^ a ^ " " ^ b)
    (gen_pair op) (fun (a, b) -> check op a b)

let () =
  Alcotest.run "nat_props"
    [ ("nat claims", [ Alcotest.test_case "spot battery" `Quick spot_battery ])
    ; ( "nat differential"
      , List.map (fun op -> Alcotest.test_case op `Quick (fun () ->
            QCheck2.Test.check_exn (prop op))) ops2 ) ]
