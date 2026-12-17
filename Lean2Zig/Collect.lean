import Lean
import Lean2Zig.ExternMap

namespace Lean2Zig

open Lean

/-- Indexed view of all `Lean.IR.Decl` declarations across local and imported `.ir` modules. -/
structure IRIndex where
  decls : Std.HashMap Name IR.Decl
  exportMap : Std.HashMap String Name
  localNames : Array Name

private def isBetterDecl (candidate existing : IR.Decl) : Bool :=
  match existing, candidate with
  | .extern _ _ _ ext, .fdecl .. =>
    -- Prefer a real body over an opaque stub.
    ext.entries.all fun e => match e with | .opaque => true | _ => false
  | _, _ => false

/-- Build a complete index of all IR declarations from local state and every imported module's `.ir`. -/
def buildIRIndex (env : Environment) : IRIndex := Id.run do
  let mut decls : Std.HashMap Name IR.Decl := {}
  let mut exportMap : Std.HashMap String Name := {}
  let recordExport := fun (em : Std.HashMap String Name) (n : Name) =>
    match getExportNameFor? env n with
    | some (.str .anonymous sym) => em.insert sym n
    | _ => em

  let numMods := env.header.moduleNames.size
  for modIdx in [:numMods] do
    -- First read full `.ir` entries (`getModuleIREntries`), then fallback to `.olean` entries.
    let irEntries := IR.declMapExt.getModuleIREntries env modIdx
    for d in irEntries do
      exportMap := recordExport exportMap d.name
      match decls.get? d.name with
      | none => decls := decls.insert d.name d
      | some old =>
        if isBetterDecl d old then
          decls := decls.insert d.name d
    let modEntries := IR.declMapExt.getModuleEntries env modIdx
    for d in modEntries do
      exportMap := recordExport exportMap d.name
      match decls.get? d.name with
      | none => decls := decls.insert d.name d
      | some old =>
        if isBetterDecl d old then
          decls := decls.insert d.name d

  -- Local declarations from the freshly elaborated user module override imported stubs.
  let mut localNames : Array Name := #[]
  let localList := IR.declMapExt.getEntries env
  for d in localList.reverse do
    exportMap := recordExport exportMap d.name
    decls := decls.insert d.name d
    localNames := localNames.push d.name

  return { decls, exportMap, localNames }

structure CollectedProgram where
  /-- Reachable Lean `.fdecl` bodies in topological order (callees before callers where acyclic). -/
  fdecls : Array IR.Decl
  /-- Reachable `.extern` declarations. -/
  externs : Array IR.Decl
  /-- `@[extern "sym"]` declarations resolved to pure Lean `@[export "sym"]` implementations. -/
  resolvedExterns : Std.HashMap Name Name
  /-- Missing declarations referenced by IR but absent from the IR index. -/
  missing : Array Name
  /-- Lookup map for quick signature queries during Zig code emission. -/
  allDecls : Std.HashMap Name IR.Decl

private structure CollectState where
  visited : NameSet := {}
  fdecls : Array IR.Decl := #[]
  externs : Array IR.Decl := #[]
  resolvedExterns : Std.HashMap Name Name := {}
  missing : Array Name := #[]
  allDecls : Std.HashMap Name IR.Decl := {}

private partial def collectExprRefs (e : IR.Expr) (acc : Array Name) : Array Name :=
  match e with
  | .fap c _ | .pap c _ => acc.push c
  | _ => acc

private partial def collectBodyRefs (b : IR.FnBody) (acc : Array Name) : Array Name :=
  match b with
  | .vdecl _ _ e rest => collectBodyRefs rest (collectExprRefs e acc)
  | .jdecl _ _ v rest => collectBodyRefs rest (collectBodyRefs v acc)
  | .set _ _ _ rest | .uset _ _ _ rest | .sset _ _ _ _ _ rest | .setTag _ _ rest
  | .inc _ _ _ _ rest | .dec _ _ _ _ rest | .del _ rest => collectBodyRefs rest acc
  | .case _ _ _ alts => alts.foldl (fun a alt => collectBodyRefs alt.body a) acc
  | .ret _ | .jmp _ _ | .unreachable => acc

/--
Transitively collect all IR declarations reachable from `roots` across both user code
and imported `Init` / `Std` modules.
-/
private partial def collectVisit (env : Environment) (idx : IRIndex) (name : Name) :
    StateM CollectState Unit := do
  if (← get).visited.contains name then return
  modify fun s => { s with visited := s.visited.insert name }
  match idx.decls.get? name with
  | none =>
    modify fun s => { s with missing := s.missing.push name }
  | some d =>
    modify fun s => { s with allDecls := s.allDecls.insert name d }
    -- Check if this declaration has an explicit `@[extern ...]` with a concrete entry.
    let concreteExtern? : Option ExternEntry :=
      match getExternAttrData? env name with
      | some extData =>
        match getExternEntryFor extData `c with
        | some e@(.standard _ _) => some e
        | some e@(.inline _ _) => some e
        | _ => none
      | none => none
    if let some extEntry := concreteExtern? then
      -- If not mapped to a Zig runtime primitive, check if it resolves to a pure Lean `@[export]`!
      match extEntry with
      | .standard _ sym =>
        if (lookupExtern sym).isNone then
          if let some implName := idx.exportMap.get? sym then
            if implName != name then
              modify fun s => { s with resolvedExterns := s.resolvedExterns.insert name implName }
              collectVisit env idx implName
              return
      | _ => pure ()
      modify fun s => { s with externs := s.externs.push d }
      return
    match d with
    | .extern _ _ _ extData =>
      if let some (.standard _ sym) := getExternEntryFor extData `c then
        if (lookupExtern sym).isNone then
          if let some implName := idx.exportMap.get? sym then
            if implName != name then
              modify fun s => { s with resolvedExterns := s.resolvedExterns.insert name implName }
              collectVisit env idx implName
              return
      modify fun s => { s with externs := s.externs.push d }
    | .fdecl _ _ _ body _ =>
      let mut refs := collectBodyRefs body #[]
      if let some initFn := getBuiltinInitFnNameFor? env name <|> getInitFnNameFor? env name then
        refs := refs.push initFn
      for r in refs do
        collectVisit env idx r
      modify fun s => { s with fdecls := s.fdecls.push d }

def collectReachable (env : Environment) (idx : IRIndex) (roots : Array Name) : CollectedProgram :=
  let (_, st) := (roots.forM (collectVisit env idx)).run {}
  {
    fdecls := st.fdecls
    externs := st.externs
    resolvedExterns := st.resolvedExterns
    missing := st.missing
    allDecls := st.allDecls
  }

end Lean2Zig
