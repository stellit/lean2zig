-- Test 14: Formally verified `@[csimp]` replacing natural recursion with a tail-recursive loop
-- Runs 1,000,000 iterations in Debug, 32-bit x86, and wasm32-freestanding without stack growth!

def sumSpec : Nat → Nat
  | 0 => 0
  | n + 1 => (n + 1) + sumSpec n

def sumTRAux : Nat → Nat → Nat
  | 0, acc => acc
  | n + 1, acc => sumTRAux n (acc + (n + 1))

def sumTR (n : Nat) : Nat := sumTRAux n 0

theorem sumTRAux_eq (n acc : Nat) : sumTRAux n acc = acc + sumSpec n := by
  induction n generalizing acc with
  | zero => simp [sumTRAux, sumSpec]
  | succ k ih =>
    simp only [sumTRAux, sumSpec, ih]
    omega

@[csimp]
theorem sumSpec_eq_sumTR : @sumSpec = @sumTR := by
  funext n
  simp [sumTR, sumTRAux_eq]

@[export lean_csimp_sum]
def exportCsimpSum (n : UInt32) : UInt64 :=
  (sumSpec n.toNat).toUInt64

def main : IO Unit := do
  IO.println s!"sumSpec(1000000)={sumSpec 1000000}"
