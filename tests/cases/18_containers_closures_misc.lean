-- Test 18: ByteArray, FloatArray, Array swap/mkArray, Arity 5..17 Closures (PAP & over-app),
-- String UTF-8 validation/fromUTF8, Nat/Int extras, Task/Thunk.pure, ST.Ref.ptrEq, Name.hash,
-- stderr (`IO.eprintln`), and `dbg_trace`.

@[noinline] def sum5 (a1 a2 a3 a4 a5 : Nat) : Nat :=
  a1 + a2*2 + a3*3 + a4*4 + a5*5

@[noinline] def sum7 (a1 a2 a3 a4 a5 a6 a7 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7

@[noinline] def sum8 (a1 a2 a3 a4 a5 a6 a7 a8 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8

@[noinline] def sum9 (a1 a2 a3 a4 a5 a6 a7 a8 a9 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9

@[noinline] def sum10 (a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10

@[noinline] def sum11 (a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 a11 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10 + a11

@[noinline] def sum12 (a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 a11 a12 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10 + a11 + a12

@[noinline] def sum13 (a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 a11 a12 a13 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10 + a11 + a12 + a13

@[noinline] def sum14 (a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 a11 a12 a13 a14 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10 + a11 + a12 + a13 + a14

@[noinline] def sum15 (a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 a11 a12 a13 a14 a15 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10 + a11 + a12 + a13 + a14 + a15

@[noinline] def sum16 (a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 a11 a12 a13 a14 a15 a16 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10 + a11 + a12 + a13 + a14 + a15 + a16

@[noinline] def sum17 (a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 a11 a12 a13 a14 a15 a16 a17 : Nat) : Nat :=
  a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10 + a11 + a12 + a13 + a14 + a15 + a16 + a17

@[noinline] def call5 (f : Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5
@[noinline] def call7 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5 6 7
@[noinline] def call8 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5 6 7 8
@[noinline] def call9 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5 6 7 8 9
@[noinline] def call10 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5 6 7 8 9 10
@[noinline] def call11 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5 6 7 8 9 10 11
@[noinline] def call12 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5 6 7 8 9 10 11 12
@[noinline] def call13 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5 6 7 8 9 10 11 12 13
@[noinline] def call14 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5 6 7 8 9 10 11 12 13 14
@[noinline] def call15 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15
@[noinline] def call16 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat := f 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16
@[noinline] def call17 (f : Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat → Nat) : Nat :=
  f 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17

@[noinline] def testArrays : String :=
  let a0 := Array.replicate 5 7
  let a1 := a0.set! 1 20 |>.set! 3 40
  let a2 := a1.swapIfInBounds 1 3
  let a3 := a2.swap 0 4 (by simp [a2, a1, a0]) (by simp [a2, a1, a0])
  let a4 := a3.set 2 99 (by simp [a3, a2, a1, a0])
  let a5 := a4.pop
  let ba0 := ByteArray.emptyWithCapacity 4
  let ba1 := ba0.push 65 |>.push 66 |>.push 67 |>.push 68
  let ba2 := ba1.set! 1 90
  let ba3 := ByteArray.copySlice ba1 1 ba2 2 2
  let ba4 := ByteArray.copySlice ba3 0 ba3 1 2 -- aliased self-copy
  let baEq := (ba1 == ba1, ba1 == ba2)
  let baData := ba2.data.toList
  let baHashOk := hash ba1 == hash (ByteArray.mk #[65, 66, 67, 68])
  let fa0 := FloatArray.emptyWithCapacity 4
  let fa1 := fa0.push 1.5 |>.push 2.5 |>.push 3.5
  let fa2 := fa1.set! 1 9.5
  let fa3 := FloatArray.mk #[4.0, 5.0]
  let faData := fa2.data.toList
  s!"arr={a1.toList},{a2.toList},{a5.toList}|ba={ba1.size},{ba1.get! 2},{ba2.data.toList},{ba3.data.toList},{ba4.data.toList},{baEq},{baData},{baHashOk}|fa={fa1.size},{fa1.get! 1},{fa2.get! 1},{fa3.get! 0},{faData}"

@[noinline] def testStringNatInt (n : Nat) (k : Int) : String :=
  let validBa := "hello".toUTF8
  let invalidBa := ByteArray.mk #[0xFF, 0xFE]
  let v1 := ByteArray.validateUTF8 validBa
  let v2 := ByteArray.validateUTF8 invalidBa
  let sBack := String.fromUTF8! validBa
  let chDef := (default : Char).toNat
  let natOps := s!"{Nat.pred n},{Nat.xor n 0xF0F0},{Nat.divExact 100 5 (by decide)}"
  let intOps := s!"{k.toNat},{(-k).toNat},{Int.tdiv (-17) 5},{Int.tmod (-17) 5}"
  s!"str={v1},{v2},{sBack},{chDef}|nat={natOps}|int={intOps}"

@[noinline] def testThunkTaskRef : String :=
  let th := Thunk.pure 42
  let t1 := Task.pure 10
  let t2 := Task.spawn fun _ => 20
  let t3 := t1.map (· + 5)
  let t4 := t2.bind fun v => Task.pure (v * 3)
  let refRes : Bool × Bool := runST fun σ => do
    let r1 : ST.Ref σ Nat ← ST.mkRef (m := ST σ) (1 : Nat)
    let r2 : ST.Ref σ Nat ← ST.mkRef (m := ST σ) (1 : Nat)
    let eqSelf ← ST.Ref.ptrEq (m := ST σ) r1 r1
    let eqOther ← ST.Ref.ptrEq (m := ST σ) r1 r2
    pure (eqSelf, eqOther)
  s!"th={th.get}|tasks={t1.get},{t2.get},{t3.get},{t4.get}|refEq={refRes}"

@[noinline] def testNamesAndMeta : String :=
  let n1 := Lean.Name.mkStr (Lean.Name.mkNum (Lean.Name.mkSimple "Root") 7) "leaf"
  let n2 := Lean.Name.mkStr (Lean.Name.mkNum (Lean.Name.mkSimple "Root") 7) "leaf"
  let n3 := Lean.Name.mkStr (Lean.Name.mkSimple "Root") "other"
  let nh := (hash n1 == hash n2, n1 == n2, n1 == n3)
  s!"names={nh}"

def main : IO Unit := do
  IO.println s!"c={call5 sum5},{call7 sum7},{call8 sum8},{call9 sum9},{call10 sum10},{call11 sum11},{call12 sum12},{call13 sum13},{call14 sum14},{call15 sum15},{call16 sum16},{call17 sum17}"
  -- Multi-stage PAP + over-application on arity 17
  let p1 := sum17 1 2 3 4 5
  let p2 := p1 6 7 8 9 10 11
  let p3 := p2 12 13 14 15 16 17
  IO.println s!"pap17={p3}"
  IO.println testArrays
  IO.println (testStringNatInt 12345 77)
  IO.println testThunkTaskRef
  IO.println testNamesAndMeta
  let traced := dbg_trace "dbg_trace_check_ok"; (100 + 23 : Nat)
  IO.println s!"traced={traced}"
  IO.eprintln "stderr_check_ok"
