-- Test 02: Closures, PAP under-application, over-application, higher-order functions

def add4 (a b c d : Nat) : Nat := a + b * 10 + c * 100 + d * 1000

def makeLinear (slope intercept : Nat) : Nat → Nat :=
  fun x => slope * x + intercept

def applyTwice (f : α → α) (x : α) : α := f (f x)

def compose (f : β → γ) (g : α → β) (x : α) : γ := f (g x)

-- Function returning a function (exercises over-application when called with 2 args)
def chooseOp (flag : Bool) : Nat → Nat → Nat :=
  if flag then (fun x y => x * y + 1) else (fun x y => x + y + 2)

def tagStrings (prefixStr : String) (xs : List String) : List String :=
  xs.map (fun s => prefixStr ++ ":" ++ s)

def main : IO Unit := do
  let p1 := add4 1
  let p2 := p1 2
  let p3 := p2 3
  IO.println s!"pap={p3 4}"
  let f := makeLinear 3 7
  IO.println s!"twice={applyTwice f 5}"
  let g := compose (· + 100) (· * 2)
  IO.println s!"compose={g 21}"
  IO.println s!"over_true={chooseOp true 6 7}"
  IO.println s!"over_false={chooseOp false 6 7}"
  let nums := List.range 12
  let evensSq := (nums.filter (· % 2 == 0)).map (fun n => n * n)
  let total := evensSq.foldl (· + ·) 0
  IO.println s!"evensSq={evensSq} total={total}"
  let tagged := tagStrings "item" ["alpha", "beta", "gamma"]
  IO.println s!"tagged={tagged}"
