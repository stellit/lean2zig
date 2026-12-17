-- Test 05: Formally Verified Propositional Logic Simplifier & Tautology/SAT Reasoning Engine
-- Proves soundness at compile time in Lean 4 (erased into zero runtime overhead in Zig!)

inductive Formula where
  | var : Nat → Formula
  | const : Bool → Formula
  | not : Formula → Formula
  | and : Formula → Formula → Formula
  | or : Formula → Formula → Formula
  | imp : Formula → Formula → Formula
  deriving Repr, BEq

def Formula.eval (env : Nat → Bool) : Formula → Bool
  | .var i => env i
  | .const b => b
  | .not f => !(f.eval env)
  | .and a b => a.eval env && b.eval env
  | .or a b => a.eval env || b.eval env
  | .imp a b => !(a.eval env) || b.eval env

def Formula.simplify : Formula → Formula
  | .var i => .var i
  | .const b => .const b
  | .not f =>
    match f.simplify with
    | .const b => .const (!b)
    | .not inner => inner
    | s => .not s
  | .and a b =>
    match a.simplify, b.simplify with
    | .const false, _ => .const false
    | _, .const false => .const false
    | .const true, sb => sb
    | sa, .const true => sa
    | sa, sb => .and sa sb
  | .or a b =>
    match a.simplify, b.simplify with
    | .const true, _ => .const true
    | _, .const true => .const true
    | .const false, sb => sb
    | sa, .const false => sa
    | sa, sb => .or sa sb
  | .imp a b =>
    match a.simplify, b.simplify with
    | .const false, _ => .const true
    | _, .const true => .const true
    | .const true, sb => sb
    | sa, .const false => .not sa
    | sa, sb => .imp sa sb

/-- Compile-time formal proof: `Formula.simplify` strictly preserves semantics for all environments. -/
theorem simplify_sound (f : Formula) (env : Nat → Bool) :
    f.simplify.eval env = f.eval env := by
  induction f with
  | var _ => rfl
  | const _ => rfl
  | not f ih =>
    simp only [Formula.simplify, Formula.eval, ← ih]
    split <;> simp_all [Formula.eval]
  | and a b iha ihb =>
    simp only [Formula.simplify, Formula.eval, ← iha, ← ihb]
    split <;> simp_all [Formula.eval]
  | or a b iha ihb =>
    simp only [Formula.simplify, Formula.eval, ← iha, ← ihb]
    split <;> simp_all [Formula.eval]
  | imp a b iha ihb =>
    simp only [Formula.simplify, Formula.eval, ← iha, ← ihb]
    split <;> simp_all [Formula.eval]

def Formula.maxVar : Formula → Nat
  | .var i => i + 1
  | .const _ => 0
  | .not f => f.maxVar
  | .and a b => max a.maxVar b.maxVar
  | .or a b => max a.maxVar b.maxVar
  | .imp a b => max a.maxVar b.maxVar

def envFromMask (mask : Nat) (v : Nat) : Bool :=
  ((mask >>> v) &&& 1) == 1

/-- Exhaustive certified tautology checker over `0 ..< nVars`. -/
def checkAllMasks (f : Formula) : Nat → Option Nat
  | 0 => none
  | k + 1 =>
    if f.eval (envFromMask k) then checkAllMasks f k
    else some k

theorem checkAllMasks_sound (f : Formula) (n : Nat)
    (h : checkAllMasks f n = none) :
    ∀ k, k < n → f.eval (envFromMask k) = true := by
  induction n with
  | zero => intro k hk; omega
  | succ m ih =>
    intro k hk
    simp only [checkAllMasks] at h
    split at h
    · rename_i heval
      by_cases hkm : k = m
      · subst hkm; exact heval
      · exact ih h k (by omega)
    · cases h

/-- Returns `none` iff the formula is a proven tautology, else `some counterexampleMask`. -/
def proveOrRefute (f : Formula) : Option Nat :=
  let sf := f.simplify
  checkAllMasks sf (1 <<< sf.maxVar)

def iffF (a b : Formula) : Formula := .and (.imp a b) (.imp b a)

@[export lean_prove_peirce]
def exportProvePeirce : UInt8 :=
  let p := Formula.var 0
  let q := Formula.var 1
  let peirce := Formula.imp (.imp (.imp p q) p) p
  match proveOrRefute peirce with
  | none => 1
  | some _ => 0

@[export lean_refute_non_taut]
def exportRefuteNonTaut : UInt32 :=
  let p := Formula.var 0
  let q := Formula.var 1
  let nonTaut := Formula.imp (.or p q) (.and p q)
  match proveOrRefute nonTaut with
  | none => 0
  | some m => m.toUInt32

def main : IO Unit := do
  let p := Formula.var 0
  let q := Formula.var 1
  let r := Formula.var 2

  -- 1. Peirce's Law: ((P -> Q) -> P) -> P  (classical tautology)
  let peirce := Formula.imp (.imp (.imp p q) p) p
  -- 2. De Morgan: !(P && Q) <-> (!P || !Q) (tautology)
  let deMorgan := iffF (.not (.and p q)) (.or (.not p) (.not q))
  -- 3. Distributivity: (P && (Q || R)) <-> ((P && Q) || (P && R)) (tautology)
  let distrib := iffF (.and p (.or q r)) (.or (.and p q) (.and p r))
  -- 4. Non-tautology: (P || Q) -> (P && Q) (refuted by counterexample)
  let nonTaut := Formula.imp (.or p q) (.and p q)
  -- 5. Redundant formula simplified via verified simplifier
  let redundant := Formula.and (.not (.not (.imp (.const true) p))) (.or (.const false) (.imp (.const false) q))

  IO.println s!"peirce={proveOrRefute peirce}"
  IO.println s!"deMorgan={proveOrRefute deMorgan}"
  IO.println s!"distrib={proveOrRefute distrib}"
  IO.println s!"nonTaut={proveOrRefute nonTaut}"
  IO.println s!"simplified={repr redundant.simplify}"
