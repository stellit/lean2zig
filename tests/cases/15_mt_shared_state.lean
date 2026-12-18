-- Test 15: Process-shared concurrency semantics (M1, M2, M4, M7)
-- - Module-level `initialize` runs strictly once per process
-- - Module-level `IO.Ref` is process-shared with atomic `modify` (zero lost updates)
-- - Large closed constant `bigTable` is initialized once per process (zero duplication across short-lived threads)
-- - Concurrent `IO.println` lines stay intact when redirected to a file

initialize gInitRuns : IO.Ref Nat ← IO.mkRef 0
initialize gCounter : IO.Ref Nat ← IO.mkRef 0
initialize gArrCache : IO.Ref (Array Nat) ← IO.mkRef #[]

initialize do
  gInitRuns.modify (· + 1)

def bigTable : Array Nat :=
  Array.ofFn (n := 20000) fun i => i.val * 3 + 1

@[export mt_bump]
def mtBump : IO UInt64 := do
  gCounter.modify (· + 1)
  return (← gCounter.get).toUInt64

@[export mt_get_counter]
def mtGetCounter : IO UInt64 := do
  return (← gCounter.get).toUInt64

@[export mt_get_init_runs]
def mtGetInitRuns : IO UInt32 := do
  return (← gInitRuns.get).toUInt32

@[export mt_arr_push]
def mtArrPush (x : UInt64) : IO UInt64 := do
  gArrCache.modify (·.push x.toNat)
  return (← gArrCache.get).size.toUInt64

@[export mt_arr_size]
def mtArrSize : IO UInt64 := do
  return (← gArrCache.get).size.toUInt64

@[export mt_arr_push_n]
def mtArrPushN (n : UInt32) : IO UInt64 := do
  for i in [0:n.toNat] do
    gArrCache.modify (·.push i)
  return (← gArrCache.get).size.toUInt64

@[export mt_slow_spin]
def mtSlowSpin (n : UInt32) : UInt64 :=
  let rec go (k : Nat) (acc : Nat) : Nat :=
    match k with
    | 0 => acc
    | k' + 1 => go k' ((acc * 3 + 1) % 1000000007)
  (go n.toNat 1).toUInt64

@[export mt_lookup]
def mtLookup (idx : UInt32) : UInt64 :=
  (bigTable.getD (idx.toNat % bigTable.size) 0).toUInt64

@[export mt_println]
def mtPrintln (tid iter : UInt32) : IO UInt8 := do
  IO.println s!"tid={tid} iter={iter}"
  return 0
