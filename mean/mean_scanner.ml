(* mean_scanner.ml — mean's lean4export 3.1.0/3.2.0 streaming ingest (Yojson lines; contracted TCB,
   PLAN part 133): growable FLAT-ARRAY fragment tables (grh-compact's ~93M dense expr fragments
   arrive before use, so id-indexed slots beat Hashtbl chains); same wire grammar as bean_scanner.
   Derive-don't-trust inherited: export flags only decline/reject; all semantics (K, indices,
   recursor shape, iota) are re-derived kernel-side; table ids may only reference earlier slots.
   PART-449 pipeline (owner concurrency conformance): the MAIN instance (B0) scans and registers
   eagerly over the Mean_sched data plane; the kernel CHECK is a pure fold run by wave workers on
   their own backend instances. Workers never parse: a wave dispatch hands them a frozen SNAPSHOT
   of the main tables (arrays + counts, captured at dispatch; the append-only tables are frozen
   for the wave's duration — main does not parse during a synchronous Task.run wave) plus the
   published-declaration log prefix; each worker replays that log into its own env (the same
   cross-instance Obj.repr/Obj.obj decl handoff the V3 probe proved at full-corpus parity), then
   checks its chunk. No drain/help/watermark machinery: dispatch guarantees table coverage, and
   the wave join is the only synchronization point. *)

exception Scan of string (* malformed or outside mean's claims -> exit 2 *)
exception Bad of string  (* policy rejection -> exit 1 *)

open Mean_sched (* json AST + the main-domain scheduler data plane *)

let assoc k j = match j with `Assoc l -> List.assoc_opt k l | _ -> None
let fld k j = Option.value (assoc k j) ~default:(`String "")
(* Bool arm preserves the old parser's true/false -> "true"/"false" mapping *)
let jstr = function `String s -> s | `Bool b -> string_of_bool b
  | _ -> raise (Scan "expected a string")
let jnum = function `Int i -> i | _ -> raise (Scan "expected a number")
let jarr = function `List l -> l | _ -> raise (Scan "expected an array")
let pick msg o cases =
  match List.find_map (fun (k, f) -> Option.map f (assoc k o)) cases with
  | Some v -> v | None -> raise (Scan msg)
let parse_json = Yojson.Safe.from_string (* streaming per-line ingest: yojson does the lexing *)

(* Wave payload, declared OUTSIDE the Scan functor so one type carries it across backend
   instantiations (functor applications are nominally distinct, exactly why the V3 log hands
   published decls over as Obj). hc-built fragment values are structurally identical between
   instantiations, so the arrays cross one Obj.repr/Obj.obj cast per lookup — the same proven
   handoff class as the declaration log, hashed-free, comparison-free. *)
type snap = { snames : string array; slvls : Obj.t; sexprs : Obj.t; nn : int; nl : int; ne : int; fmt : string; log_n : int }
type outcome = Ok of (string * Obj.t) list | Err of string * string

module Dyn (V : sig type t val dummy : t val valid : t -> bool end) = struct
  (* dense growable id-indexed table; unwritten slots and out-of-range ids are
     rejected — a fragment may only reference an earlier defined fragment *)
  type t = { mutable a : V.t array }
  let create () = { a = Array.init 4096 (fun _ -> V.dummy) }
  let set t i v =
    if i >= Array.length t.a then begin
      let cap = ref (2 * Array.length t.a) in while !cap <= i do cap := 2 * !cap done;
      let old = t.a in t.a <- Array.init !cap (fun j -> if j < Array.length old then old.(j) else V.dummy)
    end;
    t.a.(i) <- v
  let get t i d =
    if i >= Array.length t.a || not (V.valid t.a.(i)) then
      raise (Scan (Printf.sprintf "reference to undefined %s id %d" d i));
    t.a.(i)
end

module Scan (B : Kernel.BACKEND) = struct
  module K = Kernel.Make (B)
  open Kernel
  open K

  (* sentinels: values no legal export produces -> unwritten slots are never a defined fragment *)
  module Names = Dyn (struct type t = string let dummy = "\000nb" let valid s = not (s == dummy) end)
  module Lvls = Dyn (struct type t = B.level let dummy = B.mk_param_level "\000lv"
    let valid l = not (B.level_eq l dummy) end)
  module Exprs = Dyn (struct type t = B.expr let dummy = B.mk_bvar (-1) let valid e = not (B.view e = B.BVar (-1)) end)

  (* per-fragment meta for the dep-closure walk — filled by add_expr, MAIN registration only *)
  let consts_t = Hashtbl.create 8192 and refs_t = Hashtbl.create 8192

  (* P6a (P-5b pattern): COLD name-ordinality tables as pure maps in refs — exact string keys,
     first-wins semantics preserved. HOT id-keyed consts_t/refs_t stay Hashtbl (P-5c measured
     hot-table allocation tax: mean ingest carries ~93M fragments). *)
  module NM = Map.Make (String)
  type t = { names : Names.t; lvls : Lvls.t; exprs : Exprs.t; mutable ord : int;
             name_ord : int NM.t ref; mutable fmt : string
             (* P-441u LeanExport/Parse.lean: name/level/expr indices must be dense-sequential
                (`idx == table.size`) or the loader REJECTS ("... out of order, expected N") *)
             ; mutable ni : int; mutable li : int; mutable ei : int
             ; sched : Sched.t; assist : int -> unit }
  let create sched assist () =
    let sc = { names = Names.create (); lvls = Lvls.create (); exprs = Exprs.create ();
               ord = 0; name_ord = ref NM.empty; fmt = ""; ni = 1; li = 1; ei = 0;
               sched; assist } in
    (* Lean name id 0 = anonymous binder: referenced, never emitted as `in` *)
    Names.set sc.names 0 "";
    (* level 0 is implicit Zero *)
    Lvls.set sc.lvls 0 K.Level.zero;
    sc

  (* {"in":N,"str":{pre,str}} | {"in":N,"num":{pre,i}}; pre 0 is anonymous *)
  let add_name sc id o =
    if id <> sc.ni then raise (Bad ("Name index " ^ string_of_int id ^ " out of order, expected " ^ string_of_int sc.ni));
    sc.ni <- sc.ni + 1;
    let pre, s = match (assoc "str" o, assoc "num" o) with
      | Some e, _ -> (jnum (fld "pre" e), jstr (fld "str" e))
      | _, Some e -> (jnum (fld "pre" e), string_of_int (jnum (fld "i" e)))
      | _ -> raise (Scan "name entry without str/num") in
    (* lean4#16877 (4.38): names must be valid Unicode text; the 4.36 WTF-8 tolerance
       (Q12/PLAN 395) is gone. Mirrors bean_scanner.ml:152; PLAN 440. *)
    if not (String.is_valid_utf_8 s) then raise (Bad "name is not valid Unicode text");
    Names.set sc.names id (if pre = 0 then Name.esc s else Names.get sc.names pre "name" ^ "." ^ Name.esc s)
  let add_level sc id o =
    if id <> sc.li then raise (Bad ("Level index " ^ string_of_int id ^ " out of order, expected " ^ string_of_int sc.li));
    sc.li <- sc.li + 1;
    let pair mk v =
      match jarr v with
      | [a; b] -> mk (Lvls.get sc.lvls (jnum a) "level") (Lvls.get sc.lvls (jnum b) "level")
      | _ -> raise (Scan "level pair expected") in
    let l =
      pick "unsupported level key" o
        [ ("succ", fun v -> K.Level.succ (Lvls.get sc.lvls (jnum v) "level"))
        ; ("param", fun v -> K.Level.param (Names.get sc.names (jnum v) "name"))
        ; ("max", pair K.Level.max); ("imax", pair K.Level.imax) ] in
    Lvls.set sc.lvls id l (* smart constructors keep every stored level canonical *)

  (* ---- wave layer: frozen main-table snapshot + pure check fold ---- *)
  (* Tables are append-only with dense sequential ids (the out-of-order Bad gate below), so a
     dispatch-time (array, count) pair is a complete, immutable view for every ordinal registered
     at or before the dispatch. Bounds are the only check a worker needs. *)
  let snapshot sc sched =
    { snames = sc.names.a; slvls = Obj.repr sc.lvls.a; sexprs = Obj.repr sc.exprs.a; nn = sc.ni; nl = sc.li; ne = sc.ei; fmt = sc.fmt; log_n = Sched.log_len sched }
  let gname sn i =
    if i >= sn.nn then raise (Scan (Printf.sprintf "reference to undefined name id %d" i)); sn.snames.(i)
  let glevel sn i : B.level =
    if i >= sn.nl then raise (Scan (Printf.sprintf "reference to undefined level id %d" i)); (Obj.obj sn.slvls : B.level array).(i)
  let gexpr sn i : B.expr =
    if i >= sn.ne then raise (Scan (Printf.sprintf "reference to undefined expr id %d" i)); (Obj.obj sn.sexprs : B.expr array).(i)

  (* P-441q (measured 2026-12-21, pinned leanchecker): Lean parses Nat literals with NO
     environment gate (literal type is the blind const `Nat`); bad-prelude Nat mutants are
     ACCEPTED officially, so mean must not decline them — broken references fail kernel-side
     as `unknown constant` (reject) instead. *)
  let levels_of sn o = List.map (fun id -> sn.snames.(jnum id)) (jarr (fld "levelParams" o))
  let unsafe o k = (match fld k o with `String "true" | `Bool true -> true | _ -> false)
  (* export 3.2.0 (lean4#16595): the five per-inductive feature flags, raw inputs validated by the kernel
     (derive_inductive) before use. 3.1.0 exports carry NONE (flags = None: everything DERIVED);
     a half-declared group is malformed (mirrors bean_scanner.ml; PLAN 441). *)
  let flags5 o =
    let one k = match assoc k o with Some (`Bool b) -> Some b
      | Some (`String "true") -> Some true | Some (`String "false") -> Some false | _ -> None in
    let f = List.map one ["isImpredicative"; "isK"; "hasProjections"; "hasEta"; "hasLargeElim"] in
    match f with
    | [Some a; Some b; Some c; Some d; Some e] -> Some (a, b, c, d, e)
    | [None; None; None; None; None] -> None
    | _ -> raise (Scan "inductive feature flags are partially declared")
  let reserved n = Name.equal n "Quot" || Name.equal n "Quot.mk"
    || Name.equal n "Quot.lift" || Name.equal n "Quot.ind"

  (* baseline-faithful declaration gates; pure in env: the wave fold threads env value-by-value *)
  let add_decl env n d =
    if K.Env.lookup env n <> None then raise (Bad ("duplicate declaration " ^ n));
    if (match d with Decl.Quot _ -> false | _ -> reserved n) then
      raise (Bad (n ^ " is reserved for the primitive quotient type")); (* P-441q: Lean rejects this *)
    B.set_scan_stamp (-1); let e = K.add_checked env n d in B.set_scan_stamp 1; e

  (* baseline-faithful checkers — pure folds over env, executed by the wave workers *)
  let handle_def sn env kind d =
    let name = gname sn (jnum (fld "name" d)) in
    (match assoc "safety" d with Some s when jstr s <> "safe" ->
        raise (Bad (Printf.sprintf "%s: '%s' safety is rejected" name (jstr s))) | _ -> ());
    if unsafe d "isUnsafe" then raise (Bad (name ^ ": unsafe declaration is rejected"));
    let levels = levels_of sn d in
    let ty = gexpr sn (jnum (fld "type" d)) in
    let value () = gexpr sn (jnum (fld "value" d)) in
    let decl = match kind with
      | "axiom" -> Decl.Axiom { levels; ty }
      | "thm" -> Decl.Theorem { levels; ty; body = value () }
      (* kind follows the export tag, not the hint (4.38 is_delta = has_value() =
         is_definition(); a `def` with "hints":"opaque" is still delta-unfoldable) *)
      | "opaque" -> Decl.Opaque { levels; ty; body = value () }
      | _ -> Decl.Definition { levels; ty; body = value () }
    in (add_decl env name decl, [name])

  (* an "inductive" line is a whole mutual/nested block: types+ctors+recs *)
  let handle_ind sn env o =
    let types = jarr (fld "types" o) and ctors = jarr (fld "ctors" o) and recs = jarr (fld "recs" o) in
    let nm k j = gname sn (jnum (fld k j)) in
    let tids = List.map (fun t -> jnum (fld "name" t)) types in
    let tnames = List.map (fun t -> nm "name" t) types in
    let c3 c = (nm "name" c, gexpr sn (jnum (fld "type" c)), jnum (fld "numFields" c)) in
    List.iter (fun d -> if unsafe d "isUnsafe" then raise (Bad "unsafe declaration is rejected")) (types @ ctors @ recs);
    (* P-444: declared feature flags keyed by type name id, for the recursor flag-consistency check
       below (derive_inductive kernel-side validates each declared flag before use; mirrors bean). *)
    let tflags = List.map2 (fun t id -> (id, flags5 t)) types tids in
    (* 4.36 (3.1.0) semantics: K privileges, index-awareness, FLAT layout all DERIVED kernel-side;
       3.2.0 export flags enter via flags5 and are validated before use (PLAN 441) *)
    let items =
      List.map (fun t -> ( nm "name" t
          , Decl.Inductive { ty = gexpr sn (jnum (fld "type" t))
              ; levels = levels_of sn t; n_params = jnum (fld "numParams" t)
              ; n_indices = jnum (fld "numIndices" t)
              ; ctors = Array.of_list (List.filter (fun c -> fld "induct" c = fld "name" t) ctors
                  |> List.map (fun c -> let (cn, cty, nf) = c3 c in
                      { Decl.ctor_name = cn; Decl.ctor_type = cty; Decl.n_fields = nf }))
              ; is_prop = false; is_k_target = false; subsingleton = false; is_rec = false
              ; imp = false; large_elim = false; has_projs = false; has_eta = false
              ; flags = flags5 t }) ) types
      @ List.map (fun c -> let (cn, cty, nf) = c3 c in
          (* ctor lines attach only to a type in their own block (bean_scanner.ml:238; PLAN 440) *)
          if not (List.mem (nm "induct" c) tnames) then
            raise (Bad "constructor outside its inductive block"); ( cn
          , Decl.Constructor { levels = levels_of sn c; ind = nm "induct" c ; ty = cty ; n_fields = nf }) ) ctors
      @ List.map (fun r -> let ids = List.map jnum (jarr (fld "all" r)) in
          if ids = [] then raise (Bad "recursor without inductive (the export names no inductive for it)");  (* Lean: "unknown constant". A recursor declaration that covers nothing is a defect in the export, the same class the next line already rejects for a malformed list — and bean already classifies it that way (bean_scanner.ml:228). mean abstaining where bean and leanchecker both reject is a divergence, not a hedge (PLAN part 273). *)
          if List.length ids <> List.length tids || not (List.for_all (fun a -> List.mem a tids) ids)
             || not (List.for_all (fun t -> List.mem t ids) tids)
          then raise (Bad "recursor does not cover its inductive block"); (* split/subset/duplicate mutants are forged: Lean 3.1.0 writes the full mutual closure in `all` *)
          let name = nm "name" r and nmot = jnum (fld "numMotives" r) in
          (* PART-450 family A (4.38): per-member flat recursors `X.rec`/`X.rec_<digits>` for a
             COVERED member X; mirrors bean_scanner.ml exactly. *)
          let matches t = let p = t ^ ".rec" in Name.equal name p
            || String.length name > String.length p && String.starts_with ~prefix:(p ^ "_") name
               && let s = String.sub name (String.length p + 1) (String.length name - String.length p - 1) in
                  s <> "" && String.for_all (fun c -> c >= '0' && c <= '9') s in
          let ind = match List.filter matches tnames with [x] -> x
            | _ -> raise (Bad "recursor with an unexpected name") in
          if nmot = 1 && not (List.exists (fun t -> Name.equal name (t ^ ".rec")) tnames) then
            raise (Bad "recursor with an unexpected name");
          (* P3.2.0-G leg 1 (part 444; part 441 §Q; 4.38 Replay.lean:188-193): exported recursor `k`
             flag == covered inductives' isK; computation `rules` require hasLargeElim. Vacuous for
             3.1.0 exports (no flags, no `k` key). Mirrors bean_scanner.ml. *)
          (match assoc "k" r with
            | Some (`Bool true) | Some (`String "true") -> Some true
            | Some (`Bool false) | Some (`String "false") -> Some false | _ -> None)
          |> Option.iter (fun k -> List.iter (fun id -> match List.assoc id tflags with
              | Some (_, ik, _, _, _) when ik <> k ->
                  raise (Bad ("Invalid recursor " ^ name
                  ^ ": the k flag differs from the inductive's declared isK"))
              | _ -> ()) ids);
          if (match assoc "rules" r with Some (`List xs) -> xs <> [] | _ -> false)
          then List.iter (fun id -> match List.assoc id tflags with
              | Some (_, _, _, _, le) when not le ->
                  raise (Bad ("Invalid recursor " ^ name
                  ^ ": computation rules require hasLargeElim"))
              | _ -> ()) ids;
          let rules = if nmot <= 1 then [||] else Array.of_list (List.map (fun ru ->
              ( nm "ctor" ru, jnum (fld "nfields" ru)
              , gexpr sn (jnum (fld "rhs" ru)) )) (jarr (fld "rules" r))) in
          ( name
          , Decl.Recursor { levels = levels_of sn r
              ; ty = gexpr sn (jnum (fld "type" r)); ind
              ; n_params = jnum (fld "numParams" r) (* the kernel re-derives it *)
              ; rec_fields = [||] (* the kernel derives the recursive positions *)
              ; n_motives = nmot; n_minors = jnum (fld "numMinors" r); n_indices = jnum (fld "numIndices" r); flat_rules = rules }) ) recs
    in List.iter (fun (n, _) -> if K.Env.lookup env n <> None then raise (Bad ("duplicate declaration " ^ n))) items;
    B.set_scan_stamp (-1); let env' = K.add_block env items in B.set_scan_stamp 1; (env', List.map fst items)
  let handle_quot sn env q =
    (* primitive quotient constants: names pinned, record type re-checked, iota re-derived *)
    let expect = match jstr (fld "kind" q) with
      | "type" -> "Quot" | "ctor" -> "Quot.mk" | "lift" -> "Quot.lift"
      | "ind" -> "Quot.ind" | _ -> raise (Scan "unknown quot kind") in
    let n = gname sn (jnum (fld "name" q)) in
    if not (Name.equal n expect) then raise (Scan "quot constant with unexpected name");
    if expect = "Quot" then begin
      match K.Env.lookup env "Eq" with
      | Some (Decl.Inductive { ctors; _ }) when Array.length ctors = 1 -> ()
      | _ -> raise (Scan "quotients require a genuine single-ctor Eq in the environment") end;
    let ls = levels_of sn q in let ty = gexpr sn (jnum (fld "type" q)) in
    K.check_quot sn.fmt (jstr (fld "kind" q)) ls ty;
    (add_decl env n (Decl.Quot { levels = ls; ty = ty }), [n])

  (* one registered declaration: check it against the replayed env, hand back its decls *)
  let run_rec sn env r =
    let (env', names) = match r.Sched.kind with
      | "inductive" -> handle_ind sn env r.Sched.jd | "quot" -> handle_quot sn env r.Sched.jd
      | k -> handle_def sn env k r.Sched.jd in
    (env', List.filter_map (fun n -> match K.Env.lookup env' n with Some d -> Some (n, Obj.repr d) | None -> None) names)

  (* worker-side env: one persistent pair per backend instantiation (Class C, PLAN
     PURE_CONTRACT): a chunk fold replays the published log prefix, then folds its own
     successes in order. Instance state is touched by exactly ONE domain per wave; the wave
     join (Task.run) is the happens-before edge between waves. *)
  let wenv = ref K.Env.empty and wdrained = ref 0
  let classify = function
    | Scan m -> Err ("Scan", m) | Bad m -> Err ("Bad", m)
    | Kernel.TypeError m -> Err ("TypeError", m) | Kernel.Declined m -> Err ("Declined", m)
    | Out_of_memory -> raise Out_of_memory | Stack_overflow -> raise Stack_overflow | _ -> Err ("Scan", "checker bug")
  let run_chunk sn sched batch =
    let env = ref !wenv and dr = ref !wdrained in
    (while !dr < sn.log_n do let (_, items) = Sched.log_at sched !dr in dr := !dr + 1;
      List.iter (fun (n, p) -> env := K.Env.add !env n (Obj.obj p)) items done);
    let res = List.map (fun r -> (r.Sched.ord, (try let (e2, items) = run_rec sn !env r in env := e2; Ok items
      with e -> B.set_scan_stamp 1; classify e))) batch in
    wenv := !env; wdrained := !dr; res

  (* ---- main instance: eager registration (the sole registrant) ---- *)
  let add_expr sc id o =
    if id <> sc.ei then raise (Bad ("Expr index " ^ string_of_int id ^ " out of order, expected " ^ string_of_int sc.ei));
    sc.ei <- sc.ei + 1;
    let cs = ref ([] : string list) and ids = ref ([] : int list) in
    let eb b k = (try ids := jnum (fld k b) :: !ids with _ -> ());
      Exprs.get sc.exprs (jnum (fld k b)) "expr" in
    let binder mk b = mk (Names.get sc.names (jnum (fld "name" b)) "name") (eb b "type") (eb b "body") in
    (* PART-451: a ByteArray literal whnfs (4.38 reduce_proj_core/byte_array_lit_data) as an
       Array.mk / List.cons / UInt8.ofNat chain — names the literal's own DAG never mentions.
       The same eager-gate law as natlit applies: a declared name must RESOLVE before the record
       carrying the literal is claimed (official sequential availability); a not-yet-declared name
       stays absent, and the chain head is stuck at check time — the official kernel's state when
       the prelude declaration has not been loaded at that line. Without the gate the wave engine
       can claim such a record while UInt8.ofNat (and its BitVec chain) is still Pending: measured
       k2 divergence on renovation/good/160_byteArrayDecide (k1 accept, k2 stuck-reject). *)
    let ba_gate () =
      List.iter (fun n -> match NM.find_opt n !(sc.name_ord) with Some o -> sc.assist o | None -> ())
        ["UInt8.ofNat"; "UInt8"; "Array.mk"; "List.cons"; "List.nil"] in
    let natlit v =
      (* eager gate: drive the DAG until Nat is resolved before building the literal
         (PART-449: the wave engine replaces the V3 help/Condition.wait loop — if Nat is
         stuck there is nothing to wait for, and the driver proceeds: a stuck referent's
         verdict is pinned by its own error or the stall rule, never by hanging) *)
      (match NM.find_opt "Nat" !(sc.name_ord) with Some o -> sc.assist o | None -> ());
      (* mean claims every decimal literal: Zarith carries the value *)
      match B.mk_nat_lit (jstr v) with
      | Some e -> e
      | None -> raise (Scan "Nat literal is not a decimal numeral") in
    let x =
      pick "unsupported expression key" o
        [ ("bvar", fun v -> B.mk_bvar (jnum v))
        ; ("sort", fun v -> B.mk_sort (Lvls.get sc.lvls (jnum v) "level"))
        ; ("const", fun c -> let n = Names.get sc.names (jnum (fld "name" c)) "name" in cs := n :: !cs;
             B.mk_const n (List.map (fun l -> Lvls.get sc.lvls (jnum l) "level") (jarr (fld "us" c))))
        ; ("app", fun a -> B.mk_app (eb a "fn") (eb a "arg"))
        ; ("lam", binder B.mk_lam); ("forallE", binder B.mk_pi)
        ; ("letE", fun l -> B.mk_let (Names.get sc.names (jnum (fld "name" l)) "name") (eb l "type") (eb l "value") (eb l "body"))
        ; ("proj", fun p -> B.mk_proj (Names.get sc.names (jnum (fld "typeName" p)) "name") (jnum (fld "idx" p)) (eb p "struct"))
        ; ("natVal", natlit)
        ; ("strVal", fun v -> ba_gate (); match B.mk_str_lit (jstr v) with Some e -> e
             | None -> raise (Scan "String literal outside mean's claims"))
        ; ("byteArrayVal", fun v -> ba_gate (); match v with `String s -> (match B.mk_ba_lit s with Some e -> e | None -> raise (Bad "malformed byteArrayVal literal"))
             | _ -> raise (Bad "expected a JSON string for byteArrayVal")) ] in
    Exprs.set sc.exprs id x;
    Hashtbl.replace consts_t id !cs; Hashtbl.replace refs_t id !ids

  (* iterative transitive const-name closure over the fragment DAG *)
  let frag_closure roots =
    let seen = Hashtbl.create 64 and cts = Hashtbl.create 16 in
    let todo = ref roots in
    while !todo <> [] do
      match !todo with
      | fid :: rest ->
          todo := rest;
          if fid >= 0 && not (Hashtbl.mem seen fid) then begin
            Hashtbl.replace seen fid ();
            (try List.iter (fun c -> Hashtbl.replace cts c ()) (Hashtbl.find consts_t fid) with Not_found -> ());
            (try todo := List.fold_left (fun a x -> x :: a) !todo (Hashtbl.find refs_t fid) with Not_found -> ())
          end
      | [] -> ()
    done;
    Hashtbl.fold (fun c () a -> c :: a) cts []
  let try_nm sc k j = (try Names.get sc.names (jnum (fld k j)) "name" with Scan _ -> "\000badref")
  let try_num j k = (try jnum (fld k j) with Scan _ -> -1)
  let reg sc lnum kind jd own structural roots =
    sc.ord <- sc.ord + 1; let o = sc.ord in
    List.iter (fun n -> if not (NM.mem n !(sc.name_ord)) then sc.name_ord := NM.add n o !(sc.name_ord)) own;
    ignore (Sched.register sc.sched o lnum kind jd own (structural @ frag_closure roots))
  let reg_simple sc lnum kind v extra =
    let n = Names.get sc.names (jnum (fld "name" v)) "name" in
    reg sc lnum kind v [n] extra [try_num v "type"; try_num v "value"]

  (* P-441t (measured 2026-12-22, pinned leanchecker v4.38.0-rc1): the 4.38 loader VALIDATES
     surrogate escapes — a lone high or low surrogate escape is REJECTED at load ("string escapes a
     surrogate without its pair"; other/str-* battery official rc=1, str-escape-surrogate-pair rc=0).
     The PLAN-395 repair (4.36-era: lone escapes accepted) is retired: mean now raises Bad (exit 1)
     for unpaired surrogate escapes, matching the official verdict; Yojson's own lexer would also
     choke, so the repair only existed to emulate the old lenient behavior. Valid pairs and all
     other text pass through untouched; RAW malformed bytes stay byte-transparent (official rejects
     those kernel-side on their defects; verdicts measured to match on every raw str-* fixture). *)
  let repair_surrogates (txt : string) =
    let n = String.length txt in
    if not (String.contains txt '\\') then txt else
    let hex_d c = let d = Char.code c in
      if d >= 48 && d <= 57 then d - 48 else if d >= 97 && d <= 102 then d - 87
      else if d >= 65 && d <= 70 then d - 55 else -1 in
    let hex4 i =
      if i + 3 < n then
        let a = hex_d txt.[i] and b = hex_d txt.[i + 1] and c = hex_d txt.[i + 2]
          and d = hex_d txt.[i + 3] in
        if a >= 0 && b >= 0 && c >= 0 && d >= 0 then (a * 16 + b) * 256 + c * 16 + d else -1
      else -1 in
    let buf = Buffer.create (n + 8) in
    let rec go i =
      if i >= n then Buffer.contents buf
      else if txt.[i] <> '\\' then (Buffer.add_char buf txt.[i]; go (i + 1))
      else if i + 1 >= n then (Buffer.add_char buf txt.[i]; go (i + 1))
      else if txt.[i + 1] <> 'u' then
        (Buffer.add_char buf txt.[i]; Buffer.add_char buf txt.[i + 1]; go (i + 2))
      else match hex4 (i + 2) with
        | -1 -> (Buffer.add_char buf txt.[i]; Buffer.add_char buf txt.[i + 1]; go (i + 2))
        | v ->
          if v >= 0xdc00 && v <= 0xdfff then
            raise (Bad "string escapes a surrogate without its pair")
          else if v >= 0xd800 && v <= 0xdbff then begin
            match hex4 (i + 8) with
            | lo when lo >= 0xdc00 && lo <= 0xdfff ->
              Buffer.add_string buf (String.sub txt i 12); go (i + 12)
            | _ -> raise (Bad "string escapes a surrogate without its pair") end
          else (Buffer.add_string buf (String.sub txt i 6); go (i + 6))
    in go 0

  let process sc lnum txt = B.set_scan_stamp 1;
    (* export materialization window; add_decl/add_block clear around checks *)
    let o = try parse_json (repair_surrogates txt) with
      | Yojson.Json_error _ -> raise (Scan "malformed NDJSON line")
      | (Failure _ | Invalid_argument _) -> raise (Scan "malformed number") in
    match o with
    | `Assoc _ -> pick "unsupported line key" o
          [ ("in", fun v -> add_name sc (jnum v) o) ; ("il", fun v -> add_level sc (jnum v) o)
          ; ("ie", fun v -> add_expr sc (jnum v) o)
          ; ("axiom", fun v -> reg_simple sc lnum "axiom" v [])
          ; ("def", fun v -> reg_simple sc lnum "def" v [])
          ; ("thm", fun v -> reg_simple sc lnum "thm" v [])
          ; ("opaque", fun v -> reg_simple sc lnum "opaque" v [])
          ; ("quot", fun q -> reg_simple sc lnum "quot" q
              (match fld "kind" q with `String "type" -> ["Eq"] | _ -> []))
          ; ("inductive", fun v ->
              let types = jarr (fld "types" v) and ctors = jarr (fld "ctors" v)
                and recs = jarr (fld "recs" v) in
              let own = List.map (fun t -> try_nm sc "name" t) (types @ ctors @ recs) in
              let structural =
                List.map (fun c -> try_nm sc "induct" c) ctors
                @ List.map (fun r -> match jarr (fld "all" r) with x :: _ -> (try Names.get sc.names (jnum x) "name" with Scan _ -> "\000badref") | [] -> "\000badref") recs in
              let roots =
                List.map (fun t -> try_num t "type") types
                @ List.map (fun c -> try_num c "type") ctors
                @ List.map (fun r -> try_num r "type") recs
                @ List.flatten (List.map (fun r ->
                    if (try jnum (fld "numMotives" r) with _ -> 1) > 1
                    then List.map (fun ru -> try_num ru "rhs") (jarr (fld "rules" r)) else []) recs) in
              reg sc lnum "inductive" v own structural roots)
          (* "meta" lines are ignored: corpora are pinned by fixtures.lock; the grh
             exports' meta records Lean 4.35.0 while our ground truth is 4.36 — the
             kernel's own rules are version-stable across this gap (diff-verified). *)
          ; ("meta", fun v -> sc.fmt <- (match assoc "format" v with
               Some f -> jstr (fld "version" f) | None -> "")) ]
    | _ -> raise (Scan "NDJSON line is not an object") end
