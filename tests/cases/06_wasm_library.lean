-- Test 06: Standalone library with C ABI exports for wasm32-freestanding and native staticlib

set_option linter.unusedVariables false in
@[export lean_wasm_fib]
def wasmFib (n : UInt32) : UInt32 :=
  let rec go (k a b : UInt32) : UInt32 :=
    if h : k = 0 then a
    else go (k - 1) b (a + b)
  termination_by k.toNat
  decreasing_by
    have hk : k.toNat ≠ 0 := by
      intro h0
      exact h (UInt32.eq_of_toBitVec_eq (BitVec.eq_of_toNat_eq h0))
    have hlt : (k - 1).toNat = k.toNat - 1 := by
      rw [UInt32.toNat_sub_of_le]
      · simp
      · exact Nat.one_le_iff_ne_zero.mpr hk
    omega
  go n 0 1

@[export lean_wasm_gcd]
def wasmGcd (a b : UInt64) : UInt64 :=
  (Nat.gcd a.toNat b.toNat).toUInt64

@[export lean_wasm_peirce_valid]
def wasmPeirceValid : UInt8 :=
  -- Check Peirce's Law over all 4 Boolean assignments (0..3)
  let ok := [0, 1, 2, 3].all fun m =>
    let p := (m &&& 1) == 1
    let q := ((m >>> 1) &&& 1) == 1
    let imp (x y : Bool) := !x || y
    imp (imp (imp p q) p) p
  if ok then 1 else 0
