-- Test 08: C ABI library with String + scalar exports and lifecycle helpers

@[export lean_reverse_str]
def reverseStr (s : String) : String :=
  String.ofList s.toList.reverse

@[export lean_sum_range]
def sumRange (n : UInt32) : UInt64 :=
  ((List.range n.toNat).map (· * 3)).foldl (fun acc x => acc + x.toUInt64) 0
