-- Test 10: Lean.Data.Json round-trip, full Lean 4.35 String/Slice API, and System.Platform.target

import Lean.Data.Json

open Lean

structure Person where
  name : String
  age : Nat
  score : Float
  tags : Array String
  deriving ToJson, FromJson, Repr

def main : IO Unit := do
  -- Lean.Data.Json serialization, parsing, error path, emoji & control-char escapes
  let p : Person := {
    name := "星辰\t\"Lean\"\n🚀"
    age := 42
    score := 98.5
    tags := #["alpha", "中文", "zig"]
  }
  let j := toJson p
  let compact := j.compress
  IO.println s!"json_compact={compact}"
  match Json.parse compact >>= fromJson? (α := Person) with
  | .ok p2 => IO.println s!"json_roundtrip={p2.name == p.name},{p2.age},{p2.tags}"
  | .error e => IO.println s!"json_err={e}"
  match Json.parse "{bad json" with
  | .ok _ => IO.println "unexpected ok"
  | .error e => IO.println s!"json_parse_err={!e.isEmpty}"

  -- Full Lean 4.35 String/Slice API
  let raw := "  Hello, 紫微 World!  "
  let trimmed := raw.trimAscii.toString
  IO.println s!"trimmed={trimmed}"
  IO.println s!"split={trimmed.splitOn ", "}"
  IO.println s!"replace={trimmed.replace "World" "Lean2Zig"}"
  IO.println s!"starts_ends={trimmed.startsWith "Hello"},{trimmed.endsWith "!"}"
  IO.println s!"lower={trimmed.toLower}"
  IO.println s!"join={String.intercalate " | " ["a", "b", "c"]}"
  IO.println s!"toNat={"12345".toNat!} toInt={"-9876".toInt!}"
  IO.println s!"quote={String.quote "a\"b\nc"}"
  IO.println s!"target_has_windows={System.Platform.target.endsWith "-windows-gnu" || System.Platform.target.endsWith "-unknown-unknown"}"
