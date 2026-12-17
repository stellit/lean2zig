-- Test 09: Uncaught IO.Error formatting parity (`uncaught exception: <IO.Error.toString>`)

def main : IO Unit := do
  IO.println "before exception"
  let caught ←
    try
      throw (IO.userError "caught user error")
      pure "unreachable"
    catch e =>
      pure s!"caught={e}"
  IO.println caught
  throw (IO.Error.noFileOrDirectory "missing.txt" 2 "no such file or directory")
