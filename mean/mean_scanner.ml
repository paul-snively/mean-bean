(* mean_scanner.ml — mean's lean4export 3.1.0 streaming ingest: a hand-rolled
   JSON-lines parser, growable dense fragment tables, and declaration mapping
   into the kernel's checked-add entry points.

   Same wire grammar as bean_scanner (Arena corpora and the Sernau grh exports
   are the same format), but the tables are FLAT ARRAYS: grh-compact carries
   ~93M expr fragments whose ids are dense and arrive before their uses, so an
   id-indexed slot array is both faster and cheaper than Hashtbl chains.
   Derive-don't-trust is inherited: export flags are consulted only to decline
   what mean does not claim or to reject unsafe/partial declarations; all
   semantics (K, indices, recursor shape, iota) are re-derived kernel-side.
   Table ids may only reference earlier slots. *)

exception Scan of string (* malformed or outside mean's claims -> exit 2 *)
exception Bad of string  (* policy rejection -> exit 1 *)

type json = Jstr of string | Jnum of int | Jarr of json list | Jobj of (string * json) list

let assoc k j = match j with Jobj l -> List.assoc_opt k l | _ -> None
let fld k j = Option.value (assoc k j) ~default:(Jstr "")
let jstr = function Jstr s -> s | _ -> raise (Scan "expected a string")
let jnum = function Jnum i -> i | _ -> raise (Scan "expected a number")
let jarr = function Jarr l -> l | _ -> raise (Scan "expected an array")

let pick msg o cases =
  match List.find_map (fun (k, f) -> Option.map f (assoc k o)) cases with
  | Some v -> v
  | None -> raise (Scan msg)

let parse_json s =
  let n = String.length s and pos = ref 0 in
  let skip () = while !pos < n && (s.[!pos] = ' ' || s.[!pos] = '\t') do incr pos done in
  let str () =
    if !pos >= n || s.[!pos] <> '"' then raise Exit; incr pos;
    let b = Buffer.create 16 in
    while !pos < n && s.[!pos] <> '"' do
      let c = s.[!pos] in incr pos;
      if c <> '\\' then Buffer.add_char b c
      else begin
        if !pos >= n then raise Exit;
        let e = s.[!pos] in incr pos;
        match e with
        | '"' | '\\' | '/' -> Buffer.add_char b e
        | 'n' -> Buffer.add_char b '\n' | 'r' -> Buffer.add_char b '\r'
        | 't' -> Buffer.add_char b '\t' | 'b' -> Buffer.add_char b '\008'
        | 'f' -> Buffer.add_char b '\012'
        | 'u' ->
            (* exports write raw UTF-8; only latin escapes are legal here *)
            if !pos + 4 > n then raise Exit;
            let hex c =
              let d = Char.code c in
              if d > 47 && d < 58 then d - 48 else if d > 96 && d < 103 then d - 87
              else if d > 64 && d < 71 then d - 55 else raise Exit in
            let v = ((hex s.[!pos] * 16 + hex s.[!pos + 1]) * 16 + hex s.[!pos + 2]) * 16
                  + hex s.[!pos + 3] in
            pos := !pos + 4;
            if v < 0x80 then Buffer.add_char b (Char.chr v)
            else raise (Scan "non-ASCII \\u escape")
        | _ -> raise Exit
      end
    done;
    if !pos >= n then raise Exit; incr pos; Jstr (Buffer.contents b)
  in
  let num () =
    let st = !pos in
    while !pos < n && s.[!pos] >= '0' && s.[!pos] <= '9' do incr pos done;
    if !pos = st then raise Exit;
    Jnum (int_of_string (String.sub s st (!pos - st)))
  in
  let rec items : 'a. char -> (unit -> 'a) -> 'a list = fun close item ->
    if !pos >= n then raise Exit;
    if s.[!pos] = close then (incr pos; [])
    else begin
      let v = item () in skip ();
      if !pos >= n || (s.[!pos] <> ',' && s.[!pos] <> close) then raise Exit;
      if s.[!pos] = ',' then (incr pos; skip (); v :: items close item)
      else (incr pos; [v])
    end
  and pair () =
    let k = (match value () with Jstr k -> k | _ -> raise Exit) in
    skip (); if !pos >= n || s.[!pos] <> ':' then raise Exit;
    incr pos; (k, value ())
  and value () =
    skip ();
    if !pos >= n then raise Exit;
    match s.[!pos] with
    | '{' -> incr pos; skip (); Jobj (items '}' pair)
    | '[' -> incr pos; skip (); Jarr (items ']' value)
    | '"' -> str ()
    | '0'..'9' -> num ()
    | _ ->
        if !pos + 4 <= n && String.sub s !pos 4 = "true" then (pos := !pos + 4; Jstr "true")
        else if !pos + 5 <= n && String.sub s !pos 5 = "false" then (pos := !pos + 5; Jstr "false")
        else raise Exit
  in
  let v = value () in skip ();
  if !pos <> n then raise Exit;
  v

module Dyn (V : sig type t val dummy : t val valid : t -> bool end) = struct
  (* dense growable id-indexed table; unwritten slots and out-of-range ids are
     rejected — a fragment may only reference an earlier defined fragment *)
  type t = { mutable a : V.t array }
  let create () = { a = Array.make 4096 V.dummy }
  let set t i v =
    if i >= Array.length t.a then begin
      let cap = ref (2 * Array.length t.a) in
      while !cap <= i do cap := 2 * !cap done;
      let old = t.a in
      t.a <- Array.init !cap (fun j -> if j < Array.length old then old.(j) else V.dummy)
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

  (* sentinels are values no legal export can produce, so an unwritten slot
     can never be mistaken for a defined fragment (level 0 is written early) *)
  module Names = Dyn (struct type t = string let dummy = "\000nb" let valid s = not (s == dummy) end)
  module Lvls = Dyn (struct
    type t = B.level
    let dummy = B.mk_param_level "\000lv"
    let valid l = not (B.level_eq l (B.mk_param_level "\000lv"))
  end)
  module Exprs = Dyn (struct type t = B.expr let dummy = B.mk_bvar (-1) let valid e = not (B.view e = B.BVar (-1)) end)

  type t = { names : Names.t; lvls : Lvls.t; exprs : Exprs.t; mutable env : K.Env.t }

  let create () =
    let sc = { names = Names.create (); lvls = Lvls.create (); exprs = Exprs.create (); env = K.Env.empty } in
    (* Lean name id 0 = anonymous binder: referenced, never emitted as `in` *)
    Names.set sc.names 0 "";
    (* level 0 is implicit Zero *)
    Lvls.set sc.lvls 0 K.Level.zero;
    sc

  (* {"in":N,"str":{pre,str}} | {"in":N,"num":{pre,i}}; pre 0 is anonymous *)
  let add_name sc id o =
    let pre, s = match (assoc "str" o, assoc "num" o) with
      | Some e, _ -> (jnum (fld "pre" e), jstr (fld "str" e))
      | _, Some e -> (jnum (fld "pre" e), string_of_int (jnum (fld "i" e)))
      | _ -> raise (Scan "name entry without str/num") in
    Names.set sc.names id (if pre = 0 then s else Names.get sc.names pre "name" ^ "." ^ s)

  let add_level sc id o =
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

  (* Nat desugars only after genuine Nat/zero/succ are in the env (checked) *)
  let nat_gate sc =
    (match K.Env.lookup sc.env "Nat" with Some (Decl.Inductive _) -> true | _ -> false)
    && (match K.Env.lookup sc.env "Nat.zero", K.Env.lookup sc.env "Nat.succ" with
        | Some (Decl.Constructor { ind = i1; _ }), Some (Decl.Constructor { ind = i2; _ }) ->
            Name.equal i1 "Nat" && Name.equal i2 "Nat" | _ -> false)

  let add_expr sc id o =
    let eb b k = Exprs.get sc.exprs (jnum (fld k b)) "expr" in
    let binder mk b = mk (Names.get sc.names (jnum (fld "name" b)) "name") (eb b "type") (eb b "body") in
    let natlit v =
      if not (nat_gate sc) then raise (Scan "Nat literal before genuine Nat is in the environment");
      (* mean claims every decimal literal: Zarith carries the value *)
      match B.mk_nat_lit (jstr v) with
      | Some e -> e
      | None -> raise (Scan "Nat literal is not a decimal numeral") in
    let x =
      pick "unsupported expression key" o
        [ ("bvar", fun v -> B.mk_bvar (jnum v))
        ; ("sort", fun v -> B.mk_sort (Lvls.get sc.lvls (jnum v) "level"))
        ; ("const", fun c -> B.mk_const (Names.get sc.names (jnum (fld "name" c)) "name")
             (List.map (fun l -> Lvls.get sc.lvls (jnum l) "level") (jarr (fld "us" c))))
        ; ("app", fun a -> B.mk_app (eb a "fn") (eb a "arg"))
        ; ("lam", binder B.mk_lam); ("forallE", binder B.mk_pi)
        ; ("letE", fun l -> B.mk_let (Names.get sc.names (jnum (fld "name" l)) "name") (eb l "type") (eb l "value") (eb l "body"))
        ; ("proj", fun p -> B.mk_proj (Names.get sc.names (jnum (fld "typeName" p)) "name") (jnum (fld "idx" p)) (eb p "struct"))
        ; ("natVal", natlit)
        ; ("strVal", fun v -> match B.mk_str_lit (jstr v) with Some e -> e
             | None -> raise (Scan "String literal outside mean's claims")) ] in
    Exprs.set sc.exprs id x

  let levels_of sc o = List.map (fun id -> Names.get sc.names (jnum id) "name") (jarr (fld "levelParams" o))
  let unsafe o k = (match fld k o with Jstr "true" -> true | _ -> false)

  let reserved n = Name.equal n "Quot" || Name.equal n "Quot.mk"
    || Name.equal n "Quot.lift" || Name.equal n "Quot.ind"

  let add_decl sc n d =
    if K.Env.lookup sc.env n <> None then raise (Bad ("duplicate declaration " ^ n));
    if (match d with Decl.Quot _ -> false | _ -> reserved n) then
      raise (Scan (n ^ " is reserved for the primitive quotient type"));
    sc.env <- (B.set_scan_stamp (-1); let e = K.add_checked sc.env n d in B.set_scan_stamp 1; e)

  let handle_def sc kind d =
    let name = Names.get sc.names (jnum (fld "name" d)) "name" in
    (match assoc "safety" d with Some s when jstr s <> "safe" ->
        raise (Bad (Printf.sprintf "%s: '%s' safety is rejected" name (jstr s))) | _ -> ());
    if unsafe d "isUnsafe" then raise (Bad (name ^ ": unsafe declaration is rejected"));
    let levels = levels_of sc d in
    let ty = Exprs.get sc.exprs (jnum (fld "type" d)) "expr" in
    let value () = Exprs.get sc.exprs (jnum (fld "value" d)) "expr" in
    let decl = match kind with
      | "axiom" -> Decl.Axiom { levels; ty }
      | "thm" -> Decl.Theorem { levels; ty; body = value () }
      | _ -> let body = value () in
          if (match assoc "hints" d with Some (Jstr h) -> String.equal h "opaque" | _ -> false)
          then Decl.Opaque { levels; ty; body } else Decl.Definition { levels; ty; body }
    in add_decl sc name decl

  (* an "inductive" line is a whole mutual/nested block: types+ctors+recs *)
  let handle_ind sc o =
    let types = jarr (fld "types" o) and ctors = jarr (fld "ctors" o) and recs = jarr (fld "recs" o) in
    let nm k j = Names.get sc.names (jnum (fld k j)) "name" in
    List.iter (fun d -> if unsafe d "isUnsafe" then raise (Bad "unsafe declaration is rejected")) (types @ ctors @ recs);
    (* K privileges, index-awareness and the FLAT layout are all DERIVED by the
       kernel; nothing export-flagged is trusted. *)
    let items =
      List.map (fun t -> ( nm "name" t
          , Decl.Inductive { ty = Exprs.get sc.exprs (jnum (fld "type" t)) "expr"
              ; levels = levels_of sc t; n_params = jnum (fld "numParams" t)
              ; n_indices = jnum (fld "numIndices" t)
              ; ctors = Array.of_list (List.filter (fun c -> fld "induct" c = fld "name" t) ctors
                  |> List.map (fun c -> { Decl.ctor_name = nm "name" c
                      ; Decl.ctor_type = Exprs.get sc.exprs (jnum (fld "type" c)) "expr"
                      ; Decl.n_fields = jnum (fld "numFields" c) }))
              ; is_prop = false; is_k_target = false; subsingleton = false; is_rec = false }) ) types
      @ List.map (fun c -> ( nm "name" c
          , Decl.Constructor { levels = levels_of sc c; ind = nm "induct" c
              ; ty = Exprs.get sc.exprs (jnum (fld "type" c)) "expr"
              ; n_fields = jnum (fld "numFields" c) }) ) ctors
      @ List.map (fun r -> let ind = match jarr (fld "all" r) with x :: _ -> Names.get sc.names (jnum x) "name"
            | [] -> raise (Scan "recursor without inductive") in
          let name = nm "name" r and nmot = jnum (fld "numMotives" r) in
          let pfx = ind ^ ".rec" in
          let ok_name = Name.equal name pfx
            || (String.starts_with ~prefix:pfx name
                && let s = String.sub name (String.length pfx) (String.length name - String.length pfx) in
                   s = "" || String.length s > 1 && s.[0] = '_'
                   && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub s 1 (String.length s - 1))) in
          if not (if nmot > 1 then ok_name else Name.equal name pfx) then
            raise (Bad "recursor with an unexpected name");
          let rules = if nmot <= 1 then [||] else Array.of_list (List.map (fun ru ->
              ( nm "ctor" ru, jnum (fld "nfields" ru)
              , Exprs.get sc.exprs (jnum (fld "rhs" ru)) "expr" )) (jarr (fld "rules" r))) in
          ( name
          , Decl.Recursor { levels = levels_of sc r
              ; ty = Exprs.get sc.exprs (jnum (fld "type" r)) "expr"; ind
              ; n_params = jnum (fld "numParams" r) (* the kernel re-derives it *)
              ; rec_fields = [||] (* the kernel derives the recursive positions *)
              ; n_motives = nmot; n_minors = 0; flat_rules = rules }) ) recs
    in List.iter (fun (n, _) -> if K.Env.lookup sc.env n <> None then raise (Bad ("duplicate declaration " ^ n))) items;
    sc.env <- (B.set_scan_stamp (-1); let e = K.add_block sc.env items in B.set_scan_stamp 1; e)

  (* "meta" lines are ignored: corpora are pinned by fixtures.lock; the grh
     exports' meta records Lean 4.35.0 while our ground truth is 4.36 — the
     kernel's own rules are version-stable across this gap (diff-verified). *)
  let process sc line = B.set_scan_stamp 1;
    (* export materialization window; add_decl/add_block clear around checks *)
    let o = try parse_json line with Exit -> raise (Scan "malformed NDJSON line")
      | (Failure _ | Invalid_argument _) -> raise (Scan "malformed number") in
    match o with
    | Jobj _ -> pick "unsupported line key" o
          [ ("in", fun v -> add_name sc (jnum v) o) ; ("il", fun v -> add_level sc (jnum v) o)
          ; ("ie", fun v -> add_expr sc (jnum v) o) ; ("axiom", fun v -> handle_def sc "axiom" v)
          ; ("def", fun v -> handle_def sc "def" v) ; ("thm", fun v -> handle_def sc "thm" v)
          ; ("opaque", fun v -> handle_def sc "opaque" v)
          ; ("quot", fun q ->
              (* one of the four PRIMITIVE quotient constants; Lean hardcodes
                 their types and reduction — mean pins the names, re-type-checks
                 the record's type, and re-derives iota kernel-side *)
              let expect = match jstr (fld "kind" q) with
                | "type" -> "Quot" | "ctor" -> "Quot.mk" | "lift" -> "Quot.lift"
                | "ind" -> "Quot.ind" | _ -> raise (Scan "unknown quot kind") in
              let n = Names.get sc.names (jnum (fld "name" q)) "name" in
              if not (Name.equal n expect) then raise (Scan "quot constant with unexpected name");
              if expect = "Quot" then begin
                match K.Env.lookup sc.env "Eq" with
                | Some (Decl.Inductive { ctors; _ }) when Array.length ctors = 1 -> ()
                | _ -> raise (Scan "quotients require a genuine single-ctor Eq in the environment") end;
              add_decl sc n (Decl.Quot { levels = levels_of sc q; ty = Exprs.get sc.exprs (jnum (fld "type" q)) "expr" }))
          ; ("inductive", fun v -> handle_ind sc v) ; ("meta", fun _ -> ()) ]
    | _ -> raise (Scan "NDJSON line is not an object")
end
