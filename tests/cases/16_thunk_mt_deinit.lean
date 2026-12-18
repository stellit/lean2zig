-- Test 16: Regression for O1 (persistent Thunk & global constants referencing MT objects from shared IO.Ref)
-- Must evaluate cleanly, survive repeated caller `dec` on persistent globals, and exit `rt.deinit()` with zero leaks & zero double-frees.

initialize gCfg : IO.Ref (Array Nat) ← IO.mkRef #[1, 2, 3]

@[noinline] def pick (a : Array Nat) : Array Nat :=
  if a.size > 100 then #[] else a

initialize gT : Thunk (Array Nat) ← do
  let cur ← gCfg.get
  gCfg.set (cur.push 9)
  let a ← gCfg.get
  pure (Thunk.mk fun _ => pick a)

initialize gSaved : Array Nat ← gCfg.get

@[noinline] def getSaved : Array Nat := gSaved

def useT : IO Nat := do
  return gT.get.size

def main : IO Unit := do
  let n ← useT
  let mut total := 0
  for _ in [0:10] do
    total := total + getSaved.size
  -- Replace gCfg again to confirm frozen `a` stays alive while later updates still reclaim cleanly
  gCfg.set #[42]
  let after ← gCfg.get
  IO.println s!"useT={n} saved10={total} after={after.size}"
