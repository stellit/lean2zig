-- Test 04: UTF-8 String COW, Array COW, ByteArray, Thunk, and pure runST (ST.Ref)

def sumArrayWithST (xs : Array Nat) : Nat :=
  runST fun σ => do
    let acc ← ST.mkRef (σ := σ) (0 : Nat)
    for x in xs do
      let cur ← acc.get
      acc.set (cur + x * 2)
    acc.get

def main : IO Unit := do
  -- UTF-8 String & COW sharing
  let s1 := "你好, Lean4"
  let s2 := s1 ++ " -> Zig!"
  let s3 := s1.push '!'
  IO.println s!"s1={s1} len={s1.length} bytes={s1.utf8ByteSize}"
  IO.println s!"s2={s2}"
  IO.println s!"s3={s3}"
  IO.println s!"chars={s1.toList.length}"
  IO.println s!"eq={s1 == "你好, Lean4"} lt={decide ("abc" < "abd")}"

  -- Array COW: mutate shared array without corrupting original
  let a0 : Array Nat := #[10, 20, 30, 40]
  let a1 := a0.set! 1 999
  let a2 := a0.push 50
  let a3 := a2.pop
  IO.println s!"a0={a0}"
  IO.println s!"a1={a1}"
  IO.println s!"a2={a2}"
  IO.println s!"a3={a3}"

  -- ByteArray
  let ba := s1.toUTF8
  let ba2 := ba.push 33
  IO.println s!"ba.size={ba.size} ba2.size={ba2.size} last={ba2.get! (ba2.size - 1)}"

  -- Thunk
  let th := Thunk.mk fun _ => (List.range 100).foldl (· + ·) 0
  IO.println s!"thunk={th.get},{th.get}"

  -- Pure stateful ST.Ref
  IO.println s!"st_sum={sumArrayWithST #[1, 2, 3, 4, 5, 10]}"
