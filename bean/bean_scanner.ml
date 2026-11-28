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

let parse_json s =
  let n = String.length s and pos = ref 0 in
  let skip () = while !pos < n && (s.[!pos] = ' ' || s.[!pos] = '\t') do incr pos done in
  let hex c =
    let d = Char.code c in
    if d >= 48 && d <= 57 then d - 48 else if d >= 97 && d <= 102 then d - 87
    else if d >= 65 && d <= 70 then d - 55 else raise Exit
  in
  let str () =
    if !pos >= n || s.[!pos] <> '"' then raise Exit;
    incr pos;
    let b = Buffer.create 16 in
    while !pos < n && s.[!pos] <> '"' do
      let c = s.[!pos] in
      incr pos;
      if c <> '\\' then Buffer.add_char b c
      else if !pos >= n then raise Exit
      else begin
        let e = s.[!pos] in
        incr pos;
        Buffer.add_char b
          (match e with
           | '"' -> '"' | '\\' -> '\\' | '/' -> '/' | 'n' -> '\n'
           | 't' -> '\t' | 'r' -> '\r' | 'b' -> '\b' | 'f' -> '\012'
           | 'u' -> (* exports write raw UTF-8; only latin escapes here *)
               if !pos + 3 >= n then raise Exit;
               let code = ((hex s.[!pos] * 16 + hex s.[!pos + 1]) * 16 + hex s.[!pos + 2]) * 16 + hex s.[!pos + 3] in
               pos := !pos + 3;
               if code < 0x80 then Char.chr code else raise (Scan "non-ASCII \\u escape")
           | _ -> raise Exit)
          end
    done;
    if !pos >= n then raise Exit;
    incr pos;
    Jstr (Buffer.contents b)
  in
  let num () =
    let st = !pos in
    while !pos < n && s.[!pos] >= '0' && s.[!pos] <= '9' do incr pos done;
    if !pos = st then raise Exit;
    Jnum (int_of_string (String.sub s st (!pos - st)))
  in
  let rec obj () =
    if !pos >= n then raise Exit;
    if s.[!pos] = '}' then (incr pos; [])
    else begin
      let k = (match value () with Jstr k -> k | _ -> raise Exit) in
      skip ();
      if !pos >= n || s.[!pos] <> ':' then raise Exit;
      incr pos;
      let v = value () in
      skip ();
      if !pos >= n then raise Exit;
      if s.[!pos] = ',' then (incr pos; skip (); (k, v) :: obj ())
      else if s.[!pos] = '}' then (incr pos; [(k, v)])
      else raise Exit
    end
  and arr () =
    if !pos >= n then raise Exit;
    if s.[!pos] = ']' then (incr pos; [])
    else begin
      let v = value () in
      skip ();
      if !pos >= n then raise Exit;
      if s.[!pos] = ',' then (incr pos; skip (); v :: arr ())
      else if s.[!pos] = ']' then (incr pos; [v])
      else raise Exit
    end
  and value () =
    skip ();
    if !pos >= n then raise Exit;
    match s.[!pos] with
    | '{' -> incr pos; skip (); Jobj (obj ())
    | '[' -> incr pos; skip (); Jarr (arr ())
    | '"' -> str ()
    | '0'..'9' -> num ()
    | _ -> (* true/false: no semantic weight for bean; null never appears *)
        if !pos + 4 <= n && String.sub s !pos 4 = "true" then (pos := !pos + 4; Jstr "true")
        else if !pos + 5 <= n && String.sub s !pos 5 = "false" then (pos := !pos + 5; Jstr "false")
        else raise Exit
  in
  let v = value () in
  skip ();
  if !pos <> n then raise Exit;
  v

module Scan (B : Kernel.BACKEND) = struct
  module K = Kernel.Make (B)
  open Kernel (* Name, TypeError *)
  open K

  let nat_cap = 200_000 (* bean desugars Nat literals to unary zero/succ chains *)

  type t =
    { names : (int, string) Hashtbl.t
    ; lvls : (int, B.level) Hashtbl.t
    ; exprs : (int, B.expr) Hashtbl.t
    ; mutable env : K.Env.t }

  let create () =
    let sc = { names = Hashtbl.create 64; lvls = Hashtbl.create 16; exprs = Hashtbl.create 256; env = K.Env.empty } in
    Hashtbl.replace sc.lvls 0 K.Level.zero; (* level 0 is implicit Zero *)
    sc

  let get tbl k d =
    try Hashtbl.find tbl k
    with Not_found -> raise (Scan (Printf.sprintf "reference to undefined %s id %d" d k))

  (* {"in":N,"str":{pre,str}} | {"in":N,"num":{pre,i}}; pre 0 is anonymous *)
  let add_name sc id o =
    let pre, s =
      match assoc "str" o with
      | Some e -> (jnum (fld "pre" e), jstr (fld "str" e))
      | None -> begin
          match assoc "num" o with
          | Some e -> (jnum (fld "pre" e), string_of_int (jnum (fld "i" e)))
          | None -> raise (Scan "name entry without str/num")
        end
    in
    Hashtbl.replace sc.names id (if pre = 0 then s else get sc.names pre "name" ^ "." ^ s)

  let add_level sc id o =
    let lv k = get sc.lvls (jnum (fld k o)) "level" in
    let pair k = match jarr (fld k o) with
      | [a; b] -> (get sc.lvls (jnum a) "level", get sc.lvls (jnum b) "level")
      | _ -> raise (Scan "level pair expected")
    in
    let l =
      if assoc "succ" o <> None then K.Level.succ (lv "succ")
      else if assoc "param" o <> None then K.Level.param (get sc.names (jnum (fld "param" o)) "name")
      else if assoc "max" o <> None then (let (a, b) = pair "max" in K.Level.max a b)
      else if assoc "imax" o <> None then (let (a, b) = pair "imax" in K.Level.imax a b)
      else raise (Scan "unsupported level key")
    in
    Hashtbl.replace sc.lvls id l (* smart constructors keep every stored level canonical *)

  (* Nat desugars only after genuine Nat/zero/succ are in the env (checked) *)
  let nat_gate sc =
    (match K.Env.lookup sc.env "Nat" with Some (Decl.Inductive _) -> true | _ -> false)
    && (match K.Env.lookup sc.env "Nat.zero", K.Env.lookup sc.env "Nat.succ" with
        | Some (Decl.Constructor { ind = i1; _ }), Some (Decl.Constructor { ind = i2; _ }) ->
            Name.equal i1 "Nat" && Name.equal i2 "Nat" | _ -> false)

  let add_expr sc id o =
    let x =
      if assoc "bvar" o <> None then B.mk_bvar (jnum (fld "bvar" o))
      else if assoc "sort" o <> None then B.mk_sort (get sc.lvls (jnum (fld "sort" o)) "level")
      else if assoc "const" o <> None then begin
        let c = Option.get (assoc "const" o) in
        B.mk_const (get sc.names (jnum (fld "name" c)) "name")
          (List.map (fun l -> get sc.lvls (jnum l) "level") (jarr (fld "us" c)))
      end
      else if assoc "app" o <> None then begin
        let a = Option.get (assoc "app" o) in
        B.mk_app (get sc.exprs (jnum (fld "fn" a)) "expr") (get sc.exprs (jnum (fld "arg" a)) "expr")
      end
      else if assoc "lam" o <> None || assoc "forallE" o <> None then begin
        let is_lam = assoc "lam" o <> None in
        let b = Option.value (assoc (if is_lam then "lam" else "forallE") o) ~default:(Jobj []) in
        let n = get sc.names (jnum (fld "name" b)) "name" in
        let eb k = get sc.exprs (jnum (fld k b)) "expr" in
        if is_lam then B.mk_lam n (eb "type") (eb "body") else B.mk_pi n (eb "type") (eb "body")
      end
      else if assoc "letE" o <> None then begin
        let l = Option.get (assoc "letE" o) in
        let el k = get sc.exprs (jnum (fld k l)) "expr" in
        B.mk_let (get sc.names (jnum (fld "name" l)) "name") (el "type") (el "value") (el "body")
      end
      else if assoc "proj" o <> None then begin
        (* lean4export: struct = base expr id, typeName = structure name id *)
        let p = Option.get (assoc "proj" o) in
        B.mk_proj (get sc.names (jnum (fld "typeName" p)) "name") (jnum (fld "idx" p))
          (get sc.exprs (jnum (fld "struct" p)) "expr")
      end
      else if assoc "natVal" o <> None then begin
        let v = jstr (fld "natVal" o) in
        let c = (try int_of_string v with _ -> max_int) in (* Overflow -> too big *)
        if c < 0 || c > nat_cap then
          raise (Scan (Printf.sprintf "Nat literal %s exceeds bean's unary desugaring cap" v));
        if not (nat_gate sc) then raise (Scan "Nat literal before genuine Nat is in the environment");
        let acc = ref (B.mk_const "Nat.zero" []) in
        for _ = 1 to c do acc := B.mk_app (B.mk_const "Nat.succ" []) !acc done;
        !acc
      end
      else if assoc "strVal" o <> None then raise (Scan "String literals are outside bean's current claims")
      else raise (Scan "unsupported expression key")
    in
    Hashtbl.replace sc.exprs id x

  let levels_of sc o =
    List.map (fun id -> get sc.names (jnum id) "name") (jarr (fld "levelParams" o))

  let unsafe o k = (match fld k o with Jstr "true" -> true | _ -> false)

  let add_decl sc n d =
    if K.Env.lookup sc.env n <> None then raise (Bad ("duplicate declaration " ^ n));
    sc.env <- K.add_checked sc.env n d

  let handle_def sc kind d =
    let name = get sc.names (jnum (fld "name" d)) "name" in
    (match assoc "safety" d with
     | Some s -> if jstr s <> "safe" then raise (Bad (Printf.sprintf "%s: '%s' safety is rejected" name (jstr s)))
     | None -> ());
    if unsafe d "isUnsafe" then raise (Bad (name ^ ": unsafe declaration is rejected"));
    let levels = levels_of sc d in
    let ty = get sc.exprs (jnum (fld "type" d)) "expr" in
    let value () = get sc.exprs (jnum (fld "value" d)) "expr" in
    let decl =
      match kind with
      | "axiom" -> Decl.Axiom { levels; ty }
      | "thm" -> Decl.Theorem { levels; ty; body = value () }
      | _ ->
          let opaque = (match assoc "hints" d with Some (Jstr h) -> String.equal h "opaque" | _ -> false) in
          if opaque then Decl.Opaque { levels; ty; body = value () }
          else Decl.Definition { levels; ty; body = value () }
    in
    add_decl sc name decl

  (* an "inductive" line is a whole mutual/nested block: types+ctors+recs *)
  let handle_ind sc o =
    let types = jarr (fld "types" o) and ctors = jarr (fld "ctors" o) and recs = jarr (fld "recs" o) in
    let nm k j = get sc.names (jnum (fld k j)) "name" in
    List.iter (fun d -> if unsafe d "isUnsafe" then raise (Bad "unsafe declaration is rejected")) (types @ ctors @ recs);
    List.iter
      (fun r ->
        (* declines: bean does not yet verify these (P2), never a trust *)
        if jstr (fld "k" r) <> "false" then raise (Scan "K-style recursor rules (P2)");
        if jnum (fld "numIndices" r) <> 0 then raise (Scan "index-aware recursors (P2)");
        if jnum (fld "numMotives" r) <> 1 then raise (Scan "multi-motive recursors (P2)"))
      recs;
    let items =
      List.map
        (fun t ->
          ( nm "name" t
          , Decl.Inductive
              { ty = get sc.exprs (jnum (fld "type" t)) "expr"
              ; levels = levels_of sc t
              ; n_params = jnum (fld "numParams" t)
              ; n_indices = jnum (fld "numIndices" t)
              ; ctors =
                  Array.of_list
                    (List.filter (fun c -> fld "induct" c = fld "name" t) ctors
                     |> List.map (fun c ->
                          { Decl.ctor_name = nm "name" c
                          ; Decl.ctor_type = get sc.exprs (jnum (fld "type" c)) "expr"
                          ; Decl.n_fields = jnum (fld "numFields" c) }))
              ; is_prop = false
              ; is_k_target = false (* the kernel derives all three; export flags ignored *)
              ; subsingleton = false }) )
        types
      @ List.map
          (fun c ->
            ( nm "name" c
            , Decl.Constructor
                { levels = levels_of sc c
                ; ind = nm "induct" c
                ; ty = get sc.exprs (jnum (fld "type" c)) "expr"
                ; n_fields = jnum (fld "numFields" c) }) )
          ctors
      @ List.map
          (fun r ->
            let ind =
              match jarr (fld "all" r) with
              | x :: _ -> get sc.names (jnum x) "name"
              | [] -> raise (Scan "recursor without inductive")
            in
            let name = nm "name" r in
            if not (Name.equal name (ind ^ ".rec")) then raise (Bad "recursor with an unexpected name");
            ( name
            , Decl.Recursor
                { levels = levels_of sc r
                ; ty = get sc.exprs (jnum (fld "type" r)) "expr"
                ; ind
                ; n_params = jnum (fld "numParams" r) (* the kernel re-derives it *)
                ; rec_fields = [||] } )) (* the kernel derives the recursive positions *)
        recs
    in
    List.iter (fun (n, _) -> if K.Env.lookup sc.env n <> None then raise (Bad ("duplicate declaration " ^ n))) items;
    sc.env <- K.add_block sc.env items

  (* "meta" lines are ignored: the corpus is pinned by fixtures.lock *)
  let process sc line =
    let o =
      try parse_json line with
      | Exit -> raise (Scan "malformed NDJSON line")
      | (Failure _ | Invalid_argument _) -> raise (Scan "malformed number")
    in
    match o with
    | Jobj _ -> begin
        match List.find_opt (fun k -> assoc k o <> None)
                ["in"; "il"; "ie"; "axiom"; "def"; "thm"; "opaque"; "quot"; "inductive"; "meta"] with
        | Some "in" -> add_name sc (jnum (fld "in" o)) o
        | Some "il" -> add_level sc (jnum (fld "il" o)) o
        | Some "ie" -> add_expr sc (jnum (fld "ie" o)) o
        | Some ("axiom" | "def" | "thm" | "opaque" as k) -> handle_def sc k (Option.get (assoc k o))
        | Some "quot" -> raise (Scan "quotients are not yet verified by bean (P2)")
        | Some "inductive" -> handle_ind sc (Option.get (assoc "inductive" o))
        | Some "meta" -> ()
        | _ -> raise (Scan "unsupported line key")
      end
    | _ -> raise (Scan "NDJSON line is not an object")
end
