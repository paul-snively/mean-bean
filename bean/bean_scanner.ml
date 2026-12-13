(* bean_scanner.ml — bean's lean4export NDJSON ingestion: a hand-rolled
   Stdlib-only JSON-lines parser, name/level/expr tables, and declaration
   mapping into the kernel's add_checked/add_block entry points.
   Derive-don't-trust: export flags/metadata (k, rules, num*, hints) are only
   consulted to DECLINE what bean does not yet verify (quotients, indexed or
   multi-motive recursors, K rules) or that exceeds its claims (huge Nat and
   String literals); unsafe/partial REJECT. Semantics are re-derived
   kernel-side. Table ids may only reference earlier lines. *)

exception Scan of string (* malformed or outside bean's claims -> exit 2 *)
exception Bad of string  (* policy rejection -> exit 1 *)

type json = Jstr of string | Jnum of int | Jarr of json list | Jobj of (string * json) list

let assoc k j = match j with Jobj l -> List.assoc_opt k l | _ -> None

(* missing keys surface as Jstr "" and fail the typed accessors below *)
let fld k j = Option.value (assoc k j) ~default:(Jstr "")
let jstr = function Jstr s -> s | _ -> raise (Scan "expected a string")
let jnum = function Jnum i -> i | _ -> raise (Scan "expected a number")
let jarr = function Jarr l -> l | _ -> raise (Scan "expected an array")

(* ordered first-match key dispatch: the lean4export key precedence *)
let pick msg o cases =
  match List.find_map (fun (k, f) -> Option.map f (assoc k o)) cases with
  | Some v -> v
  | None -> raise (Scan msg)

let parse_json s =
  let n = String.length s and pos = ref 0 in
  let skip () = while !pos < n && (s.[!pos] = ' ' || s.[!pos] = '\t') do incr pos done in let hex c =
    let d = Char.code c in if d > 47 && d < 58 then d - 48 else if d > 96 && d < 103 then d - 87
    else if d > 64 && d < 71 then d - 55 else raise Exit
  in let str () =
    if !pos >= n || s.[!pos] <> '"' then raise Exit; incr pos;
    let b = Buffer.create 16 in
    while !pos < n && s.[!pos] <> '"' do
      let c = s.[!pos] in incr pos;
      if c <> '\\' then Buffer.add_char b c
      else begin
        if !pos >= n then raise Exit;
        let e = s.[!pos] in incr pos;
        (match e with
         | '"' | '\\' | '/' -> Buffer.add_char b e
         | 'n' -> Buffer.add_char b '\n' | 'r' -> Buffer.add_char b '\r'
         | 't' -> Buffer.add_char b '\t' | 'b' -> Buffer.add_char b '\b'
         | 'f' -> Buffer.add_char b '\012'
         | 'u' -> (* JSON \uXXXX, owner ruling Q12 (PLAN part 242), amended by the 12a pre-ruling audit
                     (surro3 battery, PLAN part 395, lean 4.36.0 measured): decode fully, emitting the same
                     UTF-8 bytes the exporter writes when it does not escape, so an escaped name and a raw
                     name are the same name inside bean. Lone surrogates — high unpaired, low unpaired, or
                     pair-invalid — normalize to the same WTF-8 bytes the raw CESU-8 path already passes
                     through (the reference accepts every form: lone \uD800, lone \uDC00, raw ED A0 80 all
                     exit 0). Declining them was bean-only over-strictness; bean now matches. *)
             let get4 () =
               if !pos + 4 > n then raise Exit;
               let v = ((hex s.[!pos] * 16 + hex s.[!pos + 1]) * 16 + hex s.[!pos + 2]) * 16
                     + hex s.[!pos + 3] in
               pos := !pos + 4; v in
             let put c = Buffer.add_char b (Char.chr c) in
             let emit v =
               if v < 0x80 then put v
               else if v < 0x800 then (put (0xC0 + (v lsr 6)); put (0x80 + (v land 0x3f)))
               else if v < 0x10000 then
                 (put (0xE0 + (v lsr 12)); put (0x80 + ((v lsr 6) land 0x3f));
                  put (0x80 + (v land 0x3f)))
               else (put (0xF0 + (v lsr 18)); put (0x80 + ((v lsr 12) land 0x3f));
                     put (0x80 + ((v lsr 6) land 0x3f)); put (0x80 + (v land 0x3f))) in
             let v = get4 () in
             if v >= 0xd800 && v <= 0xdbff then begin
               if !pos + 6 > n || s.[!pos] <> '\\' || s.[!pos + 1] <> 'u'
               then emit v
               else begin
                 pos := !pos + 2;
                 let lo = get4 () in
                 if lo < 0xdc00 || lo > 0xdfff then (emit v; emit lo)
                 else emit (0x10000 + ((v - 0xd800) lsl 10) + (lo - 0xdc00))
               end
             end
             else if v >= 0xdc00 && v <= 0xdfff then emit v
             else emit v
         | _ -> raise Exit)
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
    | '0'..'9' -> num () | _ -> (* true/false: no semantic weight for bean; null never appears *)
        if !pos + 4 <= n && String.sub s !pos 4 = "true" then (pos := !pos + 4; Jstr "true")
        else if !pos + 5 <= n && String.sub s !pos 5 = "false" then (pos := !pos + 5; Jstr "false") else raise Exit
  in let v = value () in skip ();
  if !pos <> n then raise Exit;
  v

module Scan (B : Kernel.BACKEND) = struct
  module K = Kernel.Make (B) open Kernel (* Name, TypeError *)
  open K

  (* P-5b: the three scanner interning tables become pure int-keyed maps (exact int keys, ids
     assigned once, monotonically growing — no cap/clear machinery needed). Ref-held now (bridge
     pattern, same honesty as the kernel globals); value-threading retires the refs later. *)
  module IM = Map.Make (struct type t = int let compare = compare end)

  type t =
    { names : string IM.t ref
    ; lvls : B.level IM.t ref
    ; exprs : B.expr IM.t ref
    ; mutable env : K.Env.t }

  let create () =
    let sc = { names = ref (IM.add 0 "" IM.empty); lvls = ref (IM.add 0 K.Level.zero IM.empty); exprs = ref IM.empty; env = K.Env.empty } in
    (* Lean name id 0 = anonymous binder: referenced, never emitted as `in` *)
    (* level 0 is implicit Zero — both seeded in the maps above *)
    sc

  let get tbl k d =
    match IM.find_opt k !tbl with
    | Some v -> v
    | None -> raise (Scan (Printf.sprintf "reference to undefined %s id %d" d k))

  (* {"in":N,"str":{pre,str}} | {"in":N,"num":{pre,i}}; pre 0 is anonymous *)
  let add_name sc id o =
    let pre, s = match (assoc "str" o, assoc "num" o) with
      | Some e, _ -> (jnum (fld "pre" e), jstr (fld "str" e))
      | _, Some e -> (jnum (fld "pre" e), string_of_int (jnum (fld "i" e)))
      | _ -> raise (Scan "name entry without str/num") in
    sc.names := IM.add id (if pre = 0 then s else get sc.names pre "name" ^ "." ^ s) !(sc.names)

  let add_level sc id o =
    let pair mk v =
      match jarr v with
      | [a; b] -> mk (get sc.lvls (jnum a) "level") (get sc.lvls (jnum b) "level")
      | _ -> raise (Scan "level pair expected") in let l =
      pick "unsupported level key" o
        [ ("succ", fun v -> K.Level.succ (get sc.lvls (jnum v) "level"))
        ; ("param", fun v -> K.Level.param (get sc.names (jnum v) "name"))
        ; ("max", pair K.Level.max); ("imax", pair K.Level.imax) ] in
    sc.lvls := IM.add id l !(sc.lvls) (* smart constructors keep every stored level canonical *)

  (* Nat desugars only after genuine Nat/zero/succ are in the env (checked) *)
  let nat_gate sc =
    (match K.Env.lookup sc.env "Nat" with Some (Decl.Inductive _) -> true | _ -> false)
    && (match K.Env.lookup sc.env "Nat.zero", K.Env.lookup sc.env "Nat.succ" with
        | Some (Decl.Constructor { ind = i1; _ }), Some (Decl.Constructor { ind = i2; _ }) ->
            Name.equal i1 "Nat" && Name.equal i2 "Nat" | _ -> false)

  let add_expr sc id o =
    let eb b k = get sc.exprs (jnum (fld k b)) "expr" in
    let binder mk b = mk (get sc.names (jnum (fld "name" b)) "name") (eb b "type") (eb b "body") in let natlit v =
      if not (nat_gate sc) then raise (Scan "Nat literal before genuine Nat is in the environment");
      match B.mk_nat_lit (jstr v) with Some e -> e
      | None -> raise (Scan "Nat literal outside bean's numeric claims (decimal, <= 10000 digits)") in let x =
      pick "unsupported expression key" o
        [ ("bvar", fun v -> B.mk_bvar (jnum v)) ; ("sort", fun v -> B.mk_sort (get sc.lvls (jnum v) "level"))
        ; ("const", fun c -> B.mk_const (get sc.names (jnum (fld "name" c)) "name")
             (List.map (fun l -> get sc.lvls (jnum l) "level") (jarr (fld "us" c))))
        ; ("app", fun a -> B.mk_app (eb a "fn") (eb a "arg"))
        ; ("lam", binder B.mk_lam); ("forallE", binder B.mk_pi)
        ; ("letE", fun l -> B.mk_let (get sc.names (jnum (fld "name" l)) "name") (eb l "type") (eb l "value") (eb l "body"))
        (* lean4export: proj struct = base expr id, typeName = structure name id *)
        ; ("proj", fun p -> B.mk_proj (get sc.names (jnum (fld "typeName" p)) "name") (jnum (fld "idx" p)) (eb p "struct"))
        ; ("natVal", natlit) ; ("strVal", fun v -> match B.mk_str_lit (jstr v) with Some e -> e
             | None -> raise (Scan "String literal outside bean's claims")) ] in sc.exprs := IM.add id x !(sc.exprs)

  let levels_of sc o = List.map (fun id -> get sc.names (jnum id) "name") (jarr (fld "levelParams" o))
  let unsafe o k = (match fld k o with Jstr "true" -> true | _ -> false)

  (* Lean reserves the primitive quot names once quot is initialized *)
  let reserved n = Name.equal n "Quot" || Name.equal n "Quot.mk"
    || Name.equal n "Quot.lift" || Name.equal n "Quot.ind"
  let add_decl sc n d =
    if K.Env.lookup sc.env n <> None then raise (Bad ("duplicate declaration " ^ n));
    if (match d with Decl.Quot _ -> false | _ -> reserved n) then
      raise (Scan (n ^ " is reserved for the primitive quotient type"));
    sc.env <- (B.set_scan_stamp (-1); let e = K.add_checked sc.env n d in B.set_scan_stamp 1; e)

  let handle_def sc kind d =
    let name = get sc.names (jnum (fld "name" d)) "name" in (match assoc "safety" d with Some s when jstr s <> "safe" ->
        raise (Bad (Printf.sprintf "%s: '%s' safety is rejected" name (jstr s))) | _ -> ());
    if unsafe d "isUnsafe" then raise (Bad (name ^ ": unsafe declaration is rejected"));
    let levels = levels_of sc d in let ty = get sc.exprs (jnum (fld "type" d)) "expr" in
    let value () = get sc.exprs (jnum (fld "value" d)) "expr" in let decl = match kind with
      | "axiom" -> Decl.Axiom { levels; ty }
      | "thm" -> Decl.Theorem { levels; ty; body = value () }
      | _ -> let body = value () in
          if (match assoc "hints" d with Some (Jstr h) -> String.equal h "opaque" | _ -> false)
          then Decl.Opaque { levels; ty; body } else Decl.Definition { levels; ty; body }
    in add_decl sc name decl

  (* an "inductive" line is a whole mutual/nested block: types+ctors+recs *)
  let handle_ind sc o =
    let types = jarr (fld "types" o) and ctors = jarr (fld "ctors" o) and recs = jarr (fld "recs" o) in
    let nm k j = get sc.names (jnum (fld k j)) "name" in
    let tids = List.map (fun t -> jnum (fld "name" t)) types in
    List.iter (fun d -> if unsafe d "isUnsafe" then raise (Bad "unsafe declaration is rejected")) (types @ ctors @ recs);
    (* K privileges, index-awareness and the FLAT (flattened multi-motive)
       layout are all DERIVED by the kernel; nothing export-flagged is trusted. *)
    let items =
      List.map (fun t -> ( nm "name" t
          , Decl.Inductive { ty = get sc.exprs (jnum (fld "type" t)) "expr"
              ; levels = levels_of sc t; n_params = jnum (fld "numParams" t)
              ; n_indices = jnum (fld "numIndices" t)
              ; ctors = Array.of_list (List.filter (fun c -> fld "induct" c = fld "name" t) ctors
                  |> List.map (fun c -> { Decl.ctor_name = nm "name" c
                      ; Decl.ctor_type = get sc.exprs (jnum (fld "type" c)) "expr"
                      ; Decl.n_fields = jnum (fld "numFields" c) }))
              ; is_prop = false; is_k_target = false; subsingleton = false; is_rec = false }) ) types
      @ List.map (fun c -> ( nm "name" c
          , Decl.Constructor { levels = levels_of sc c; ind = nm "induct" c
              ; ty = get sc.exprs (jnum (fld "type" c)) "expr"
              ; n_fields = jnum (fld "numFields" c) }) ) ctors
      @ List.map (fun r -> let ids = List.map jnum (jarr (fld "all" r)) in
          if ids = [] then raise (Bad "recursor without inductive (the export names no inductive for it)");  (* Lean: "unknown constant". A recursor declaration that covers nothing is a defect in the export,     the same class the next line already rejects for a malformed list. *)
          if List.length ids <> List.length tids || not (List.for_all (fun a -> List.mem a tids) ids)
             || not (List.for_all (fun t -> List.mem t ids) tids)
          then raise (Bad "recursor does not cover its inductive block"); (* split/subset/duplicate mutants are forged: Lean 3.1.0 writes the full mutual closure in `all` *)
          let ind = get sc.names (List.hd ids) "name" in
          let name = nm "name" r and nmot = jnum (fld "numMotives" r) in
          (* the kernel re-derives the recursor shape; flat shape: `I.rec` plus aux
             variants `I.rec_1`, `I.rec_2`, ... *)
          let pfx = ind ^ ".rec" in let ok_name = Name.equal name pfx
            || (String.starts_with ~prefix:pfx name
                && let s = String.sub name (String.length pfx) (String.length name - String.length pfx) in
                   s = "" || String.length s > 1 && s.[0] = '_'
                   && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub s 1 (String.length s - 1))) in
          if not (if nmot > 1 then ok_name else Name.equal name pfx) then
            raise (Bad "recursor with an unexpected name");
          (* flat exports carry computation rules (ctor, field count, closed RHS);
             the kernel type-checks each one, never trusts it *)
          let rules = if nmot <= 1 then [||] else Array.of_list (List.map (fun ru ->
              ( nm "ctor" ru, jnum (fld "nfields" ru)
              , get sc.exprs (jnum (fld "rhs" ru)) "expr" )) (jarr (fld "rules" r))) in ( name
          , Decl.Recursor { levels = levels_of sc r
              ; ty = get sc.exprs (jnum (fld "type" r)) "expr"; ind
              ; n_params = jnum (fld "numParams" r) (* the kernel re-derives it *)
              ; rec_fields = [||] (* the kernel derives the recursive positions *)
              ; n_motives = nmot; n_minors = 0; flat_rules = rules }) ) recs
    in List.iter (fun (n, _) -> if K.Env.lookup sc.env n <> None then raise (Bad ("duplicate declaration " ^ n))) items;
    sc.env <- K.add_block sc.env items

  (* "meta" lines are ignored: the corpus is pinned by fixtures.lock *)
  let process sc line = B.set_scan_stamp 1;
    (* export materialization window: nodes interned during ingest are scan-born;
       add_decl clears the stamp around the kernel's check phase *)
    let o = try parse_json line with Exit -> raise (Scan "malformed NDJSON line")
      | (Failure _ | Invalid_argument _) -> raise (Scan "malformed number") in match o with
    | Jobj _ -> pick "unsupported line key" o
          [ ("in", fun v -> add_name sc (jnum v) o) ; ("il", fun v -> add_level sc (jnum v) o)
          ; ("ie", fun v -> add_expr sc (jnum v) o) ; ("axiom", fun v -> handle_def sc "axiom" v)
          ; ("def", fun v -> handle_def sc "def" v) ; ("thm", fun v -> handle_def sc "thm" v)
          ; ("opaque", fun v -> handle_def sc "opaque" v) ; ("quot", fun q ->
              (* a quot record is one of the four PRIMITIVE quotient constants;
                 Lean hardcodes their types and reduction — bean pins the names,
                 re-type-checks the record's type, and re-derives iota kernel-side *)
              let expect = match jstr (fld "kind" q) with
                | "type" -> "Quot" | "ctor" -> "Quot.mk" | "lift" -> "Quot.lift"
                | "ind" -> "Quot.ind" | _ -> raise (Scan "unknown quot kind") in
              let n = get sc.names (jnum (fld "name" q)) "name" in
              if not (Name.equal n expect) then raise (Scan "quot constant with unexpected name");
              if expect = "Quot" then begin
                match K.Env.lookup sc.env "Eq" with
                | Some (Decl.Inductive { ctors; _ }) when Array.length ctors = 1 -> ()
                | _ -> raise (Scan "quotients require a genuine single-ctor Eq in the environment") end;
              let ls = levels_of sc q in let ty = get sc.exprs (jnum (fld "type" q)) "expr" in
              K.check_quot (jstr (fld "kind" q)) ls ty;
              add_decl sc n (Decl.Quot { levels = ls; ty = ty }))
          ; ("inductive", fun v -> handle_ind sc v) ; ("meta", fun _ -> ()) ]
    | _ -> raise (Scan "NDJSON line is not an object") end
