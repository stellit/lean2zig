-- Test 17: Exhaustive fixed-width integer, Bool, Float, and Float32 operations & conversions
-- Functions are marked `@[noinline]` to prevent constant folding so every runtime primitive is exercised.

@[noinline] def testBool (t f : Bool) : String :=
  let s1 := s!"or={strictOr t f},{strictOr f f} and={strictAnd t t},{strictAnd t f}"
  let s2 := s!"u={t.toUInt8},{t.toUInt16},{t.toUInt32},{t.toUInt64},{t.toUSize.toNat}"
  let s3 := s!"i={t.toInt8},{t.toInt16},{t.toInt32},{t.toInt64},{t.toISize.toInt}"
  let s4 := s!"f={f.toUInt8},{f.toUInt16},{f.toUInt32},{f.toUInt64},{f.toUSize.toNat},{f.toInt8},{f.toInt16},{f.toInt32},{f.toInt64},{f.toISize.toInt}"
  s!"{s1}|{s2}|{s3}|{s4}"

@[noinline] def testUInt8 (a b z : UInt8) : String :=
  let arith := s!"{a + b},{a - b},{a * b},{a / b},{a / z},{a % b},{a % z},{-a}"
  let bits := s!"{a &&& b},{a ||| b},{a ^^^ b},{a <<< (3 : UInt8)},{a >>> (2 : UInt8)},{~~~a},{a.log2}"
  let cmp := s!"{a == b},{decide (a < b)},{decide (a <= b)},{decide (b <= a)}"
  let casts := s!"{a.toNat},{a.toUInt16},{a.toUInt32},{a.toUInt64},{a.toUSize.toNat},{UInt8.ofNat 300}"
  s!"u8:{arith}|{bits}|{cmp}|{casts}"

@[noinline] def testUInt16 (a b z : UInt16) : String :=
  let arith := s!"{a + b},{a - b},{a * b},{a / b},{a / z},{a % b},{a % z},{-a}"
  let bits := s!"{a &&& b},{a ||| b},{a ^^^ b},{a <<< (3 : UInt16)},{a >>> (2 : UInt16)},{~~~a},{a.log2}"
  let cmp := s!"{a == b},{decide (a < b)},{decide (a <= b)}"
  let casts := s!"{a.toNat},{a.toUInt8},{a.toUInt32},{a.toUInt64},{a.toUSize.toNat},{UInt16.ofNat 70000}"
  s!"u16:{arith}|{bits}|{cmp}|{casts}"

@[noinline] def testUInt32 (a b z : UInt32) : String :=
  let arith := s!"{a + b},{a - b},{a * b},{a / b},{a / z},{a % b},{a % z},{-a}"
  let bits := s!"{a &&& b},{a ||| b},{a ^^^ b},{a <<< (3 : UInt32)},{a >>> (2 : UInt32)},{~~~a},{a.log2}"
  let cmp := s!"{a == b},{decide (a < b)},{decide (a <= b)}"
  let casts := s!"{a.toNat},{a.toUInt8},{a.toUInt16},{a.toUInt64},{a.toUSize.toNat},{UInt32.ofNat 5000000000}"
  s!"u32:{arith}|{bits}|{cmp}|{casts}"

@[noinline] def testUInt64 (a b z : UInt64) : String :=
  let arith := s!"{a + b},{a - b},{a * b},{a / b},{a / z},{a % b},{a % z},{-a}"
  let bits := s!"{a &&& b},{a ||| b},{a ^^^ b},{a <<< (3 : UInt64)},{a >>> (2 : UInt64)},{~~~a},{a.log2}"
  let cmp := s!"{a == b},{decide (a < b)},{decide (a <= b)}"
  let casts := s!"{a.toNat},{a.toUInt8},{a.toUInt16},{a.toUInt32},{(a / 1000).toUSize.toNat}"
  s!"u64:{arith}|{bits}|{cmp}|{casts}"

@[noinline] def testUSize (a b z : USize) : String :=
  -- Use values whose results are width-independent between 32-bit (x86/wasm32) and 64-bit (x64)
  let arith := s!"{(a + b).toNat},{(a - b).toNat},{(a * b).toNat},{(a / b).toNat},{(a / z).toNat},{(a % b).toNat},{(a % z).toNat}"
  let bits := s!"{(a &&& b).toNat},{(a ||| b).toNat},{(a ^^^ b).toNat},{(a <<< (3 : USize)).toNat},{(a >>> (2 : USize)).toNat},{(~~~a &&& 0xFF).toNat},{((-a) &&& 0xFF).toNat},{a.log2.toNat}"
  let cmp := s!"{a == b},{decide (a < b)},{decide (a <= b)}"
  let casts := s!"{a.toUInt8},{a.toUInt16},{a.toUInt32},{a.toUInt64},{USize.ofNat 42 |>.toNat}"
  s!"usz:{arith}|{bits}|{cmp}|{casts}"

@[noinline] def testInt8 (a b z mn : Int8) : String :=
  let arith := s!"{a + b},{a - b},{a * b},{a / b},{a / z},{mn / (-1 : Int8)},{a % b},{a % z},{mn % (-1 : Int8)},{-a},{a.abs},{mn.abs}"
  let bits := s!"{a &&& b},{a ||| b},{a ^^^ b},{a <<< (2 : Int8)},{a >>> (2 : Int8)},{~~~a}"
  let cmp := s!"{a == b},{decide (a < b)},{decide (a <= b)},{decide (b < a)}"
  let casts := s!"{a.toInt},{a.toInt16},{a.toInt32},{a.toInt64},{a.toISize.toInt},{Int8.ofInt (-200)},{Int8.ofNat 200}"
  s!"i8:{arith}|{bits}|{cmp}|{casts}"

@[noinline] def testInt16 (a b z mn : Int16) : String :=
  let arith := s!"{a + b},{a - b},{a * b},{a / b},{a / z},{mn / (-1 : Int16)},{a % b},{a % z},{mn % (-1 : Int16)},{-a},{a.abs}"
  let bits := s!"{a &&& b},{a ||| b},{a ^^^ b},{a <<< (2 : Int16)},{a >>> (2 : Int16)},{~~~a}"
  let cmp := s!"{a == b},{decide (a < b)},{decide (a <= b)}"
  let casts := s!"{a.toInt},{a.toInt8},{a.toInt32},{a.toInt64},{a.toISize.toInt},{Int16.ofInt (-40000)},{Int16.ofNat 40000}"
  s!"i16:{arith}|{bits}|{cmp}|{casts}"

@[noinline] def testInt32 (a b z mn : Int32) : String :=
  let arith := s!"{a + b},{a - b},{a * b},{a / b},{a / z},{mn / (-1 : Int32)},{a % b},{a % z},{mn % (-1 : Int32)},{-a},{a.abs}"
  let bits := s!"{a &&& b},{a ||| b},{a ^^^ b},{a <<< (2 : Int32)},{a >>> (2 : Int32)},{~~~a}"
  let cmp := s!"{a == b},{decide (a < b)},{decide (a <= b)}"
  let casts := s!"{a.toInt},{a.toInt8},{a.toInt16},{a.toInt64},{a.toISize.toInt},{Int32.ofInt (-3000000000)},{Int32.ofNat 123456}"
  s!"i32:{arith}|{bits}|{cmp}|{casts}"

@[noinline] def testInt64 (a b z mn : Int64) : String :=
  let arith := s!"{a + b},{a - b},{a * b},{a / b},{a / z},{mn / (-1 : Int64)},{a % b},{a % z},{mn % (-1 : Int64)},{-a},{a.abs}"
  let bits := s!"{a &&& b},{a ||| b},{a ^^^ b},{a <<< (2 : Int64)},{a >>> (2 : Int64)},{~~~a}"
  let cmp := s!"{a == b},{decide (a < b)},{decide (a <= b)}"
  let casts := s!"{a.toInt},{a.toInt8},{a.toInt16},{a.toInt32},{(a / 1000).toISize.toInt},{Int64.ofInt (-1000000000000)},{Int64.ofNat 99999}"
  s!"i64:{arith}|{bits}|{cmp}|{casts}"

@[noinline] def testISize (a b z : ISize) : String :=
  let arith := s!"{(a + b).toInt},{(a - b).toInt},{(a * b).toInt},{(a / b).toInt},{(a / z).toInt},{(a % b).toInt},{(a % z).toInt},{(-a).toInt},{a.abs.toInt}"
  let bits := s!"{(a &&& b).toInt},{(a ||| b).toInt},{(a ^^^ b).toInt},{(a <<< (2 : ISize)).toInt},{(a >>> (2 : ISize)).toInt},{(~~~a).toInt}"
  let cmp := s!"{a == b},{decide (a < b)},{decide (a <= b)}"
  let casts := s!"{a.toInt8},{a.toInt16},{a.toInt32},{a.toInt64},{ISize.ofInt (-77) |>.toInt},{ISize.ofNat 77 |>.toInt}"
  s!"isz:{arith}|{bits}|{cmp}|{casts}"

@[noinline] def q4 (x : Float) : Int64 :=
  (x * 10000.0).round.toInt64

@[noinline] def q3f (x : Float32) : Int64 :=
  (x * (1000.0 : Float32)).round.toInt64

@[noinline] def testFloat64 (x y : Float) : String :=
  let basic := s!"{x + y},{x - y},{x * y},{x / y},{-x},{x == y},{decide (x < y)},{decide (x <= y)}"
  let nan := 0.0 / 0.0
  let inf := 1.0 / 0.0
  let preds := s!"{x.isNaN},{nan.isNaN},{x.isFinite},{inf.isFinite},{inf.isInf},{(-inf).isInf}"
  let toU := s!"{x.toUInt8},{x.toUInt16},{x.toUInt32},{x.toUInt64},{x.toUSize.toNat},{(-3.5).toUInt8},{inf.toUInt8},{nan.toUInt8}"
  let toI := s!"{(-x).toInt8},{(-x).toInt16},{(-x).toInt32},{(-x).toInt64},{(-x).toISize.toInt},{nan.toInt8},{inf.toInt8},{(-inf).toInt8}"
  let fromInts := s!"{(7 : UInt8).toFloat},{(300 : UInt16).toFloat},{(70000 : UInt32).toFloat},{(90000 : UInt64).toFloat},{((12 : USize).toFloat)},{(-7 : Int8).toFloat},{(-300 : Int16).toFloat},{(-70000 : Int32).toFloat},{(-90000 : Int64).toFloat},{((-12 : ISize).toFloat)}"
  let (sig, exp) := x.frExp
  let sc := s!"{x.scaleB 3},{x.scaleB (-2)},{sig},{exp}"
  let m1 := s!"{q4 (Float.sin 0.5)},{q4 (Float.cos 0.5)},{q4 (Float.tan 0.5)},{q4 (Float.asin 0.5)},{q4 (Float.acos 0.5)},{q4 (Float.atan 0.5)},{q4 (Float.atan2 1.0 2.0)}"
  let m2 := s!"{q4 (Float.sinh 0.5)},{q4 (Float.cosh 0.5)},{q4 (Float.tanh 0.5)},{q4 (Float.asinh 0.5)},{q4 (Float.acosh 1.5)},{q4 (Float.atanh 0.5)}"
  let m3 := s!"{q4 (Float.exp 1.0)},{q4 (Float.exp2 3.5)},{q4 (Float.log 2.5)},{q4 (Float.log2 8.0)},{q4 (Float.log10 1000.0)},{q4 (Float.pow 2.0 3.0)},{q4 (Float.sqrt 9.0)},{q4 (Float.cbrt 27.0)}"
  let m4 := s!"{Float.floor (-2.3)},{Float.ceil (-2.3)},{Float.round 2.6},{Float.abs (-4.25)},{Float.fma 2.0 3.0 4.5}"
  s!"f64:{basic}|{preds}|{toU}|{toI}|{fromInts}|{sc}|{m1}|{m2}|{m3}|{m4}"

@[noinline] def testFloat32 (x y : Float32) : String :=
  let basic := s!"{x + y},{x - y},{x * y},{x / y},{-x},{x == y},{decide (x < y)},{decide (x <= y)},{x.toFloat},{(3.5 : Float).toFloat32}"
  let nan := (0.0 : Float32) / (0.0 : Float32)
  let inf := (1.0 : Float32) / (0.0 : Float32)
  let preds := s!"{x.isNaN},{nan.isNaN},{x.isFinite},{inf.isFinite},{inf.isInf},{(-inf).isInf}"
  let toU := s!"{x.toUInt8},{x.toUInt16},{x.toUInt32},{x.toUInt64},{x.toUSize.toNat},{((-3.5 : Float32)).toUInt8},{nan.toUInt8}"
  let toI := s!"{(-x).toInt8},{(-x).toInt16},{(-x).toInt32},{(-x).toInt64},{(-x).toISize.toInt},{nan.toInt8},{inf.toInt8},{(-inf).toInt8}"
  let fromInts := s!"{(7 : UInt8).toFloat32},{(300 : UInt16).toFloat32},{(70000 : UInt32).toFloat32},{(90000 : UInt64).toFloat32},{((12 : USize).toFloat32)},{(-7 : Int8).toFloat32},{(-300 : Int16).toFloat32},{(-70000 : Int32).toFloat32},{(-90000 : Int64).toFloat32},{((-12 : ISize).toFloat32)}"
  let (sig, exp) := x.frExp
  let sc := s!"{x.scaleB 3},{x.scaleB (-2)},{sig},{exp}"
  let m1 := s!"{q3f (Float32.sin 0.5)},{q3f (Float32.cos 0.5)},{q3f (Float32.tan 0.5)},{q3f (Float32.asin 0.5)},{q3f (Float32.acos 0.5)},{q3f (Float32.atan 0.5)},{q3f (Float32.atan2 1.0 2.0)}"
  let m2 := s!"{q3f (Float32.sinh 0.5)},{q3f (Float32.cosh 0.5)},{q3f (Float32.tanh 0.5)},{q3f (Float32.asinh 0.5)},{q3f (Float32.acosh 1.5)},{q3f (Float32.atanh 0.5)}"
  let m3 := s!"{q3f (Float32.exp 1.0)},{q3f (Float32.exp2 3.5)},{q3f (Float32.log 2.5)},{q3f (Float32.log2 8.0)},{q3f (Float32.log10 1000.0)},{q3f (Float32.pow 2.0 3.0)},{q3f (Float32.sqrt 9.0)},{q3f (Float32.cbrt 27.0)}"
  let m4 := s!"{Float32.floor (-2.3)},{Float32.ceil (-2.3)},{Float32.round 2.6},{Float32.abs (-4.25)},{Float32.fma 2.0 3.0 4.5}"
  s!"f32:{basic}|{preds}|{toU}|{toI}|{fromInts}|{sc}|{m1}|{m2}|{m3}|{m4}"

def main : IO Unit := do
  IO.println (testBool true false)
  IO.println (testUInt8 200 13 0)
  IO.println (testUInt16 50000 317 0)
  IO.println (testUInt32 1000000 777 0)
  IO.println (testUInt64 10000000000 997 0)
  IO.println (testUSize 1000 37 0)
  IO.println (testInt8 (-57) 13 0 (-128))
  IO.println (testInt16 (-12345) 137 0 (-32768))
  IO.println (testInt32 (-1234567) 1373 0 (-2147483648))
  IO.println (testInt64 (-123456789012) 13739 0 (-9223372036854775808))
  IO.println (testISize (-12345) 137 0)
  IO.println (testFloat64 12.5 2.5)
  IO.println (testFloat32 12.5 2.5)
