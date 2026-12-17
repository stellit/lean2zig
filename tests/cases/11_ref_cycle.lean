-- Test 11: Reference cycle via IO.Ref (valid Lean program; must exit 0 even in Debug builds)

def main : IO Unit := do
  let r ← IO.mkRef (none : Option (IO Unit))
  r.set (some (r.set none))
  IO.println "made a reference cycle"
