-- Test 07: Comprehensive Code Review Regressions
-- Covers: UTF-8 raw boundary safety, String.replace/compare/Slice, Float/Float32 NaN toBits,
-- exact %f Float.toString (large, high-precision, round-half-even, -0.0), Array OOB stderr,
-- file-redirection stdout/stderr integrity, and CLI arguments in `main (args : List String)`.

def main (args : List String) : IO Unit := do
  -- P3 #12: CLI args forwarding
  IO.println s!"args={args}"

  -- P0 #1: UTF-8 raw position boundaries on multibyte Chinese string
  let s := "a紫b微c" -- bytes: 'a'(0) U+7D2B(1,2,3) 'b'(4) U+5FAE(5,6,7) 'c'(8), total 9
  IO.println s!"raw.get(2)={(String.Pos.Raw.get s ⟨2⟩).toNat}"
  IO.println s!"raw.get!(2)={(String.Pos.Raw.get! s ⟨2⟩).toNat}"
  IO.println s!"raw.get(99)={(String.Pos.Raw.get s ⟨99⟩).toNat}"
  IO.println s!"raw.get!(99)={(String.Pos.Raw.get! s ⟨99⟩).toNat}"
  IO.println s!"ext(2,5)={repr (String.Pos.Raw.extract s ⟨2⟩ ⟨5⟩).toUTF8.toList}"
  IO.println s!"ext(1,2)={repr (String.Pos.Raw.extract s ⟨1⟩ ⟨2⟩).toUTF8.toList}"
  IO.println s!"ext(1,4)={repr (String.Pos.Raw.extract s ⟨1⟩ ⟨4⟩).toUTF8.toList}"
  IO.println s!"ext(0,6)={repr (String.Pos.Raw.extract s ⟨0⟩ ⟨6⟩).toUTF8.toList}"
  IO.println s!"ext(5,2)={repr (String.Pos.Raw.extract s ⟨5⟩ ⟨2⟩).toUTF8.toList}"
  IO.println s!"ext(0,99)={repr (String.Pos.Raw.extract s ⟨0⟩ ⟨99⟩).toUTF8.toList}"
  IO.println s!"set(2)={String.Pos.Raw.set s ⟨2⟩ 'X'}"
  IO.println s!"set(9)={String.Pos.Raw.set s ⟨9⟩ 'X'}"
  IO.println s!"set(4)={String.Pos.Raw.set s ⟨4⟩ 'B'}"
  IO.println s!"valid={String.Pos.Raw.isValid s ⟨0⟩},{String.Pos.Raw.isValid s ⟨1⟩},{String.Pos.Raw.isValid s ⟨2⟩},{String.Pos.Raw.isValid s ⟨9⟩},{String.Pos.Raw.isValid s ⟨10⟩}"

  -- P1 #5: String.replace, compare, String.Slice hash & <
  IO.println s!"replace1={"hello".replace "l" "L"}"
  IO.println s!"replace2={s.replace "紫" "星"}"
  IO.println s!"cmp={repr (compare "b" "abc")},{repr (compare "abc" "abc")},{repr (compare "a" "b")}"
  let sl1 := "hello world".toSlice
  let sl2 := "hello zig".toSlice
  IO.println s!"slice_lt={decide (sl1 < sl2)} slice_hash_eq={hash sl1 == hash "hello world"}"

  -- P0 #2: Float / Float32 NaN canonicalization in toBits
  let nan64 : Float := 0.0 / 0.0
  let customNan64 : Float := Float.ofBits 0xFFF8000000001234
  let customNan32 : Float32 := Float32.ofBits 0xFFC01234
  IO.println s!"nan64.toBits={nan64.toBits}"
  IO.println s!"customNan64.toBits={customNan64.toBits}"
  IO.println s!"customNan32.toBits={customNan32.toBits}"

  -- P0 #3: Exact IEEE-754 %f formatting (large numbers, >1e17 precision, round-half-even, -0.0)
  IO.println s!"f1e100={(1e100 : Float)}"
  IO.println s!"fexp255={(255.5 : Float).exp}"
  IO.println s!"fbig_nat={Float.ofNat 12345678901234567890}"
  IO.println s!"fu64max={(0xFFFFFFFFFFFFFFFF : UInt64).toFloat}"
  IO.println s!"fi64min={(-9223372036854775808 : Int64).toFloat}"
  IO.println s!"f32_half_even={(123456.789 : Float).toFloat32}"
  IO.println s!"f_1_128={(1.0 / 128.0 : Float)}"
  IO.println s!"f_3_128={(3.0 / 128.0 : Float)}"
  IO.println s!"f_neg0={(-0.0 : Float)}"
  IO.println s!"f_min_sub={Float.ofBits 1}"
  IO.println s!"f_special={nan64},{(1.0 / 0.0 : Float)},{(-1.0 / 0.0 : Float)}"

  -- P3 #10: Array OOB panic message on stderr + default value
  let a : Array Nat := #[10, 20]
  IO.println s!"oob_get={a[5]!}"
  let a2 := a.set! 5 99
  IO.println s!"oob_set_size={a2.size}"
