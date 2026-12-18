import Lean
import Lean2Zig.ExternMap
import Lean2Zig.Collect

namespace Lean2Zig

open Lean
open Lean.IR

structure EmitConfig where
  allowStubExterns : Bool := false
  emitMainWrapper : Bool := true
  emitRuntimeExports : Bool := true
  exportPrefix : String := ""
  ioErrorToStringFn? : Option Name := none

structure EmitResult where
  zigCode : String
  unmappedExterns : Array (Name × String)
  exportedSymbols : Array (Name × String)
  hasMain : Bool
  mainTakesArgs : Bool
  mainReturnsUInt32 : Bool

private def irTypeToZig : IRType → String
  | .float => "f64"
  | .float32 => "f32"
  | .uint8 => "u8"
  | .uint16 => "u16"
  | .uint32 => "u32"
  | .uint64 => "u64"
  | .usize => "usize"
  | .object | .tobject | .tagged | .erased | .void => "rt.Obj"
  | .struct _ _ | .union _ _ => "rt.Obj"

private def defaultValForType : IRType → String
  | .float => "0.0"
  | .float32 => "0.0"
  | .uint8 | .uint16 | .uint32 | .uint64 | .usize => "0"
  | _ => "rt.box(0)"

private def boxOpForType : IRType → String
  | .usize => "rt.boxUsize"
  | .uint32 => "rt.boxUint32"
  | .uint64 => "rt.boxUint64"
  | .float => "rt.boxFloat"
  | .float32 => "rt.boxFloat32"
  | _ => "rt.box"

private def unboxOpForType : IRType → String
  | .usize => "rt.unboxUsize"
  | .uint32 => "rt.unboxUint32"
  | .uint64 => "rt.unboxUint64"
  | .float => "rt.unboxFloat"
  | .float32 => "rt.unboxFloat32"
  | _ => "rt.unbox"

private def sprojOpForType : IRType → String
  | .float => "rt.ctorGetFloat"
  | .float32 => "rt.ctorGetFloat32"
  | .uint8 => "rt.ctorGetUint8"
  | .uint16 => "rt.ctorGetUint16"
  | .uint32 => "rt.ctorGetUint32"
  | .uint64 => "rt.ctorGetUint64"
  | _ => "rt.ctorGetUint8"

private def ssetOpForType : IRType → String
  | .float => "rt.ctorSetFloat"
  | .float32 => "rt.ctorSetFloat32"
  | .uint8 => "rt.ctorSetUint8"
  | .uint16 => "rt.ctorSetUint16"
  | .uint32 => "rt.ctorSetUint32"
  | .uint64 => "rt.ctorSetUint64"
  | _ => "rt.ctorSetUint8"

private def hexDigit (n : UInt8) : Char :=
  if n < 10 then Char.ofNat (48 + n.toNat)
  else Char.ofNat (87 + n.toNat)

/-- Escape a Lean string into an exact byte-for-byte UTF-8 Zig string literal. -/
private def quoteZigString (s : String) : String := Id.run do
  let bytes := s.toUTF8
  let mut out := "\""
  for b in bytes do
    if b == 10 then out := out ++ "\\n"
    else if b == 13 then out := out ++ "\\r"
    else if b == 9 then out := out ++ "\\t"
    else if b == 92 then out := out ++ "\\\\"
    else if b == 34 then out := out ++ "\\\""
    else if b >= 32 && b <= 126 then
      out := out.push (Char.ofNat b.toNat)
    else
      out := out ++ "\\x"
      out := out.push (hexDigit (b / 16))
      out := out.push (hexDigit (b % 16))
  return out ++ "\""

private def mangleFnName (n : Name) : String :=
  "l_" ++ n.mangle (pre := "")

private def varName (v : VarId) : String :=
  s!"x_{v.idx}"

private def paramWireName (v : VarId) : String :=
  s!"_p_{v.idx}"

private def jpTagName (j : JoinPointId) : String :=
  s!"b_{j.idx}"

private def nonVoidParams (ps : Array Param) : Array Param :=
  ps.filter fun p => !p.ty.isVoid

private def isBoxedDeclName (n : Name) : Bool :=
  Lean.Compiler.LCNF.isBoxedName n

private def closureMaxArgs : Nat := 16

private def offsetExpr (n offset : Nat) : String :=
  if n == 0 then s!"{offset}"
  else if offset == 0 then s!"@sizeOf(rt.Obj) * {n}"
  else s!"@sizeOf(rt.Obj) * {n} + {offset}"

private def ctorScalarSizeExpr (usize ssize : Nat) : String :=
  if usize == 0 then s!"{ssize}"
  else if ssize == 0 then s!"@sizeOf(usize) * {usize}"
  else s!"@sizeOf(usize) * {usize} + {ssize}"

private def expandTemplate (pat : String) (args : Array String) : String :=
  Lean.expandExternPattern pat args.toList

private structure EmitCtx where
  env : Environment
  prog : CollectedProgram
  cfg : EmitConfig
  currFn : Name := .anonymous
  currParams : Array Param := #[]
  currRetType : IRType := .object
  varTypes : Std.HashMap Nat IRType := {}
  jpParams : Std.HashMap Nat (Array Param) := {}
  useLabeledSwitch : Bool := false

private structure EmitState where
  buf : String := ""
  indent : Nat := 0
  unmapped : Std.HashMap String Name := {}
  papExterns : NameSet := {}
  globalDoneFlags : Array String := #[]
  bigNatLits : Std.HashSet String := {}

private abbrev EmitM := ReaderT EmitCtx (StateM EmitState)

private def writeStr (s : String) : EmitM Unit :=
  modify fun st => { st with buf := st.buf ++ s }

private def writeIndent : EmitM Unit := do
  let n := (← get).indent
  if n > 0 then
    writeStr (String.ofList (List.replicate (n * 4) ' '))

private def emitLn (s : String) : EmitM Unit := do
  writeIndent
  writeStr s
  writeStr "\n"

private def emitBlank : EmitM Unit :=
  writeStr "\n"

private def withIndent (act : EmitM α) : EmitM α := do
  modify fun st => { st with indent := st.indent + 1 }
  let r ← act
  modify fun st => { st with indent := st.indent - 1 }
  return r

private def getExternCName? (env : Environment) (fn : Name) : Option ExternEntry :=
  match getExternAttrData? env fn with
  | some data => getExternEntryFor data `c
  | none => none

private def isExternDecl (env : Environment) (prog : CollectedProgram) (fn : Name) : Bool :=
  match getExternCName? env fn with
  | some (.standard _ _) | some (.inline _ _) => true
  | _ =>
    match prog.allDecls.get? fn with
    | some (.extern _ _ _ ext) =>
      match getExternEntryFor ext `c with
      | some (.standard _ _) | some (.inline _ _) => true
      | _ => false
    | _ => false

private def getExternEntry (env : Environment) (prog : CollectedProgram) (fn : Name) : Option ExternEntry :=
  match getExternCName? env fn with
  | some e@(.standard _ _) => some e
  | some e@(.inline _ _) => some e
  | _ =>
    match prog.allDecls.get? fn with
    | some (.extern _ _ _ ext) => getExternEntryFor ext `c
    | _ => none

private def argToZig (a : Arg) (expectedTy : IRType := .object) : String :=
  match a with
  | .var v => varName v
  | .erased => defaultValForType expectedTy

private def argToZigObj (a : Arg) : String :=
  match a with
  | .var v => varName v
  | .erased => "rt.box(0)"

/-- Scan a `FnBody` to collect all variable types, local vars, and flattened join points. -/
private structure FnScan where
  varTypes : Std.HashMap Nat IRType := {}
  localVars : Array (VarId × IRType) := #[]
  seenVars : Std.HashSet Nat := {}
  jps : Array (JoinPointId × Array Param × FnBody) := #[]
  jpParams : Std.HashMap Nat (Array Param) := {}
  hasTailCall : Bool := false

private partial def scanFnBody (currFn : Name) (b : FnBody) (s : FnScan) : FnScan :=
  match b with
  | .vdecl x ty e rest =>
    let isSelfTail :=
      match e, rest with
      | .fap fn _, .ret (.var x') => fn == currFn && x == x'
      | _, _ => false
    if isSelfTail then
      { s with hasTailCall := true }
    else
      let s :=
        if s.seenVars.contains x.idx then s
        else
          { s with
            varTypes := s.varTypes.insert x.idx ty
            localVars := s.localVars.push (x, ty)
            seenVars := s.seenVars.insert x.idx }
      scanFnBody currFn rest s
  | .jdecl j xs v rest =>
    let s := xs.foldl (init := s) fun acc p =>
      if acc.seenVars.contains p.x.idx then acc
      else
        { acc with
          varTypes := acc.varTypes.insert p.x.idx p.ty
          localVars := acc.localVars.push (p.x, p.ty)
          seenVars := acc.seenVars.insert p.x.idx }
    let s := { s with
      jps := s.jps.push (j, xs, v)
      jpParams := s.jpParams.insert j.idx xs }
    let s := scanFnBody currFn v s
    scanFnBody currFn rest s
  | .set _ _ _ rest | .uset _ _ _ rest | .sset _ _ _ _ _ rest | .setTag _ _ rest
  | .inc _ _ _ _ rest | .dec _ _ _ _ rest | .del _ rest =>
    scanFnBody currFn rest s
  | .case _ _ _ alts =>
    alts.foldl (fun acc alt => scanFnBody currFn alt.body acc) s
  | .ret _ | .jmp _ _ | .unreachable => s

/-- Detect whether parallel assignment `ps[i] := args[i]` has a read-after-write hazard. -/
private def hasOverwriteHazard (ps : Array Param) (args : Array Arg) : Bool := Id.run do
  let n := min ps.size args.size
  for i in [:n] do
    let p := ps[i]!
    for j in [i + 1 : n] do
      match args[j]! with
      | .var v => if v == p.x then return true
      | .erased => pure ()
  return false

private def emitParallelAssign (ps : Array Param) (args : Array Arg) : EmitM Unit := do
  let n := min ps.size args.size
  if hasOverwriteHazard ps args then
    emitLn "{"
    withIndent do
      for i in [:n] do
        let p := ps[i]!
        let a := args[i]!
        let same := match a with | .var v => v == p.x | .erased => false
        unless same do
          emitLn s!"const _tmp_{i}: {irTypeToZig p.ty} = {argToZig a p.ty};"
      for i in [:n] do
        let p := ps[i]!
        let a := args[i]!
        let same := match a with | .var v => v == p.x | .erased => false
        unless same do
          emitLn s!"{varName p.x} = _tmp_{i};"
    emitLn "}"
  else
    for i in [:n] do
      let p := ps[i]!
      let a := args[i]!
      let same := match a with | .var v => v == p.x | .erased => false
      unless same do
        emitLn s!"{varName p.x} = {argToZig a p.ty};"

private def emitExternCallExpr (fn : Name) (cName : String) (retTy : IRType)
    (argStrs : Array String) (ownedObjArgs : Array String := #[]) : EmitM String := do
  match lookupExtern cName with
  | some (.call zigFn) =>
    let joined := String.intercalate ", " argStrs.toList
    return s!"{zigFn}({joined})"
  | some (.template pat) =>
    return expandTemplate pat argStrs
  | some (.unsupported reason) =>
    modify fun st => { st with unmapped := st.unmapped.insert cName fn }
    if (← read).cfg.allowStubExterns then
      if cName.startsWith "lean_io_" && retTy.isObj then
        let decs := String.intercalate " " (ownedObjArgs.map fun a => s!"rt.dec({a});").toList
        return s!"blk_stub: \{ {decs} break :blk_stub rt.ioUnsupported(\"unsupported Tier-2 extern: {cName} ({reason})\"); }"
      else
        return s!"blk_stub: \{ rt.panicInternal(\"unsupported Tier-2 extern: {cName} ({reason})\"); break :blk_stub {defaultValForType retTy}; }"
    else
      return s!"@compileError(\"unsupported Tier-2 extern: {cName} ({reason})\")"
  | none =>
    modify fun st => { st with unmapped := st.unmapped.insert cName fn }
    if (← read).cfg.allowStubExterns then
      if cName.startsWith "lean_io_" && retTy.isObj then
        let decs := String.intercalate " " (ownedObjArgs.map fun a => s!"rt.dec({a});").toList
        return s!"blk_stub: \{ {decs} break :blk_stub rt.ioUnsupported(\"unmapped extern: {cName}\"); }"
      else
        return s!"blk_stub: \{ rt.panicInternal(\"unmapped extern: {cName}\"); break :blk_stub {defaultValForType retTy}; }"
    else
      return s!"@compileError(\"unmapped extern: {cName}\")"

private def collectOwnedObjCallArgs (ps : Array Param) (ys : Array Arg) : Array String := Id.run do
  let n := min ps.size ys.size
  let mut out : Array String := #[]
  for i in [:n] do
    let p := ps[i]!
    if p.ty.isVoid || p.ty.isErased then continue
    if p.ty.isObj && !p.borrow then
      out := out.push (argToZigObj ys[i]!)
  return out

private def formatCallArgs (ps : Array Param) (ys : Array Arg) (omitErased : Bool) : Array String := Id.run do
  let n := min ps.size ys.size
  let mut out : Array String := #[]
  for i in [:n] do
    let p := ps[i]!
    if p.ty.isVoid then continue
    if omitErased && p.ty.isErased then continue
    out := out.push (argToZig ys[i]! p.ty)
  -- If `ys` has more args than `ps` (defensive), include remaining as Obj.
  for i in [n : ys.size] do
    out := out.push (argToZigObj ys[i]!)
  return out

private def emitVDecl (x : VarId) (ty : IRType) (e : IR.Expr) : EmitM Unit := do
  let ctx ← read
  let lhs := varName x
  match e with
  | .ctor info ys =>
    if info.isScalar then
      emitLn s!"{lhs} = rt.box({info.cidx});"
    else
      let ssz := ctorScalarSizeExpr info.usize info.ssize
      emitLn s!"{lhs} = rt.allocCtor({info.cidx}, {info.size}, {ssz});"
      for i in [:ys.size] do
        emitLn s!"rt.ctorSet({lhs}, {i}, {argToZigObj ys[i]!});"
  | .reset n y =>
    let yv := varName y
    emitLn s!"if (rt.isExclusive({yv})) \{"
    withIndent do
      for i in [:n] do
        emitLn s!"rt.ctorRelease({yv}, {i});"
      emitLn s!"{lhs} = {yv};"
    emitLn "} else {"
    withIndent do
      emitLn s!"rt.decRef({yv});"
      emitLn s!"{lhs} = rt.box(0);"
    emitLn "}"
  | .reuse y info updt ys =>
    let yv := varName y
    let ssz := ctorScalarSizeExpr info.usize info.ssize
    emitLn s!"if (rt.isScalar({yv})) \{"
    withIndent do
      emitLn s!"{lhs} = rt.allocCtor({info.cidx}, {info.size}, {ssz});"
    emitLn "} else {"
    withIndent do
      emitLn s!"{lhs} = {yv};"
      if updt then
        emitLn s!"rt.ctorSetTag({lhs}, {info.cidx});"
    emitLn "}"
    for i in [:ys.size] do
      emitLn s!"rt.ctorSet({lhs}, {i}, {argToZigObj ys[i]!});"
  | .proj i y =>
    emitLn s!"{lhs} = rt.ctorGet({varName y}, {i});"
  | .uproj i y =>
    emitLn s!"{lhs} = rt.ctorGetUsize({varName y}, {i});"
  | .sproj n offset y =>
    emitLn s!"{lhs} = {sprojOpForType ty}({varName y}, {offsetExpr n offset});"
  | .fap c ys =>
    let decl? := ctx.prog.allDecls.get? c
    let ps := match decl? with | some d => d.params | none => #[]
    if let some implName := ctx.prog.resolvedExterns.get? c then
      let implPs := match ctx.prog.allDecls.get? implName with | some d => d.params | none => #[]
      let valArgs := formatCallArgs ps ys (omitErased := true)
      let mappedArgs : Array String := Id.run do
        let mut out : Array String := #[]
        let mut vi : Nat := 0
        for ip in implPs do
          if ip.ty.isVoid then continue
          if ip.ty.isErased then
            out := out.push "rt.box(0)"
          else
            out := out.push (valArgs.getD vi (defaultValForType ip.ty))
            vi := vi + 1
        return out
      if implPs.isEmpty && mappedArgs.isEmpty then
        emitLn s!"{lhs} = get_{mangleFnName implName}();"
      else
        let joined := String.intercalate ", " mappedArgs.toList
        emitLn s!"{lhs} = {mangleFnName implName}({joined});"
    else if isExternDecl ctx.env ctx.prog c then
      match getExternEntry ctx.env ctx.prog c with
      | some (.standard _ cName) =>
        let argStrs := formatCallArgs ps ys (omitErased := true)
        let ownedObjs := collectOwnedObjCallArgs ps ys
        let callExpr ← emitExternCallExpr c cName ty argStrs ownedObjs
        emitLn s!"{lhs} = {callExpr};"
      | some (.inline _ pat) =>
        let argStrs := formatCallArgs ps ys (omitErased := false)
        let callExpr := expandTemplate pat argStrs
        emitLn s!"{lhs} = {callExpr};"
      | _ =>
        emitLn s!"{lhs} = rt.panicInternal(\"unexpected extern form for {c}\");"
    else
      let nvPs := nonVoidParams ps
      if ps.isEmpty && ys.isEmpty then
        emitLn s!"{lhs} = get_{mangleFnName c}();"
      else if nvPs.size > closureMaxArgs && isBoxedDeclName c then
        let argStrs := formatCallArgs ps ys (omitErased := false)
        let joined := String.intercalate ", " argStrs.toList
        emitLn "{"
        withIndent do
          emitLn s!"var _aargs = [_]rt.Obj\{ {joined} };"
          emitLn s!"{lhs} = {mangleFnName c}(&_aargs);"
        emitLn "}"
      else
        let argStrs := formatCallArgs ps ys (omitErased := false)
        let joined := String.intercalate ", " argStrs.toList
        emitLn s!"{lhs} = {mangleFnName c}({joined});"
  | .pap c ys =>
    let targetName := ctx.prog.resolvedExterns.getD c c
    let decl? := ctx.prog.allDecls.get? targetName
    let ps := match decl? with | some d => d.params | none => #[]
    let arity := (nonVoidParams ps).size
    if !(ctx.prog.resolvedExterns.contains c) && isExternDecl ctx.env ctx.prog c then
      modify fun st => { st with papExterns := st.papExterns.insert c }
    emitLn s!"{lhs} = rt.allocClosure(@ptrCast(&{mangleFnName targetName}), {arity}, {ys.size});"
    for i in [:ys.size] do
      emitLn s!"rt.closureSet({lhs}, {i}, {argToZigObj ys[i]!});"
  | .ap f ys =>
    let fv := varName f
    let argStrs := ys.map argToZigObj
    if ys.size <= closureMaxArgs then
      let joined := String.intercalate ", " argStrs.toList
      emitLn s!"{lhs} = rt.apply{ys.size}({fv}, {joined});"
    else
      let joined := String.intercalate ", " argStrs.toList
      emitLn "{"
      withIndent do
        emitLn s!"const _aargs = [_]rt.Obj\{ {joined} };"
        emitLn s!"{lhs} = rt.applyM({fv}, {ys.size}, &_aargs);"
      emitLn "}"
  | .box boxTy y =>
    let yv := varName y
    let op := boxOpForType boxTy
    if op == "rt.box" then
      -- Cast small unsigned types to `usize` for `rt.box`.
      emitLn s!"{lhs} = rt.box(@as(usize, {yv}));"
    else
      emitLn s!"{lhs} = {op}({yv});"
  | .unbox y =>
    let yv := varName y
    let op := unboxOpForType ty
    if op == "rt.unbox" then
      if ty.isScalar then
        emitLn s!"{lhs} = @truncate(rt.unbox({yv}));"
      else
        emitLn "rt.panicInternal(\"unreachable unbox into non-scalar type\");"
    else
      emitLn s!"{lhs} = {op}({yv});"
  | .isShared y =>
    emitLn s!"{lhs} = rt.isShared({varName y});"
  | .lit v =>
    match v with
    | .num n =>
      if ty.isScalar then
        emitLn s!"{lhs} = @as({irTypeToZig ty}, {n});"
      else if n < 2147483648 then
        -- Fits in a 31-bit tagged scalar on both 32-bit (wasm32/x86) and 64-bit targets.
        emitLn s!"{lhs} = rt.box({n});"
      else
        -- Hoist >= 2^31 Nat literals into persistent deduplicated globals so 64-bit-compiled
        -- `.ir` files that omit `dec` on `< 2^63` literals never leak on 32-bit/wasm32 targets.
        let decStr := toString n
        modify fun st => { st with bigNatLits := st.bigNatLits.insert decStr }
        emitLn s!"{lhs} = get_lit_nat_{decStr}();"
    | .str s =>
      emitLn s!"{lhs} = rt.mkStringUnchecked({quoteZigString s}, {s.length});"

private partial def emitFnBody (b : FnBody) : EmitM Unit := do
  let ctx ← read
  match b with
  | .jdecl _ _ _ rest =>
    -- Join points are lifted into labeled switch arms at function level.
    emitFnBody rest
  | .vdecl x ty e rest =>
    let isSelfTail :=
      match e, rest with
      | .fap fn _, .ret (.var x') => fn == ctx.currFn && x == x'
      | _, _ => false
    if isSelfTail then
      let .fap _ ys := e | unreachable!
      let nvPs := nonVoidParams ctx.currParams
      let nvYs := Id.run do
        let mut out : Array Arg := #[]
        for i in [:min ctx.currParams.size ys.size] do
          if !ctx.currParams[i]!.ty.isVoid then
            out := out.push ys[i]!
        return out
      emitParallelAssign nvPs nvYs
      emitLn "continue :_sw ._start;"
    else
      emitVDecl x ty e
      emitFnBody rest
  | .set x i y rest =>
    emitLn s!"rt.ctorSet({varName x}, {i}, {argToZigObj y});"
    emitFnBody rest
  | .uset x i y rest =>
    emitLn s!"rt.ctorSetUsize({varName x}, {i}, {varName y});"
    emitFnBody rest
  | .sset x i offset y ty rest =>
    emitLn s!"{ssetOpForType ty}({varName x}, {offsetExpr i offset}, {varName y});"
    emitFnBody rest
  | .setTag x cidx rest =>
    emitLn s!"rt.ctorSetTag({varName x}, {cidx});"
    emitFnBody rest
  | .inc x n check persistent rest =>
    unless persistent do
      if n == 1 then
        let fn := if check then "rt.inc" else "rt.incRef"
        emitLn s!"{fn}({varName x});"
      else
        let fn := if check then "rt.incN" else "rt.incRefN"
        emitLn s!"{fn}({varName x}, {n});"
    emitFnBody rest
  | .dec x n check persistent rest =>
    unless persistent do
      let fn := if check then "rt.dec" else "rt.decRef"
      for _ in [:n] do
        emitLn s!"{fn}({varName x});"
    emitFnBody rest
  | .del x rest =>
    emitLn s!"rt.delObject({varName x});"
    emitFnBody rest
  | .case _ x xType alts =>
    let actualTy := ctx.varTypes.getD x.idx xType
    let discr := if actualTy.isObj then s!"rt.objTag({varName x})" else varName x
    if alts.isEmpty then
      emitLn "rt.panicUnreachable();"
    else if alts.size == 1 then
      emitFnBody alts[0]!.body
    else if alts.size == 2 && !alts[0]!.isDefault then
      match alts[0]! with
      | .ctor info b1 =>
        emitLn s!"if ({discr} == {info.cidx}) \{"
        withIndent (emitFnBody b1)
        emitLn "} else {"
        withIndent (emitFnBody alts[1]!.body)
        emitLn "}"
      | .default _ => unreachable!
    else
      emitLn s!"switch ({discr}) \{"
      withIndent do
        let mut hasDefault := false
        for alt in alts do
          match alt with
          | .ctor info body =>
            emitLn s!"{info.cidx} => \{"
            withIndent (emitFnBody body)
            emitLn "},"
          | .default body =>
            hasDefault := true
            emitLn "else => {"
            withIndent (emitFnBody body)
            emitLn "},"
        unless hasDefault do
          emitLn "else => rt.panicUnreachable(),"
      emitLn "}"
  | .ret a =>
    emitLn s!"return {argToZig a ctx.currRetType};"
  | .jmp j ys =>
    let ps := ctx.jpParams.getD j.idx #[]
    let nvPs := nonVoidParams ps
    let nvYs := Id.run do
      let mut out : Array Arg := #[]
      for i in [:min ps.size ys.size] do
        if !ps[i]!.ty.isVoid then
          out := out.push ys[i]!
      return out
    emitParallelAssign nvPs nvYs
    emitLn s!"continue :_sw .{jpTagName j};"
  | .unreachable =>
    emitLn "rt.panicUnreachable();"

private def emitFunctionBodyWithScan (declName : Name) (ps : Array Param) (retTy : IRType) (body : FnBody)
    (isBoxedArrayArgs : Bool) : EmitM Unit := do
  -- Seed varTypes with parameters.
  let initScan : FnScan := ps.foldl (init := {}) fun acc p =>
    { acc with
      varTypes := acc.varTypes.insert p.x.idx p.ty
      seenVars := acc.seenVars.insert p.x.idx }
  let scan := scanFnBody declName body initScan
  let needSwitch := !scan.jps.isEmpty || scan.hasTailCall

  -- Unpack parameters into mutable local vars.
  if isBoxedArrayArgs then
    let nvPs := nonVoidParams ps
    for i in [:nvPs.size] do
      let p := nvPs[i]!
      emitLn s!"var {varName p.x}: rt.Obj = _args[{i}];"
      emitLn s!"_ = &{varName p.x};"
  else
    for p in ps do
      if p.ty.isVoid then
        emitLn s!"var {varName p.x}: rt.Obj = rt.box(0);"
        emitLn s!"_ = &{varName p.x};"
      else
        emitLn s!"var {varName p.x}: {irTypeToZig p.ty} = {paramWireName p.x};"
        emitLn s!"_ = &{varName p.x};"

  -- Declare all local & join-point variables once at function scope.
  for (v, ty) in scan.localVars do
    emitLn s!"var {varName v}: {irTypeToZig ty} = undefined;"
    emitLn s!"_ = &{varName v};"

  let ctxMod := fun (ctx : EmitCtx) =>
    { ctx with
      currFn := declName
      currParams := ps
      currRetType := retTy
      varTypes := scan.varTypes
      jpParams := scan.jpParams
      useLabeledSwitch := needSwitch }

  withReader ctxMod do
    if needSwitch then
      let mut enumFields := "_start"
      for (j, _, _) in scan.jps do
        enumFields := enumFields ++ s!", {jpTagName j}"
      emitLn s!"const _Blk = enum \{ {enumFields} };"
      emitLn "_sw: switch (@as(_Blk, ._start)) {"
      withIndent do
        emitLn "._start => {"
        withIndent (emitFnBody body)
        emitLn "},"
        for (j, _, jpBody) in scan.jps do
          emitLn s!".{jpTagName j} => \{"
          withIndent (emitFnBody jpBody)
          emitLn "},"
      emitLn "}"
    else
      emitFnBody body

private def emitFDecl (d : IR.Decl) : EmitM Unit := do
  let .fdecl name ps retTy body _ := d | return
  let ctx ← read
  let zigName := mangleFnName name
  let retStr := irTypeToZig retTy

  if ps.isEmpty then
    -- 0-arg closed constant / initialized global: process-level Once (lock-free acquire load on fast path, zero TLS).
    let stateFlag := s!"g_{zigName}_state"
    modify fun st => { st with globalDoneFlags := st.globalDoneFlags.push stateFlag }
    emitLn s!"var g_{zigName}: {retStr} = undefined;"
    emitLn s!"var {stateFlag}: u8 = 0;"

    if let some initFn := getBuiltinInitFnNameFor? ctx.env name <|> getInitFnNameFor? ctx.env name then
      emitLn s!"fn tryInit_{zigName}() bool \{"
      withIndent do
        emitLn s!"if (rt.onceIsDone(&{stateFlag})) return true;"
        emitLn s!"switch (rt.onceBegin(&{stateFlag})) \{"
        withIndent do
          emitLn ".done => return true,"
          emitLn ".failed => return false,"
          emitLn ".run => {},"
        emitLn "}"
        emitLn "ensureResetRegistered();"
        emitLn s!"const _res = {mangleFnName initFn}();"
        emitLn "if (!rt.ioResultIsOk(_res)) {"
        withIndent do
          emitLn "showUncaughtException(_res);"
          emitLn "rt.dec(_res);"
          emitLn s!"rt.onceEnd(&{stateFlag}, false);"
          emitLn "return false;"
        emitLn "}"
        emitLn "const _val = rt.ioResultGetValue(_res);"
        if retTy.isScalar then
          let op := unboxOpForType retTy
          if op == "rt.unbox" then
            emitLn s!"g_{zigName} = @truncate(rt.unbox(_val));"
          else
            emitLn s!"g_{zigName} = {op}(_val);"
        else
          emitLn "rt.inc(_val);"
          emitLn "rt.markPersistent(_val);"
          emitLn s!"g_{zigName} = _val;"
        emitLn "rt.dec(_res);"
        emitLn s!"rt.onceEnd(&{stateFlag}, true);"
        emitLn "return true;"
      emitLn "}"
      emitLn "// Lazy fallback if accessed before `initModule()`; panics on error since no status channel exists."
      emitLn s!"fn get_{zigName}() {retStr} \{"
      withIndent do
        emitLn s!"if (!rt.onceIsDone(&{stateFlag})) \{"
        withIndent do
          emitLn s!"if (!tryInit_{zigName}()) rt.panicInternal(\"initializer failed for {name}\");"
        emitLn "}"
        emitLn s!"return g_{zigName};"
      emitLn "}"
    else
      emitLn s!"fn init_{zigName}() {retStr} \{"
      withIndent (emitFunctionBodyWithScan name ps retTy body false)
      emitLn "}"
      emitLn s!"fn get_{zigName}() {retStr} \{"
      withIndent do
        emitLn s!"if (rt.onceIsDone(&{stateFlag})) return g_{zigName};"
        emitLn s!"switch (rt.onceBegin(&{stateFlag})) \{"
        withIndent do
          emitLn s!".done => return g_{zigName},"
          emitLn s!".failed => rt.panicInternal(\"constant initialization failed for {name}\"),"
          emitLn ".run => {},"
        emitLn "}"
        emitLn "ensureResetRegistered();"
        emitLn s!"g_{zigName} = init_{zigName}();"
        if retTy.isObj then
          emitLn s!"rt.markPersistent(g_{zigName});"
        emitLn s!"rt.onceEnd(&{stateFlag}, true);"
        emitLn s!"return g_{zigName};"
      emitLn "}"
    emitBlank
  else
    let nvPs := nonVoidParams ps
    let isBoxedArray := nvPs.size > closureMaxArgs && isBoxedDeclName name
    let sigParams :=
      if isBoxedArray then
        "_args: [*]rt.Obj"
      else
        let pStrs := nvPs.map fun p => s!"{paramWireName p.x}: {irTypeToZig p.ty}"
        String.intercalate ", " pStrs.toList
    emitLn s!"pub fn {zigName}({sigParams}) {retStr} \{"
    withIndent (emitFunctionBodyWithScan name ps retTy body isBoxedArray)
    emitLn "}"
    emitBlank

private def emitPapExternWrappers : EmitM Unit := do
  let ctx ← read
  let papSet := (← get).papExterns
  for fn in papSet do
    let some d := ctx.prog.allDecls.get? fn | continue
    let ps := d.params
    let retTy := d.resultType
    let nvPs := nonVoidParams ps
    let zigName := mangleFnName fn
    let pStrs := nvPs.map fun p => s!"{paramWireName p.x}: {irTypeToZig p.ty}"
    let sigParams := String.intercalate ", " pStrs.toList
    emitLn s!"fn {zigName}({sigParams}) {irTypeToZig retTy} \{"
    withIndent do
      for p in nvPs do
        emitLn s!"_ = &{paramWireName p.x};"
      match getExternEntry ctx.env ctx.prog fn with
      | some (.standard _ cName) =>
        let callArgs := nvPs.filter (!·.ty.isErased) |>.map fun p => paramWireName p.x
        let ownedObjs := nvPs.filter (fun p => !p.ty.isErased && p.ty.isObj && !p.borrow) |>.map fun p => paramWireName p.x
        let callExpr ← emitExternCallExpr fn cName retTy callArgs ownedObjs
        emitLn s!"return {callExpr};"
      | some (.inline _ pat) =>
        let callArgs := nvPs.map fun p => paramWireName p.x
        emitLn s!"return {expandTemplate pat callArgs};"
      | _ =>
        emitLn s!"rt.panicInternal(\"missing extern wrapper for {fn}\");"
    emitLn "}"
    emitBlank

private def cAbiType : IRType → String
  | .float => "f64"
  | .float32 => "f32"
  | .uint8 => "u8"
  | .uint16 => "u16"
  | .uint32 => "u32"
  | .uint64 => "u64"
  | .usize => "usize"
  | _ => "usize"

private def emitCAbiExports (roots : Array Name) : EmitM (Array (Name × String)) := do
  let ctx ← read
  let mut exported : Array (Name × String) := #[]
  for name in roots do
    if let some (.str .anonymous expName) := getExportNameFor? ctx.env name then
      if let some d := ctx.prog.allDecls.get? name then
        exported := exported.push (name, expName)
        let nvPs := nonVoidParams d.params
        let pStrs := nvPs.map fun p => s!"{paramWireName p.x}: {cAbiType p.ty}"
        let sigParams := String.intercalate ", " pStrs.toList
        let retTy := d.resultType
        emitLn s!"pub export fn {expName}({sigParams}) callconv(.c) {cAbiType retTy} \{"
        withIndent do
          emitLn "rt.enterCall();"
          emitLn "defer rt.leaveCall();"
          let callArgs := nvPs.map fun p =>
            if p.ty.isObj then s!"@as(rt.Obj, @enumFromInt({paramWireName p.x}))"
            else paramWireName p.x
          let callExpr :=
            if d.params.isEmpty then s!"get_{mangleFnName name}()"
            else s!"{mangleFnName name}({String.intercalate ", " callArgs.toList})"
          if retTy.isObj then
            emitLn s!"return @intFromEnum({callExpr});"
          else
            emitLn s!"return {callExpr};"
        emitLn "}"
        emitBlank
  return exported

private def emitBigNatLitHelpers : EmitM Unit := do
  let lits := (← get).bigNatLits.toArray.qsort (· < ·)
  for decStr in lits do
    let gName := s!"g_lit_nat_{decStr}"
    let stateFlag := s!"{gName}_state"
    modify fun st => { st with globalDoneFlags := st.globalDoneFlags.push stateFlag }
    emitLn s!"var {gName}: rt.Obj = undefined;"
    emitLn s!"var {stateFlag}: u8 = 0;"
    emitLn s!"fn get_lit_nat_{decStr}() rt.Obj \{"
    withIndent do
      emitLn s!"if (rt.onceIsDone(&{stateFlag})) return {gName};"
      emitLn s!"switch (rt.onceBegin(&{stateFlag})) \{"
      withIndent do
        emitLn s!".done => return {gName},"
        emitLn ".failed => rt.panicInternal(\"big nat literal initialization failed\"),"
        emitLn ".run => {},"
      emitLn "}"
      emitLn "ensureResetRegistered();"
      emitLn s!"{gName} = rt.cstrToNat(\"{decStr}\");"
      emitLn s!"rt.markPersistent({gName});"
      emitLn s!"rt.onceEnd(&{stateFlag}, true);"
      emitLn s!"return {gName};"
    emitLn "}"
    emitBlank

private def emitGlobalResetHelper : EmitM Unit := do
  let flags := (← get).globalDoneFlags
  emitLn "var g_reset_state: u8 = 0;"
  emitLn "fn ensureResetRegistered() void {"
  withIndent do
    emitLn "if (rt.onceIsDone(&g_reset_state)) return;"
    emitLn "switch (rt.onceBegin(&g_reset_state)) {"
    withIndent do
      emitLn ".done, .failed => return,"
      emitLn ".run => {},"
    emitLn "}"
    emitLn "rt.registerResetCallback(&resetGlobals);"
    emitLn "rt.onceEnd(&g_reset_state, true);"
  emitLn "}"
  emitBlank
  emitLn "pub fn resetGlobals() void {"
  withIndent do
    emitLn "g_reset_state = 0;"
    for flag in flags do
      emitLn s!"{flag} = 0;"
  emitLn "}"
  emitBlank

private def emitShowUncaughtExceptionHelper : EmitM Unit := do
  let ctx ← read
  emitLn "fn showUncaughtException(res: rt.Obj) void {"
  withIndent do
    match ctx.cfg.ioErrorToStringFn? with
    | some errToStr =>
      if ctx.prog.allDecls.contains errToStr then
        emitLn "if (!rt.ioResultIsError(res)) return;"
        emitLn "const err = rt.ioResultGetError(res);"
        emitLn "rt.inc(err);"
        emitLn s!"const msg = {mangleFnName errToStr}(err);"
        emitLn "rt.object.writeStderr(\"uncaught exception: \");"
        emitLn "rt.object.writeStderr(rt.stringBytes(msg));"
        emitLn "rt.object.writeStderr(\"\\n\");"
        emitLn "rt.dec(msg);"
      else
        emitLn "rt.ioResultShowError(res);"
    | none =>
      emitLn "rt.ioResultShowError(res);"
  emitLn "}"
  emitBlank

private def emitInitModuleHelper : EmitM Unit := do
  let ctx ← read
  modify fun st => {
    st with globalDoneFlags := st.globalDoneFlags.push "g_module_init_state"
  }
  emitLn "var g_module_init_state: u8 = 0;"
  emitLn "pub fn initModule() bool {"
  withIndent do
    emitLn "const _guard = rt.CallGuard.enter();"
    emitLn "defer _guard.leave();"
    emitLn "if (rt.onceIsDone(&g_module_init_state)) return true;"
    emitLn "switch (rt.onceBegin(&g_module_init_state)) {"
    withIndent do
      emitLn ".done => return true,"
      emitLn ".failed => return false,"
      emitLn ".run => {},"
    emitLn "}"
    emitLn "ensureResetRegistered();"
    for d in ctx.prog.fdecls do
      if let .fdecl name ps _ _ _ := d then
        if ps.isEmpty then
          if (getBuiltinInitFnNameFor? ctx.env name <|> getInitFnNameFor? ctx.env name).isSome then
            emitLn s!"if (!tryInit_{mangleFnName name}()) \{ rt.onceEnd(&g_module_init_state, false); return false; }"
        else if isIOUnitInitFn ctx.env name || isIOUnitBuiltinInitFn ctx.env name then
          emitLn "{"
          withIndent do
            emitLn s!"const _res = {mangleFnName name}();"
            emitLn "if (!rt.ioResultIsOk(_res)) {"
            withIndent do
              emitLn "showUncaughtException(_res);"
              emitLn "rt.dec(_res);"
              emitLn "rt.onceEnd(&g_module_init_state, false);"
              emitLn "return false;"
            emitLn "}"
            emitLn "rt.dec(_res);"
          emitLn "}"
    emitLn "rt.onceEnd(&g_module_init_state, true);"
    emitLn "return true;"
  emitLn "}"
  emitBlank

private def emitCAbiSupportExports : EmitM Unit := do
  let ctx ← read
  let pfx := ctx.cfg.exportPrefix
  emitLn "// C ABI lifecycle & object helpers (process-shared Tier-1 runtime, lock-free fast path)."
  emitLn "// Concurrency rule: multiple threads may call exported functions concurrently without external locks;"
  emitLn "// module constants and `initialize` state are shared once per process (zero per-thread duplication)."
  emitLn "// Do NOT pass non-persistent Lean `Obj` handles across threads; pass scalars, bytes, or JSON across threads."
  emitLn s!"// Ownership rule: object handles (`usize`) returned from exported Lean functions"
  emitLn s!"// are owned by the caller and must be released on the same thread via `{pfx}lean_rt_dec`."
  emitLn s!"// Call `{pfx}lean_rt_finalize()` once at process shutdown after all worker threads have stopped;"
  emitLn "// all handles become invalid after finalize."
  emitLn s!"// `{pfx}lean_rt_initialize()` is thread-safe and idempotent; returns 0 on success, 1 on IO.Error."
  emitLn s!"pub export fn {pfx}lean_rt_initialize() callconv(.c) u8 \{"
  withIndent do
    emitLn "return if (initModule()) 0 else 1;"
  emitLn "}"
  emitBlank
  emitLn s!"pub export fn {pfx}lean_rt_finalize() callconv(.c) void \{"
  withIndent do
    emitLn "rt.deinit();"
  emitLn "}"
  emitBlank
  if ctx.cfg.emitRuntimeExports then
    emitLn s!"pub export fn {pfx}lean_rt_alloc_bytes(len: usize) callconv(.c) ?[*]u8 \{"
    withIndent do
      emitLn "return rt.allocBytes(len);"
    emitLn "}"
    emitBlank
    emitLn s!"pub export fn {pfx}lean_rt_free_bytes(ptr: ?[*]u8, len: usize) callconv(.c) void \{"
    withIndent do
      emitLn "rt.freeBytes(ptr, len);"
    emitLn "}"
    emitBlank
    emitLn s!"pub export fn {pfx}lean_rt_mk_string(ptr: ?[*]const u8, len: usize) callconv(.c) usize \{"
    withIndent do
      emitLn "if (len == 0) return @intFromEnum(rt.mkStringUnchecked(\"\", 0));"
      emitLn "const p = ptr orelse return @intFromEnum(rt.mkStringUnchecked(\"\", 0));"
      emitLn "return @intFromEnum(rt.mkStringFromBytes(p[0..len]));"
    emitLn "}"
    emitBlank
    emitLn s!"pub export fn {pfx}lean_rt_string_ptr(o: usize) callconv(.c) [*]const u8 \{"
    withIndent do
      emitLn "return rt.stringBytes(@enumFromInt(o)).ptr;"
    emitLn "}"
    emitBlank
    emitLn s!"pub export fn {pfx}lean_rt_string_len(o: usize) callconv(.c) usize \{"
    withIndent do
      emitLn "return rt.stringBytes(@enumFromInt(o)).len;"
    emitLn "}"
    emitBlank
    emitLn s!"pub export fn {pfx}lean_rt_inc(o: usize) callconv(.c) void \{"
    withIndent do
      emitLn "rt.inc(@enumFromInt(o));"
    emitLn "}"
    emitBlank
    emitLn s!"pub export fn {pfx}lean_rt_dec(o: usize) callconv(.c) void \{"
    withIndent do
      emitLn "rt.dec(@enumFromInt(o));"
    emitLn "}"
    emitBlank

private def emitMainRunner (mainDecl : IR.Decl) : EmitM (Bool × Bool) := do
  let ctx ← read
  let ps := mainDecl.params
  let nvPs := nonVoidParams ps
  let takesArgs := !nvPs.isEmpty
  let returnsUInt32 :=
    match ctx.env.find? `main with
    | some info =>
      let retTy := info.type.getForallBody
      match retTy with
      | .app _ arg => arg.isConstOf ``UInt32
      | _ => false
    | none => false

  emitLn "pub fn leanMainWithArgs(args: rt.Obj) u8 {"
  withIndent do
    emitLn "rt.enterCall();"
    emitLn "defer rt.leaveCall();"
    emitLn "if (!initModule()) {"
    withIndent do
      emitLn "rt.dec(args);"
      emitLn "return 1;"
    emitLn "}"
    if takesArgs then
      emitLn s!"const _res = {mangleFnName `main}(args);"
    else
      emitLn "rt.dec(args);"
      emitLn s!"const _res = {mangleFnName `main}();"
    emitLn "if (rt.ioResultIsOk(_res)) {"
    withIndent do
      if returnsUInt32 then
        emitLn "const _code: u32 = rt.unboxUint32(rt.ioResultGetValue(_res));"
        emitLn "rt.dec(_res);"
        emitLn "return @truncate(_code);"
      else
        emitLn "rt.dec(_res);"
        emitLn "return 0;"
    emitLn "} else {"
    withIndent do
      emitLn "showUncaughtException(_res);"
      emitLn "rt.dec(_res);"
      emitLn "return 1;"
    emitLn "}"
  emitLn "}"
  emitBlank
  emitLn "pub fn leanMain() u8 {"
  withIndent do
    emitLn "return leanMainWithArgs(rt.box(0));"
  emitLn "}"
  emitBlank
  emitLn "fn leanWasmMainEntry() callconv(.c) u8 {"
  withIndent do
    emitLn "return leanMain();"
  emitLn "}"
  emitBlank
  emitLn "// Capture pointers remain valid only until subsequent output writes, `lean_rt_capture_stop`, or `lean_rt_finalize`."
  emitLn "// Read captured stdout/stderr bytes before calling `lean_rt_capture_stop`."
  emitLn "fn leanWasmCaptureStart() callconv(.c) void { rt.captureStart(); }"
  emitLn "fn leanWasmCaptureStop() callconv(.c) void { rt.captureStop(); }"
  emitLn "fn leanWasmStdoutPtr() callconv(.c) [*]const u8 { return rt.capturedStdout().ptr; }"
  emitLn "fn leanWasmStdoutLen() callconv(.c) usize { return rt.capturedStdout().len; }"
  emitLn "fn leanWasmStderrPtr() callconv(.c) [*]const u8 { return rt.capturedStderr().ptr; }"
  emitLn "fn leanWasmStderrLen() callconv(.c) usize { return rt.capturedStderr().len; }"
  emitBlank
  emitLn "comptime {"
  withIndent do
    emitLn "if (builtin.target.cpu.arch == .wasm32) {"
    withIndent do
      emitLn "@export(&leanWasmMainEntry, .{ .name = \"lean_wasm_main\" });"
      emitLn "@export(&leanWasmCaptureStart, .{ .name = \"lean_rt_capture_start\" });"
      emitLn "@export(&leanWasmCaptureStop, .{ .name = \"lean_rt_capture_stop\" });"
      emitLn "@export(&leanWasmStdoutPtr, .{ .name = \"lean_rt_stdout_ptr\" });"
      emitLn "@export(&leanWasmStdoutLen, .{ .name = \"lean_rt_stdout_len\" });"
      emitLn "@export(&leanWasmStderrPtr, .{ .name = \"lean_rt_stderr_ptr\" });"
      emitLn "@export(&leanWasmStderrLen, .{ .name = \"lean_rt_stderr_len\" });"
    emitLn "}"
  emitLn "}"
  emitBlank
  return (takesArgs, returnsUInt32)

/-- Emit a complete, self-contained Zig 0.17.0 module for all collected Lean IR declarations. -/
def emitZigModule (env : Environment) (prog : CollectedProgram) (roots : Array Name)
    (cfg : EmitConfig := {}) : EmitResult :=
  let action : EmitM (Array (Name × String) × Bool × Bool × Bool) := do
    emitLn "// Auto-generated by lean2zig from Lean 4.35.0 IR"
    emitLn "// Concurrency model: process-shared constants/init (lock-free acquire fast path, zero TLS) + thread-local non-atomic RC."
    emitLn "const builtin = @import(\"builtin\");"
    emitLn "const rt = @import(\"lean_rt\");"
    emitLn "// Safety-panic handler when this file is the root module (library / wasm builds). Needed on"
    emitLn "// iOS-family targets (Zig 0.17 default handler does not compile there); identical to the default"
    emitLn "// elsewhere. Ignored when this module is imported by another root (that root should do the same)."
    emitLn "pub const panic = rt.panic;"
    emitBlank
    for d in prog.fdecls do
      emitFDecl d
    emitPapExternWrappers
    emitBigNatLitHelpers
    emitShowUncaughtExceptionHelper
    emitInitModuleHelper
    emitGlobalResetHelper
    let exported ← emitCAbiExports roots
    let mut hasMain := false
    let mut mainTakesArgs := false
    let mut mainReturnsUInt32 := false
    if cfg.emitMainWrapper then
      if let some mainDecl := prog.allDecls.get? `main then
        hasMain := true
        let (ta, ru) ← emitMainRunner mainDecl
        mainTakesArgs := ta
        mainReturnsUInt32 := ru
    if !exported.isEmpty || !hasMain then
      emitCAbiSupportExports
    return (exported, hasMain, mainTakesArgs, mainReturnsUInt32)
  let ((exported, hasMain, mainTakesArgs, mainReturnsUInt32), st) :=
    (action.run { env, prog, cfg }).run {}
  let unmappedArr := st.unmapped.fold (init := #[]) fun acc cName declName => acc.push (declName, cName)
  {
    zigCode := st.buf
    unmappedExterns := unmappedArr
    exportedSymbols := exported
    hasMain
    mainTakesArgs
    mainReturnsUInt32
  }

end Lean2Zig
