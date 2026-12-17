const std = @import("std");
const obj = @import("object.zig");
const rc = @import("rc.zig");

const Obj = obj.Obj;
const Managed = std.math.big.int.Managed;

pub const max_small_nat: usize = std.math.maxInt(usize) >> 1;
pub const max_small_int: i64 = if (@sizeOf(usize) == 8)
    @as(i64, std.math.maxInt(i32))
else
    @as(i64, std.math.maxInt(i32) >> 1);
pub const min_small_int: i64 = if (@sizeOf(usize) == 8)
    @as(i64, std.math.minInt(i32))
else
    @as(i64, std.math.minInt(i32) >> 1);

fn allocMpzFromManaged(m: Managed) Obj {
    const hdr = obj.allocRaw(@sizeOf(obj.MpzObject));
    hdr.* = .{
        .rc = 1,
        .cs_sz = 0,
        .other = 0,
        .tag = obj.tag_mpz,
    };
    const mpz: *obj.MpzObject = @ptrCast(@alignCast(hdr));
    mpz.valuePtr().* = m;
    return obj.fromPtr(hdr);
}

/// Convert a Managed non-negative integer into a Lean Nat Obj, unboxing if it fits.
/// Always consumes ownership of `m`.
fn managedToNatObj(m: *Managed) Obj {
    if (m.toInt(usize)) |u| {
        if (u <= max_small_nat) {
            m.deinit();
            return obj.box(u);
        }
    } else |_| {}
    const moved = m.*;
    return allocMpzFromManaged(moved);
}

/// Convert a Managed signed integer into a Lean Int Obj, unboxing if it fits small Int.
/// Always consumes ownership of `m`.
fn managedToIntObj(m: *Managed) Obj {
    if (m.toInt(i64)) |v| {
        if (v >= min_small_int and v <= max_small_int) {
            m.deinit();
            return int64ToInt(v);
        }
    } else |_| {}
    const moved = m.*;
    return allocMpzFromManaged(moved);
}

fn natObjToManaged(a: Obj) Managed {
    if (obj.isScalar(a)) {
        return Managed.initSet(obj.getAllocator(), obj.unbox(a)) catch obj.panicOom();
    } else {
        return obj.toMpz(a).valuePtr().clone() catch obj.panicOom();
    }
}

pub inline fn scalarToInt64(a: Obj) i64 {
    std.debug.assert(obj.isScalar(a));
    if (@sizeOf(usize) == 8) {
        const low32: u32 = @truncate(obj.unbox(a));
        const signed32: i32 = @bitCast(low32);
        return @as(i64, signed32);
    } else {
        const signed_word: isize = @bitCast(@intFromEnum(a));
        return @as(i64, signed_word >> 1);
    }
}

fn intObjToManaged(a: Obj) Managed {
    if (obj.isScalar(a)) {
        return Managed.initSet(obj.getAllocator(), scalarToInt64(a)) catch obj.panicOom();
    } else {
        return obj.toMpz(a).valuePtr().clone() catch obj.panicOom();
    }
}

// ---------------------------------------------------------------------------
// Nat constructors & literals
// ---------------------------------------------------------------------------

pub fn usizeToNat(n: usize) Obj {
    if (n <= max_small_nat) return obj.box(n);
    const m = Managed.initSet(obj.getAllocator(), n) catch obj.panicOom();
    return allocMpzFromManaged(m);
}

pub fn unsignedToNat(n: u32) Obj {
    return usizeToNat(@as(usize, n));
}

pub fn uint64ToNat(n: u64) Obj {
    if (n <= max_small_nat) return obj.box(@intCast(n));
    const m = Managed.initSet(obj.getAllocator(), n) catch obj.panicOom();
    return allocMpzFromManaged(m);
}

pub fn cstrToNat(s: []const u8) Obj {
    if (std.fmt.parseInt(usize, s, 10)) |u| {
        if (u <= max_small_nat) return obj.box(u);
    } else |_| {}
    var m = Managed.init(obj.getAllocator()) catch obj.panicOom();
    m.setString(10, s) catch obj.panicInternal("invalid decimal string in cstrToNat");
    return managedToNatObj(&m);
}

pub fn cstrToInt(s: []const u8) Obj {
    if (std.fmt.parseInt(i64, s, 10)) |v| {
        if (v >= min_small_int and v <= max_small_int) return int64ToInt(v);
    } else |_| {}
    var m = Managed.init(obj.getAllocator()) catch obj.panicOom();
    m.setString(10, s) catch obj.panicInternal("invalid decimal string in cstrToInt");
    return managedToIntObj(&m);
}

// ---------------------------------------------------------------------------
// Nat arithmetic & bitwise (all arguments are borrowed per Lean ABI)
// ---------------------------------------------------------------------------

pub fn natSucc(a: Obj) Obj {
    if (obj.isScalar(a)) {
        return usizeToNat(obj.unbox(a) + 1);
    }
    var m = natObjToManaged(a);
    var one = Managed.initSet(obj.getAllocator(), @as(u8, 1)) catch obj.panicOom();
    defer one.deinit();
    m.add(&m, &one) catch obj.panicOom();
    return managedToNatObj(&m);
}

pub fn natPred(a: Obj) Obj {
    return natSub(a, obj.box(1));
}

pub fn natAdd(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return usizeToNat(obj.unbox(a1) + obj.unbox(a2));
    }
    var m1 = natObjToManaged(a1);
    var m2 = natObjToManaged(a2);
    defer m2.deinit();
    m1.add(&m1, &m2) catch obj.panicOom();
    return managedToNatObj(&m1);
}

pub fn natSub(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        const n1 = obj.unbox(a1);
        const n2 = obj.unbox(a2);
        return if (n1 < n2) obj.box(0) else obj.box(n1 - n2);
    }
    var m1 = natObjToManaged(a1);
    var m2 = natObjToManaged(a2);
    defer m2.deinit();
    if (m1.order(m2) != .gt) {
        m1.deinit();
        return obj.box(0);
    }
    m1.sub(&m1, &m2) catch obj.panicOom();
    return managedToNatObj(&m1);
}

pub fn natMul(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        const n1 = obj.unbox(a1);
        if (n1 == 0) return obj.box(0);
        const n2 = obj.unbox(a2);
        const res = @mulWithOverflow(n1, n2);
        if (res[1] == 0 and res[0] <= max_small_nat) {
            return obj.box(res[0]);
        }
    }
    var m1 = natObjToManaged(a1);
    var m2 = natObjToManaged(a2);
    defer m2.deinit();
    m1.mul(&m1, &m2) catch obj.panicOom();
    return managedToNatObj(&m1);
}

pub fn natDiv(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        const n1 = obj.unbox(a1);
        const n2 = obj.unbox(a2);
        return if (n2 == 0) obj.box(0) else obj.box(n1 / n2);
    }
    if (obj.isScalar(a2) and obj.unbox(a2) == 0) return obj.box(0);
    var m1 = natObjToManaged(a1);
    defer m1.deinit();
    var m2 = natObjToManaged(a2);
    defer m2.deinit();
    if (m2.eqlZero()) return obj.box(0);
    var q = Managed.init(obj.getAllocator()) catch obj.panicOom();
    var r = Managed.init(obj.getAllocator()) catch obj.panicOom();
    defer r.deinit();
    q.divTrunc(&r, &m1, &m2) catch obj.panicOom();
    return managedToNatObj(&q);
}

pub fn natDivExact(a1: Obj, a2: Obj) Obj {
    return natDiv(a1, a2);
}

pub fn natMod(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        const n1 = obj.unbox(a1);
        const n2 = obj.unbox(a2);
        return if (n2 == 0) obj.box(n1) else obj.box(n1 % n2);
    }
    if (obj.isScalar(a2) and obj.unbox(a2) == 0) {
        rc.inc(a1);
        return a1;
    }
    var m1 = natObjToManaged(a1);
    defer m1.deinit();
    var m2 = natObjToManaged(a2);
    defer m2.deinit();
    if (m2.eqlZero()) {
        rc.inc(a1);
        return a1;
    }
    var q = Managed.init(obj.getAllocator()) catch obj.panicOom();
    defer q.deinit();
    var r = Managed.init(obj.getAllocator()) catch obj.panicOom();
    q.divTrunc(&r, &m1, &m2) catch obj.panicOom();
    return managedToNatObj(&r);
}

pub fn natPow(a1: Obj, a2: Obj) Obj {
    if (!obj.isScalar(a2)) {
        // Only base 0 or 1 can yield a finite result for huge exponent.
        if (obj.isScalar(a1)) {
            const b = obj.unbox(a1);
            if (b == 0) return obj.box(0);
            if (b == 1) return obj.box(1);
        }
        obj.panicOom();
    }
    const exp_usize = obj.unbox(a2);
    if (exp_usize == 0) return obj.box(1);
    if (obj.isScalar(a1)) {
        const base = obj.unbox(a1);
        if (base == 0) return obj.box(0);
        if (base == 1) return obj.box(1);
    }
    if (exp_usize > std.math.maxInt(u32)) obj.panicOom();
    var m = natObjToManaged(a1);
    m.pow(&m, @intCast(exp_usize)) catch obj.panicOom();
    return managedToNatObj(&m);
}

pub fn natPowmod(base_obj: Obj, exp_obj: Obj, mod_obj: Obj) Obj {
    var mod_m = natObjToManaged(mod_obj);
    defer mod_m.deinit();
    if (mod_m.eqlZero()) {
        return natPow(base_obj, exp_obj);
    }
    var one = Managed.initSet(obj.getAllocator(), @as(u8, 1)) catch obj.panicOom();
    defer one.deinit();
    if (mod_m.eql(one)) return obj.box(0);

    var base = natObjToManaged(base_obj);
    defer base.deinit();
    var exp = natObjToManaged(exp_obj);
    defer exp.deinit();
    var result = Managed.initSet(obj.getAllocator(), @as(u8, 1)) catch obj.panicOom();
    var q = Managed.init(obj.getAllocator()) catch obj.panicOom();
    defer q.deinit();
    var rem = Managed.init(obj.getAllocator()) catch obj.panicOom();
    defer rem.deinit();

    // base = base % mod
    q.divTrunc(&rem, &base, &mod_m) catch obj.panicOom();
    base.swap(&rem);

    while (!exp.eqlZero()) {
        if (exp.isOdd()) {
            result.mul(&result, &base) catch obj.panicOom();
            q.divTrunc(&rem, &result, &mod_m) catch obj.panicOom();
            result.swap(&rem);
        }
        exp.shiftRight(&exp, 1) catch obj.panicOom();
        if (!exp.eqlZero()) {
            base.mul(&base, &base) catch obj.panicOom();
            q.divTrunc(&rem, &base, &mod_m) catch obj.panicOom();
            base.swap(&rem);
        }
    }
    return managedToNatObj(&result);
}

pub fn natGcd(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        var x = obj.unbox(a1);
        var y = obj.unbox(a2);
        while (y != 0) {
            const t = x % y;
            x = y;
            y = t;
        }
        return obj.box(x);
    }
    var m1 = natObjToManaged(a1);
    defer m1.deinit();
    var m2 = natObjToManaged(a2);
    defer m2.deinit();
    var res = Managed.init(obj.getAllocator()) catch obj.panicOom();
    res.gcd(&m1, &m2) catch obj.panicOom();
    return managedToNatObj(&res);
}

pub fn natLog2(a: Obj) Obj {
    if (obj.isScalar(a)) {
        const n = obj.unbox(a);
        if (n < 2) return obj.box(0);
        return obj.box(@as(usize, @bitSizeOf(usize) - 1 - @clz(n)));
    }
    const mpz = obj.toMpz(a);
    const bits = mpz.valuePtr().bitCountAbs();
    if (bits <= 1) return obj.box(0);
    return usizeToNat(bits - 1);
}

pub fn natSizeInBytes(a: Obj) usize {
    if (obj.isScalar(a)) return @sizeOf(usize);
    const mpz = obj.toMpz(a);
    const bits = mpz.valuePtr().bitCountAbs();
    return (bits + 7) / 8;
}

pub fn natDecEq(a1: Obj, a2: Obj) u8 {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return if (a1 == a2) 1 else 0;
    }
    if (obj.isScalar(a1) or obj.isScalar(a2)) return 0;
    return if (obj.toMpz(a1).valuePtr().eql(obj.toMpz(a2).valuePtr().*)) 1 else 0;
}

pub fn natDecLe(a1: Obj, a2: Obj) u8 {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return if (@intFromEnum(a1) <= @intFromEnum(a2)) 1 else 0;
    }
    if (obj.isScalar(a1)) return 1; // small nat < big nat
    if (obj.isScalar(a2)) return 0; // big nat > small nat
    return if (obj.toMpz(a1).valuePtr().order(obj.toMpz(a2).valuePtr().*) != .gt) 1 else 0;
}

pub fn natDecLt(a1: Obj, a2: Obj) u8 {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return if (@intFromEnum(a1) < @intFromEnum(a2)) 1 else 0;
    }
    if (obj.isScalar(a1)) return 1;
    if (obj.isScalar(a2)) return 0;
    return if (obj.toMpz(a1).valuePtr().order(obj.toMpz(a2).valuePtr().*) == .lt) 1 else 0;
}

pub fn natLand(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return @enumFromInt(@intFromEnum(a1) & @intFromEnum(a2));
    }
    var m1 = natObjToManaged(a1);
    var m2 = natObjToManaged(a2);
    defer m2.deinit();
    m1.bitAnd(&m1, &m2) catch obj.panicOom();
    return managedToNatObj(&m1);
}

pub fn natLor(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return @enumFromInt(@intFromEnum(a1) | @intFromEnum(a2));
    }
    var m1 = natObjToManaged(a1);
    var m2 = natObjToManaged(a2);
    defer m2.deinit();
    m1.bitOr(&m1, &m2) catch obj.panicOom();
    return managedToNatObj(&m1);
}

pub fn natLxor(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return obj.box(obj.unbox(a1) ^ obj.unbox(a2));
    }
    var m1 = natObjToManaged(a1);
    var m2 = natObjToManaged(a2);
    defer m2.deinit();
    m1.bitXor(&m1, &m2) catch obj.panicOom();
    return managedToNatObj(&m1);
}

pub fn natShiftl(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.unbox(a1) == 0) return obj.box(0);
    if (!obj.isScalar(a2)) obj.panicOom();
    const shift = obj.unbox(a2);
    if (shift == 0) {
        rc.inc(a1);
        return a1;
    }
    if (obj.isScalar(a1) and shift < @bitSizeOf(usize) - 1) {
        const n1 = obj.unbox(a1);
        const top_mask = @as(usize, std.math.maxInt(usize)) << @intCast(@bitSizeOf(usize) - 1 - shift);
        if ((n1 & top_mask) == 0) {
            return obj.box(n1 << @intCast(shift));
        }
    }
    var m = natObjToManaged(a1);
    m.shiftLeft(&m, shift) catch obj.panicOom();
    return managedToNatObj(&m);
}

pub fn natShiftr(a1: Obj, a2: Obj) Obj {
    if (!obj.isScalar(a2)) return obj.box(0);
    const shift = obj.unbox(a2);
    if (obj.isScalar(a1)) {
        const n1 = obj.unbox(a1);
        if (shift >= @bitSizeOf(usize)) return obj.box(0);
        return obj.box(n1 >> @intCast(shift));
    }
    var m = natObjToManaged(a1);
    if (shift >= m.bitCountAbs()) {
        m.deinit();
        return obj.box(0);
    }
    m.shiftRight(&m, shift) catch obj.panicOom();
    return managedToNatObj(&m);
}

// ---------------------------------------------------------------------------
// Int arithmetic & conversions (matches lean.h exact small-int encoding)
// ---------------------------------------------------------------------------

pub fn int64ToInt(n: i64) Obj {
    if (n >= min_small_int and n <= max_small_int) {
        const i32_val: i32 = @intCast(n);
        const u32_val: u32 = @bitCast(i32_val);
        return obj.box(@as(usize, u32_val));
    }
    const m = Managed.initSet(obj.getAllocator(), n) catch obj.panicOom();
    return allocMpzFromManaged(m);
}

pub fn intToInt(n: i32) Obj {
    return int64ToInt(@as(i64, n));
}

/// Consumes `a` (Nat) and returns owned Int.
pub fn natToInt(a: Obj) Obj {
    if (obj.isScalar(a)) {
        const v = obj.unbox(a);
        if (v <= @as(usize, @intCast(max_small_int))) {
            return a;
        }
        const m = Managed.initSet(obj.getAllocator(), v) catch obj.panicOom();
        return allocMpzFromManaged(m);
    }
    return a;
}

pub fn intNeg(a: Obj) Obj {
    if (obj.isScalar(a)) {
        return int64ToInt(-scalarToInt64(a));
    }
    var m = intObjToManaged(a);
    m.negate();
    return managedToIntObj(&m);
}

/// Consumes `a` (Nat) and returns `-(a + 1)` as owned Int.
pub fn intNegSuccOfNat(a: Obj) Obj {
    const s = natSucc(a);
    rc.dec(a);
    const i = natToInt(s);
    const r = intNeg(i);
    rc.dec(i);
    return r;
}

pub fn intAdd(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return int64ToInt(scalarToInt64(a1) + scalarToInt64(a2));
    }
    var m1 = intObjToManaged(a1);
    var m2 = intObjToManaged(a2);
    defer m2.deinit();
    m1.add(&m1, &m2) catch obj.panicOom();
    return managedToIntObj(&m1);
}

pub fn intSub(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return int64ToInt(scalarToInt64(a1) - scalarToInt64(a2));
    }
    var m1 = intObjToManaged(a1);
    var m2 = intObjToManaged(a2);
    defer m2.deinit();
    m1.sub(&m1, &m2) catch obj.panicOom();
    return managedToIntObj(&m1);
}

pub fn intMul(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return int64ToInt(scalarToInt64(a1) * scalarToInt64(a2));
    }
    var m1 = intObjToManaged(a1);
    var m2 = intObjToManaged(a2);
    defer m2.deinit();
    m1.mul(&m1, &m2) catch obj.panicOom();
    return managedToIntObj(&m1);
}

pub fn intDiv(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        const v1 = scalarToInt64(a1);
        const v2 = scalarToInt64(a2);
        if (v2 == 0) return obj.box(0);
        return int64ToInt(@divTrunc(v1, v2));
    }
    var m1 = intObjToManaged(a1);
    defer m1.deinit();
    var m2 = intObjToManaged(a2);
    defer m2.deinit();
    if (m2.eqlZero()) return obj.box(0);
    var q = Managed.init(obj.getAllocator()) catch obj.panicOom();
    var r = Managed.init(obj.getAllocator()) catch obj.panicOom();
    defer r.deinit();
    q.divTrunc(&r, &m1, &m2) catch obj.panicOom();
    return managedToIntObj(&q);
}

pub fn intDivExact(a1: Obj, a2: Obj) Obj {
    return intDiv(a1, a2);
}

pub fn intMod(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        const v1 = scalarToInt64(a1);
        const v2 = scalarToInt64(a2);
        if (v2 == 0) return a1;
        return int64ToInt(@rem(v1, v2));
    }
    var m1 = intObjToManaged(a1);
    defer m1.deinit();
    var m2 = intObjToManaged(a2);
    defer m2.deinit();
    if (m2.eqlZero()) {
        rc.inc(a1);
        return a1;
    }
    var q = Managed.init(obj.getAllocator()) catch obj.panicOom();
    defer q.deinit();
    var r = Managed.init(obj.getAllocator()) catch obj.panicOom();
    q.divTrunc(&r, &m1, &m2) catch obj.panicOom();
    return managedToIntObj(&r);
}

pub fn intEdiv(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        const n = scalarToInt64(a1);
        const d = scalarToInt64(a2);
        if (d == 0) return obj.box(0);
        var q = @divTrunc(n, d);
        const r = @rem(n, d);
        if (r < 0) q = if (d > 0) q - 1 else q + 1;
        return int64ToInt(q);
    }
    var m1 = intObjToManaged(a1);
    defer m1.deinit();
    var m2 = intObjToManaged(a2);
    defer m2.deinit();
    if (m2.eqlZero()) return obj.box(0);
    var q = Managed.init(obj.getAllocator()) catch obj.panicOom();
    var r = Managed.init(obj.getAllocator()) catch obj.panicOom();
    defer r.deinit();
    q.divTrunc(&r, &m1, &m2) catch obj.panicOom();
    if (!r.isPositive() and !r.eqlZero()) {
        var one = Managed.initSet(obj.getAllocator(), @as(u8, 1)) catch obj.panicOom();
        defer one.deinit();
        if (m2.isPositive()) {
            q.sub(&q, &one) catch obj.panicOom();
        } else {
            q.add(&q, &one) catch obj.panicOom();
        }
    }
    return managedToIntObj(&q);
}

pub fn intEmod(a1: Obj, a2: Obj) Obj {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        const n = scalarToInt64(a1);
        const d = scalarToInt64(a2);
        if (d == 0) return a1;
        var r = @rem(n, d);
        if (r < 0) r = if (d > 0) r + d else r - d;
        return int64ToInt(r);
    }
    var m1 = intObjToManaged(a1);
    defer m1.deinit();
    var m2 = intObjToManaged(a2);
    defer m2.deinit();
    if (m2.eqlZero()) {
        rc.inc(a1);
        return a1;
    }
    var q = Managed.init(obj.getAllocator()) catch obj.panicOom();
    defer q.deinit();
    var r = Managed.init(obj.getAllocator()) catch obj.panicOom();
    q.divTrunc(&r, &m1, &m2) catch obj.panicOom();
    if (!r.isPositive() and !r.eqlZero()) {
        if (m2.isPositive()) {
            r.add(&r, &m2) catch obj.panicOom();
        } else {
            r.sub(&r, &m2) catch obj.panicOom();
        }
    }
    return managedToIntObj(&r);
}

pub fn intDecEq(a1: Obj, a2: Obj) u8 {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return if (a1 == a2) 1 else 0;
    }
    var m1 = intObjToManaged(a1);
    defer m1.deinit();
    var m2 = intObjToManaged(a2);
    defer m2.deinit();
    return if (m1.eql(m2)) 1 else 0;
}

pub fn intDecLe(a1: Obj, a2: Obj) u8 {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return if (scalarToInt64(a1) <= scalarToInt64(a2)) 1 else 0;
    }
    var m1 = intObjToManaged(a1);
    defer m1.deinit();
    var m2 = intObjToManaged(a2);
    defer m2.deinit();
    return if (m1.order(m2) != .gt) 1 else 0;
}

pub fn intDecLt(a1: Obj, a2: Obj) u8 {
    if (obj.isScalar(a1) and obj.isScalar(a2)) {
        return if (scalarToInt64(a1) < scalarToInt64(a2)) 1 else 0;
    }
    var m1 = intObjToManaged(a1);
    defer m1.deinit();
    var m2 = intObjToManaged(a2);
    defer m2.deinit();
    return if (m1.order(m2) == .lt) 1 else 0;
}

pub fn intDecNonneg(a: Obj) u8 {
    if (obj.isScalar(a)) {
        return if (scalarToInt64(a) >= 0) 1 else 0;
    }
    const mpz = obj.toMpz(a);
    return if (mpz.valuePtr().isPositive() or mpz.valuePtr().eqlZero()) 1 else 0;
}

/// Consumes non-negative Int `a` and returns owned Nat.
pub fn intToNat(a: Obj) Obj {
    if (obj.isScalar(a)) return a;
    const mpz = obj.toMpz(a);
    if (mpz.valuePtr().toInt(usize)) |u| {
        if (u <= max_small_nat) {
            rc.decRef(a);
            return obj.box(u);
        }
    } else |_| {}
    return a;
}

/// Borrowed Int `i` -> owned Nat `|i|`.
pub fn natAbs(i: Obj) Obj {
    if (intDecLt(i, obj.box(0)) != 0) {
        return intToNat(intNeg(i));
    }
    rc.inc(i);
    return intToNat(i);
}

// ---------------------------------------------------------------------------
// Conversions between Nat/Int and fixed-width integers (wrapping mod 2^N)
// ---------------------------------------------------------------------------

fn mpzLowU64Unsigned(m: *const Managed) u64 {
    if (m.eqlZero()) return 0;
    const c = m.toConst();
    if (c.limbs.len == 0) return 0;
    if (@sizeOf(std.math.big.Limb) == 8) {
        return @as(u64, c.limbs[0]);
    } else {
        const lo: u64 = c.limbs[0];
        const hi: u64 = if (c.limbs.len > 1) c.limbs[1] else 0;
        return lo | (hi << 32);
    }
}

fn mpzLowU64Signed(m: *const Managed) u64 {
    const mag = mpzLowU64Unsigned(m);
    if (m.isPositive() or m.eqlZero()) {
        return mag;
    } else {
        return 0 -% mag;
    }
}

pub fn uint8OfNat(a: Obj) u8 {
    return if (obj.isScalar(a)) @truncate(obj.unbox(a)) else @truncate(mpzLowU64Unsigned(obj.toMpz(a).valuePtr()));
}
pub fn uint8OfNatMk(a: Obj) u8 {
    const r = uint8OfNat(a);
    rc.dec(a);
    return r;
}

pub fn uint16OfNat(a: Obj) u16 {
    return if (obj.isScalar(a)) @truncate(obj.unbox(a)) else @truncate(mpzLowU64Unsigned(obj.toMpz(a).valuePtr()));
}
pub fn uint16OfNatMk(a: Obj) u16 {
    const r = uint16OfNat(a);
    rc.dec(a);
    return r;
}

pub fn uint32OfNat(a: Obj) u32 {
    return if (obj.isScalar(a)) @truncate(obj.unbox(a)) else @truncate(mpzLowU64Unsigned(obj.toMpz(a).valuePtr()));
}
pub fn uint32OfNatMk(a: Obj) u32 {
    const r = uint32OfNat(a);
    rc.dec(a);
    return r;
}

pub fn uint64OfNat(a: Obj) u64 {
    return if (obj.isScalar(a)) @as(u64, obj.unbox(a)) else mpzLowU64Unsigned(obj.toMpz(a).valuePtr());
}
pub fn uint64OfNatMk(a: Obj) u64 {
    const r = uint64OfNat(a);
    rc.dec(a);
    return r;
}

pub fn usizeOfNat(a: Obj) usize {
    return if (obj.isScalar(a)) obj.unbox(a) else @truncate(mpzLowU64Unsigned(obj.toMpz(a).valuePtr()));
}
pub fn usizeOfNatMk(a: Obj) usize {
    const r = usizeOfNat(a);
    rc.dec(a);
    return r;
}

pub fn int8OfInt(a: Obj) u8 {
    if (obj.isScalar(a)) return @truncate(@as(u64, @bitCast(scalarToInt64(a))));
    return @truncate(mpzLowU64Signed(obj.toMpz(a).valuePtr()));
}
pub fn int8OfNat(a: Obj) u8 {
    return uint8OfNat(a);
}

pub fn int16OfInt(a: Obj) u16 {
    if (obj.isScalar(a)) return @truncate(@as(u64, @bitCast(scalarToInt64(a))));
    return @truncate(mpzLowU64Signed(obj.toMpz(a).valuePtr()));
}
pub fn int16OfNat(a: Obj) u16 {
    return uint16OfNat(a);
}

pub fn int32OfInt(a: Obj) u32 {
    if (obj.isScalar(a)) return @truncate(@as(u64, @bitCast(scalarToInt64(a))));
    return @truncate(mpzLowU64Signed(obj.toMpz(a).valuePtr()));
}
pub fn int32OfNat(a: Obj) u32 {
    return uint32OfNat(a);
}

pub fn int64OfInt(a: Obj) u64 {
    if (obj.isScalar(a)) return @bitCast(scalarToInt64(a));
    return mpzLowU64Signed(obj.toMpz(a).valuePtr());
}
pub fn int64OfNat(a: Obj) u64 {
    return uint64OfNat(a);
}

pub fn isizeOfInt(a: Obj) usize {
    if (obj.isScalar(a)) return @truncate(@as(u64, @bitCast(scalarToInt64(a))));
    return @truncate(mpzLowU64Signed(obj.toMpz(a).valuePtr()));
}
pub fn isizeOfNat(a: Obj) usize {
    return usizeOfNat(a);
}

/// Helper to format a Nat Obj as decimal bytes into an allocated slice (caller frees).
pub fn natToDecimalAlloc(alloc: std.mem.Allocator, a: Obj) ![]u8 {
    if (obj.isScalar(a)) {
        return std.fmt.allocPrint(alloc, "{d}", .{obj.unbox(a)});
    }
    return obj.toMpz(a).valuePtr().toString(alloc, 10, .lower);
}
