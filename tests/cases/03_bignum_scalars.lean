-- Test 03: Arbitrary-precision Nat & Int, bitwise ops, fixed-width scalars, Float

def fact (n : Nat) : Nat :=
  let rec go (k acc : Nat) : Nat :=
    match k with
    | 0 => acc
    | k' + 1 => go k' (acc * k)
  go n 1

def main : IO Unit := do
  let f50 := fact 50
  let p2_100 := 2 ^ 100
  let bigA := 123456789012345678901234567890
  let bigB := 987654321098765432109876543210
  IO.println s!"fact50={f50}"
  IO.println s!"2^100={p2_100}"
  IO.println s!"big_add={bigA + bigB}"
  IO.println s!"big_sub={bigB - bigA}"
  IO.println s!"big_sub_clamp={bigA - bigB}"
  IO.println s!"big_div={bigB / bigA}"
  IO.println s!"big_mod={bigB % bigA}"
  IO.println s!"big_gcd={Nat.gcd bigA bigB}"
  IO.println s!"big_log2={Nat.log2 p2_100}"
  IO.println s!"bitwise={((bigA &&& bigB) ^^^ (bigA >>> 17)) + (1 <<< 70)}"

  -- Signed Int (small & big, truncated vs Euclidean div/mod)
  let neg7 : Int := -7
  let pos3 : Int := 3
  let neg3 : Int := -3
  IO.println s!"int_tdiv={Int.tdiv neg7 pos3},{Int.tdiv neg7 neg3}"
  IO.println s!"int_tmod={Int.tmod neg7 pos3},{Int.tmod neg7 neg3}"
  IO.println s!"int_ediv={neg7 / pos3},{neg7 / neg3}"
  IO.println s!"int_emod={neg7 % pos3},{neg7 % neg3}"
  let bigNeg : Int := -(Int.ofNat bigB)
  let bigPos : Int := Int.ofNat bigA
  IO.println s!"big_int_add={bigNeg + bigPos}"
  IO.println s!"big_int_mul={bigNeg * (-3)}"
  IO.println s!"big_int_abs={bigNeg.natAbs}"

  -- Fixed-width unsigned & signed scalars (including wrapping and div-by-0)
  let u8a : UInt8 := 250
  let u8b : UInt8 := 20
  let u32a : UInt32 := 0xDEADBEEF
  let u64a : UInt64 := 0x123456789ABCDEF0
  let i32a : Int32 := -100
  let i32b : Int32 := 7
  IO.println s!"u8_wrap={u8a + u8b} u8_div0={u8a / 0} u8_mod0={u8a % 0}"
  IO.println s!"u32_ops={(u32a >>> 4) ^^^ 0xFF}"
  IO.println s!"u64_ops={(u64a * 3) + 1}"
  IO.println s!"i32_ops={i32a / i32b},{i32a % i32b},{i32a * (-2)}"

  -- Float arithmetic
  let x : Float := 2.25
  let y : Float := Float.sqrt x
  IO.println s!"float_sqrt={y} float_le={decide (y <= 1.5)} float_add={x + y}"
