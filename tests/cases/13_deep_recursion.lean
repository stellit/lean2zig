-- Test 13: Deep non-tail recursion (verifies 100 MiB stack_size parity with `leanc`)

def sumTo : Nat → Nat
  | 0 => 0
  | n + 1 => (n + 1) + sumTo n

def build : Nat → List Nat
  | 0 => []
  | n + 1 => n :: build n

def main (args : List String) : IO UInt32 := do
  let n := (args.headD "1000").toNat!
  IO.println s!"sumTo {n} = {sumTo n}"
  IO.println s!"build len = {(build n).length}"
  return 0
