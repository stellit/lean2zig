-- Test 12: Failing `initialize` block must print `uncaught exception: init boom` and exit 1 without panicking

initialize gCfg : IO.Ref Nat ← IO.mkRef 7

initialize do
  if (← gCfg.get) == 7 then
    throw (IO.userError "init boom")

def main : IO Unit :=
  IO.println "main should not run"
