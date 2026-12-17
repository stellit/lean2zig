-- Test 01: Inductive ADTs, pattern matching, tail recursion, Perceus reuse, C ABI exports

inductive Tree (α : Type) where
  | leaf : Tree α
  | node : Tree α → α → Tree α → Tree α

def Tree.insert (x : Nat) : Tree Nat → Tree Nat
  | .leaf => .node .leaf x .leaf
  | .node l v r =>
    if x < v then .node (l.insert x) v r
    else if x > v then .node l v (r.insert x)
    else .node l v r

def Tree.sum : Tree Nat → Nat
  | .leaf => 0
  | .node l v r => l.sum + v + r.sum

def Tree.size : Tree Nat → Nat
  | .leaf => 0
  | .node l _ r => 1 + l.size + r.size

def Tree.toList : Tree Nat → List Nat
  | .leaf => []
  | .node l v r => l.toList ++ [v] ++ r.toList

-- Tail-recursive Fibonacci (exercises self-tail-call labeled switch lowering)
def fibTail (n : Nat) : Nat :=
  let rec go (k a b : Nat) : Nat :=
    match k with
    | 0 => a
    | k' + 1 => go k' b (a + b)
  go n 0 1

-- Multi-way switch on enum
inductive Color where
  | red | green | blue | yellow | cyan | magenta

def colorCode : Color → Nat
  | .red => 10
  | .green => 20
  | .blue => 30
  | .yellow => 40
  | .cyan => 50
  | .magenta => 60

@[export lean_add_u64]
def addU64 (a b : UInt64) : UInt64 := a + b

set_option linter.unusedVariables false in
@[export lean_fib_u64]
def fibU64 (n : UInt64) : UInt64 :=
  let rec go (k a b : UInt64) : UInt64 :=
    if h : k = 0 then a
    else go (k - 1) b (a + b)
  termination_by k.toNat
  decreasing_by
    have hk : k.toNat ≠ 0 := fun h0 => h (UInt64.eq_of_toBitVec_eq (BitVec.eq_of_toNat_eq h0))
    have hlt : (k - 1).toNat = k.toNat - 1 := by
      rw [UInt64.toNat_sub_of_le]
      · simp
      · exact Nat.one_le_iff_ne_zero.mpr hk
    omega
  go n 0 1

def main : IO Unit := do
  let vals := [50, 30, 70, 20, 40, 60, 80, 35, 65, 25, 45, 30]
  let t := vals.foldl (fun acc x => acc.insert x) Tree.leaf
  IO.println s!"tree.size={t.size}"
  IO.println s!"tree.sum={t.sum}"
  IO.println s!"tree.sorted={t.toList}"
  IO.println s!"fib(30)={fibTail 30}"
  IO.println s!"fib(80)={fibTail 80}"
  let colors := [Color.red, Color.green, Color.blue, Color.yellow, Color.cyan, Color.magenta]
  IO.println s!"colors={colors.map colorCode}"
  IO.println s!"u64_add={addU64 10000000000 23456789012}"
  IO.println s!"u64_fib={fibU64 40}"
