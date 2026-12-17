const std = @import("std");
const obj = @import("object.zig");
const rc = @import("rc.zig");
const closure = @import("closure.zig");
const nat_int = @import("nat_int.zig");
const string = @import("string.zig");

const Obj = obj.Obj;

// ---------------------------------------------------------------------------
// Bool
// ---------------------------------------------------------------------------

pub inline fn strictOr(b1: u8, b2: u8) u8 {
    return if (b1 != 0 or b2 != 0) 1 else 0;
}
pub inline fn strictAnd(b1: u8, b2: u8) u8 {
    return if (b1 != 0 and b2 != 0) 1 else 0;
}
pub inline fn boolToUint8(a: u8) u8 {
    return a;
}
pub inline fn boolToUint16(a: u8) u16 {
    return @as(u16, a);
}
pub inline fn boolToUint32(a: u8) u32 {
    return @as(u32, a);
}
pub inline fn boolToUint64(a: u8) u64 {
    return @as(u64, a);
}
pub inline fn boolToUsize(a: u8) usize {
    return @as(usize, a);
}
pub inline fn boolToInt8(a: u8) u8 {
    return a;
}
pub inline fn boolToInt16(a: u8) u16 {
    return @as(u16, a);
}
pub inline fn boolToInt32(a: u8) u32 {
    return @as(u32, a);
}
pub inline fn boolToInt64(a: u8) u64 {
    return @as(u64, a);
}
pub inline fn boolToIsize(a: u8) usize {
    return @as(usize, a);
}

// ---------------------------------------------------------------------------
// Generic unsigned arithmetic helpers (wrapping, div/0 -> 0, mod/0 -> lhs)
// ---------------------------------------------------------------------------

fn UnsignedOps(comptime T: type) type {
    const ShiftT = std.math.Log2Int(T);
    const bit_count: T = @bitSizeOf(T);
    return struct {
        pub inline fn add(a: T, b: T) T {
            return a +% b;
        }
        pub inline fn sub(a: T, b: T) T {
            return a -% b;
        }
        pub inline fn mul(a: T, b: T) T {
            return a *% b;
        }
        pub inline fn div(a: T, b: T) T {
            return if (b == 0) 0 else a / b;
        }
        pub inline fn mod(a: T, b: T) T {
            return if (b == 0) a else a % b;
        }
        pub inline fn land(a: T, b: T) T {
            return a & b;
        }
        pub inline fn lor(a: T, b: T) T {
            return a | b;
        }
        pub inline fn lxor(a: T, b: T) T {
            return a ^ b;
        }
        pub inline fn shiftLeft(a: T, b: T) T {
            const s: ShiftT = @intCast(b % bit_count);
            return a << s;
        }
        pub inline fn shiftRight(a: T, b: T) T {
            const s: ShiftT = @intCast(b % bit_count);
            return a >> s;
        }
        pub inline fn complement(a: T) T {
            return ~a;
        }
        pub inline fn neg(a: T) T {
            return 0 -% a;
        }
        pub inline fn log2(a: T) T {
            if (a < 2) return 0;
            return @as(T, @bitSizeOf(T) - 1 - @clz(a));
        }
        pub inline fn decEq(a: T, b: T) u8 {
            return if (a == b) 1 else 0;
        }
        pub inline fn decLt(a: T, b: T) u8 {
            return if (a < b) 1 else 0;
        }
        pub inline fn decLe(a: T, b: T) u8 {
            return if (a <= b) 1 else 0;
        }
    };
}

pub const U8 = UnsignedOps(u8);
pub const U16 = UnsignedOps(u16);
pub const U32 = UnsignedOps(u32);
pub const U64 = UnsignedOps(u64);
pub const USz = UnsignedOps(usize);

// Unsigned <-> Nat / conversions
pub inline fn uint8ToNat(a: u8) Obj {
    return nat_int.usizeToNat(@as(usize, a));
}
pub inline fn uint16ToNat(a: u16) Obj {
    return nat_int.usizeToNat(@as(usize, a));
}
pub inline fn uint32ToNat(a: u32) Obj {
    return nat_int.usizeToNat(@as(usize, a));
}
pub inline fn uint64ToNat(a: u64) Obj {
    return nat_int.uint64ToNat(a);
}
pub inline fn usizeToNat(a: usize) Obj {
    return nat_int.usizeToNat(a);
}

pub inline fn uint8ToUint16(a: u8) u16 {
    return a;
}
pub inline fn uint8ToUint32(a: u8) u32 {
    return a;
}
pub inline fn uint8ToUint64(a: u8) u64 {
    return a;
}
pub inline fn uint8ToUsize(a: u8) usize {
    return a;
}

pub inline fn uint16ToUint8(a: u16) u8 {
    return @truncate(a);
}
pub inline fn uint16ToUint32(a: u16) u32 {
    return a;
}
pub inline fn uint16ToUint64(a: u16) u64 {
    return a;
}
pub inline fn uint16ToUsize(a: u16) usize {
    return a;
}

pub inline fn uint32ToUint8(a: u32) u8 {
    return @truncate(a);
}
pub inline fn uint32ToUint16(a: u32) u16 {
    return @truncate(a);
}
pub inline fn uint32ToUint64(a: u32) u64 {
    return a;
}
pub inline fn uint32ToUsize(a: u32) usize {
    return @intCast(a);
}

pub inline fn uint64ToUint8(a: u64) u8 {
    return @truncate(a);
}
pub inline fn uint64ToUint16(a: u64) u16 {
    return @truncate(a);
}
pub inline fn uint64ToUint32(a: u64) u32 {
    return @truncate(a);
}
pub inline fn uint64ToUsize(a: u64) usize {
    return @truncate(a);
}

pub inline fn usizeToUint8(a: usize) u8 {
    return @truncate(a);
}
pub inline fn usizeToUint16(a: usize) u16 {
    return @truncate(a);
}
pub inline fn usizeToUint32(a: usize) u32 {
    return @truncate(a);
}
pub inline fn usizeToUint64(a: usize) u64 {
    return @as(u64, a);
}

pub inline fn uint64MixHash(h_in: u64, k_in: u64) u64 {
    const m: u64 = 0xc6a4a7935bd1e995;
    var k = k_in *% m;
    k ^= k >> 47;
    k ^= m;
    var h = h_in ^ k;
    h *%= m;
    return h;
}

// ---------------------------------------------------------------------------
// Generic signed fixed-width arithmetic (represented as unsigned wire types in Lean IR)
// ---------------------------------------------------------------------------

fn SignedOps(comptime U: type, comptime S: type) type {
    const ShiftT = std.math.Log2Int(U);
    const bit_count: S = @bitSizeOf(S);
    return struct {
        pub inline fn neg(a: U) U {
            return 0 -% a;
        }
        pub inline fn add(a: U, b: U) U {
            return a +% b;
        }
        pub inline fn sub(a: U, b: U) U {
            return a -% b;
        }
        pub inline fn mul(a: U, b: U) U {
            return a *% b;
        }
        pub inline fn div(a: U, b: U) U {
            const lhs: S = @bitCast(a);
            const rhs: S = @bitCast(b);
            if (rhs == 0) return 0;
            if (lhs == std.math.minInt(S) and rhs == -1) return @bitCast(@as(S, std.math.minInt(S)));
            return @bitCast(@divTrunc(lhs, rhs));
        }
        pub inline fn mod(a: U, b: U) U {
            const lhs: S = @bitCast(a);
            const rhs: S = @bitCast(b);
            if (rhs == 0) return a;
            if (lhs == std.math.minInt(S) and rhs == -1) return 0;
            return @bitCast(@rem(lhs, rhs));
        }
        pub inline fn land(a: U, b: U) U {
            return a & b;
        }
        pub inline fn lor(a: U, b: U) U {
            return a | b;
        }
        pub inline fn lxor(a: U, b: U) U {
            return a ^ b;
        }
        pub inline fn shiftRight(a: U, b: U) U {
            const lhs: S = @bitCast(a);
            const rhs_s: S = @bitCast(b);
            const smod = @mod(rhs_s, bit_count);
            const sh: ShiftT = @intCast(smod);
            return @bitCast(lhs >> sh);
        }
        pub inline fn shiftLeft(a: U, b: U) U {
            const rhs_s: S = @bitCast(b);
            const smod = @mod(rhs_s, bit_count);
            const sh: ShiftT = @intCast(smod);
            return a << sh;
        }
        pub inline fn complement(a: U) U {
            return ~a;
        }
        pub inline fn abs(a: U) U {
            const s: S = @bitCast(a);
            return if (s < 0) (0 -% a) else a;
        }
        pub inline fn decEq(a: U, b: U) u8 {
            return if (a == b) 1 else 0;
        }
        pub inline fn decLt(a: U, b: U) u8 {
            const lhs: S = @bitCast(a);
            const rhs: S = @bitCast(b);
            return if (lhs < rhs) 1 else 0;
        }
        pub inline fn decLe(a: U, b: U) u8 {
            const lhs: S = @bitCast(a);
            const rhs: S = @bitCast(b);
            return if (lhs <= rhs) 1 else 0;
        }
    };
}

pub const I8 = SignedOps(u8, i8);
pub const I16 = SignedOps(u16, i16);
pub const I32 = SignedOps(u32, i32);
pub const I64 = SignedOps(u64, i64);
pub const ISz = SignedOps(usize, isize);

pub inline fn int8ToInt(a: u8) Obj {
    const s: i8 = @bitCast(a);
    return nat_int.int64ToInt(@as(i64, s));
}
pub inline fn int16ToInt(a: u16) Obj {
    const s: i16 = @bitCast(a);
    return nat_int.int64ToInt(@as(i64, s));
}
pub inline fn int32ToInt(a: u32) Obj {
    const s: i32 = @bitCast(a);
    return nat_int.int64ToInt(@as(i64, s));
}
pub inline fn int64ToIntSint(a: u64) Obj {
    const s: i64 = @bitCast(a);
    return nat_int.int64ToInt(s);
}
pub inline fn isizeToInt(a: usize) Obj {
    const s: isize = @bitCast(a);
    return nat_int.int64ToInt(@as(i64, s));
}

pub inline fn int8ToInt16(a: u8) u16 {
    const s: i8 = @bitCast(a);
    return @bitCast(@as(i16, s));
}
pub inline fn int8ToInt32(a: u8) u32 {
    const s: i8 = @bitCast(a);
    return @bitCast(@as(i32, s));
}
pub inline fn int8ToInt64(a: u8) u64 {
    const s: i8 = @bitCast(a);
    return @bitCast(@as(i64, s));
}
pub inline fn int8ToIsize(a: u8) usize {
    const s: i8 = @bitCast(a);
    return @bitCast(@as(isize, s));
}

pub inline fn int16ToInt8(a: u16) u8 {
    return @truncate(a);
}
pub inline fn int16ToInt32(a: u16) u32 {
    const s: i16 = @bitCast(a);
    return @bitCast(@as(i32, s));
}
pub inline fn int16ToInt64(a: u16) u64 {
    const s: i16 = @bitCast(a);
    return @bitCast(@as(i64, s));
}
pub inline fn int16ToIsize(a: u16) usize {
    const s: i16 = @bitCast(a);
    return @bitCast(@as(isize, s));
}

pub inline fn int32ToInt8(a: u32) u8 {
    return @truncate(a);
}
pub inline fn int32ToInt16(a: u32) u16 {
    return @truncate(a);
}
pub inline fn int32ToInt64(a: u32) u64 {
    const s: i32 = @bitCast(a);
    return @bitCast(@as(i64, s));
}
pub inline fn int32ToIsize(a: u32) usize {
    const s: i32 = @bitCast(a);
    return @bitCast(@as(isize, s));
}

pub inline fn int64ToInt8(a: u64) u8 {
    return @truncate(a);
}
pub inline fn int64ToInt16(a: u64) u16 {
    return @truncate(a);
}
pub inline fn int64ToInt32(a: u64) u32 {
    return @truncate(a);
}
pub inline fn int64ToIsize(a: u64) usize {
    const s: i64 = @bitCast(a);
    return @bitCast(@as(isize, @truncate(s)));
}

pub inline fn isizeToInt8(a: usize) u8 {
    return @truncate(a);
}
pub inline fn isizeToInt16(a: usize) u16 {
    return @truncate(a);
}
pub inline fn isizeToInt32(a: usize) u32 {
    return @truncate(a);
}
pub inline fn isizeToInt64(a: usize) u64 {
    const s: isize = @bitCast(a);
    return @bitCast(@as(i64, s));
}

// ---------------------------------------------------------------------------
// Float (f64) & Float32 (f32)
// ---------------------------------------------------------------------------

pub inline fn floatAdd(a: f64, b: f64) f64 {
    return a + b;
}
pub inline fn floatSub(a: f64, b: f64) f64 {
    return a - b;
}
pub inline fn floatMul(a: f64, b: f64) f64 {
    return a * b;
}
pub inline fn floatDiv(a: f64, b: f64) f64 {
    return a / b;
}
pub inline fn floatNegate(a: f64) f64 {
    return -a;
}
pub inline fn floatBeq(a: f64, b: f64) u8 {
    return if (a == b) 1 else 0;
}
pub inline fn floatDecLe(a: f64, b: f64) u8 {
    return if (a <= b) 1 else 0;
}
pub inline fn floatDecLt(a: f64, b: f64) u8 {
    return if (a < b) 1 else 0;
}
pub inline fn floatOfBits(u: u64) f64 {
    return @bitCast(u);
}
pub inline fn floatToBits(d: f64) u64 {
    // Canonicalize NaN to match Lean's single-NaN Float model (`0x7FF8000000000000`).
    if (std.math.isNan(d)) return 0x7FF8000000000000;
    return @bitCast(d);
}
pub inline fn floatIsNan(a: f64) u8 {
    return if (std.math.isNan(a)) 1 else 0;
}
pub inline fn floatIsFinite(a: f64) u8 {
    return if (std.math.isFinite(a)) 1 else 0;
}
pub inline fn floatIsInf(a: f64) u8 {
    return if (std.math.isInf(a)) 1 else 0;
}
pub inline fn floatToFloat32(a: f64) f32 {
    return @floatCast(a);
}
pub inline fn float32ToFloat(a: f32) f64 {
    return @floatCast(a);
}

pub inline fn floatToUint8(a: f64) u8 {
    return if (0.0 <= a) (if (a < 256.0) @intFromFloat(a) else std.math.maxInt(u8)) else 0;
}
pub inline fn floatToUint16(a: f64) u16 {
    return if (0.0 <= a) (if (a < 65536.0) @intFromFloat(a) else std.math.maxInt(u16)) else 0;
}
pub inline fn floatToUint32(a: f64) u32 {
    return if (0.0 <= a) (if (a < 4294967296.0) @intFromFloat(a) else std.math.maxInt(u32)) else 0;
}
pub inline fn floatToUint64(a: f64) u64 {
    return if (0.0 <= a) (if (a < 18446744073709551616.0) @intFromFloat(a) else std.math.maxInt(u64)) else 0;
}
pub inline fn floatToUsize(a: f64) usize {
    return if (@sizeOf(usize) == 8) @intCast(floatToUint64(a)) else @intCast(floatToUint32(a));
}
pub inline fn floatToInt8(a: f64) u8 {
    if (std.math.isNan(a)) return 0;
    const r: i8 = if (-129.0 < a) (if (a < 128.0) @intFromFloat(a) else std.math.maxInt(i8)) else std.math.minInt(i8);
    return @bitCast(r);
}
pub inline fn floatToInt16(a: f64) u16 {
    if (std.math.isNan(a)) return 0;
    const r: i16 = if (-32769.0 < a) (if (a < 32768.0) @intFromFloat(a) else std.math.maxInt(i16)) else std.math.minInt(i16);
    return @bitCast(r);
}
pub inline fn floatToInt32(a: f64) u32 {
    if (std.math.isNan(a)) return 0;
    const r: i32 = if (-2147483649.0 < a) (if (a < 2147483648.0) @intFromFloat(a) else std.math.maxInt(i32)) else std.math.minInt(i32);
    return @bitCast(r);
}
pub inline fn floatToInt64(a: f64) u64 {
    if (std.math.isNan(a)) return 0;
    const r: i64 = if (-9223372036854775809.0 < a) (if (a < 9223372036854775808.0) @intFromFloat(a) else std.math.maxInt(i64)) else std.math.minInt(i64);
    return @bitCast(r);
}
pub inline fn floatToIsize(a: f64) usize {
    return if (@sizeOf(usize) == 8) @intCast(floatToInt64(a)) else @intCast(floatToInt32(a));
}

pub inline fn uint8ToFloat(a: u8) f64 {
    return @floatFromInt(a);
}
pub inline fn uint16ToFloat(a: u16) f64 {
    return @floatFromInt(a);
}
pub inline fn uint32ToFloat(a: u32) f64 {
    return @floatFromInt(a);
}
pub inline fn uint64ToFloat(a: u64) f64 {
    return @floatFromInt(a);
}
pub inline fn usizeToFloat(a: usize) f64 {
    return @floatFromInt(a);
}
pub inline fn int8ToFloat(a: u8) f64 {
    return @floatFromInt(@as(i8, @bitCast(a)));
}
pub inline fn int16ToFloat(a: u16) f64 {
    return @floatFromInt(@as(i16, @bitCast(a)));
}
pub inline fn int32ToFloat(a: u32) f64 {
    return @floatFromInt(@as(i32, @bitCast(a)));
}
pub inline fn int64ToFloat(a: u64) f64 {
    return @floatFromInt(@as(i64, @bitCast(a)));
}
pub inline fn isizeToFloat(a: usize) f64 {
    return @floatFromInt(@as(isize, @bitCast(a)));
}

/// Exact IEEE-754 `%f` formatter (6 fractional digits, round-half-even, arbitrary magnitude)
/// matching C `snprintf("%f", a)` used by Lean 4 without any libc dependency.
pub fn floatToString(a: f64) Obj {
    const bits: u64 = @bitCast(a);
    const neg: bool = (bits >> 63) != 0;
    const exp_bits: u11 = @truncate(bits >> 52);
    const frac_bits: u52 = @truncate(bits);

    if (exp_bits == 0x7FF) {
        if (frac_bits != 0) return string.mkStringUnchecked("NaN", 3);
        return if (neg) string.mkStringUnchecked("-inf", 4) else string.mkStringUnchecked("inf", 3);
    }
    if (exp_bits == 0 and frac_bits == 0) {
        return if (neg) string.mkStringUnchecked("-0.000000", 9) else string.mkStringUnchecked("0.000000", 8);
    }

    const sig: u64 = if (exp_bits == 0) @as(u64, frac_bits) else ((@as(u64, 1) << 52) | @as(u64, frac_bits));
    const e2: i32 = if (exp_bits == 0) -1074 else @as(i32, exp_bits) - 1075;

    const alloc = obj.getAllocator();
    var heap_digits: ?[]u8 = null;
    defer if (heap_digits) |hd| alloc.free(hd);
    var small_buf: [64]u8 = undefined;

    const digits: []const u8 = if (e2 >= 0) blk: {
        var m = std.math.big.int.Managed.initSet(alloc, @as(u128, sig) * 1_000_000) catch obj.panicOom();
        defer m.deinit();
        if (e2 > 0) {
            m.shiftLeft(&m, @intCast(e2)) catch obj.panicOom();
        }
        const s = m.toString(alloc, 10, .lower) catch obj.panicOom();
        heap_digits = s;
        break :blk s;
    } else blk: {
        const shift: usize = @intCast(-e2);
        const num: u128 = @as(u128, sig) * 1_000_000;
        var q: u128 = 0;
        if (shift < 74) {
            q = num >> @intCast(shift);
            const mask: u128 = (@as(u128, 1) << @intCast(shift)) - 1;
            const rem: u128 = num & mask;
            const half: u128 = @as(u128, 1) << @intCast(shift - 1);
            if (rem > half or (rem == half and (q & 1) == 1)) {
                q += 1;
            }
        }
        break :blk std.fmt.bufPrint(&small_buf, "{d}", .{q}) catch obj.panicInternal("float formatting overflow");
    };

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);
    if (neg) out.append(alloc, '-') catch obj.panicOom();
    if (digits.len <= 6) {
        out.appendSlice(alloc, "0.") catch obj.panicOom();
        var pad: usize = 6 - digits.len;
        while (pad > 0) : (pad -= 1) {
            out.append(alloc, '0') catch obj.panicOom();
        }
        out.appendSlice(alloc, digits) catch obj.panicOom();
    } else {
        const int_len = digits.len - 6;
        out.appendSlice(alloc, digits[0..int_len]) catch obj.panicOom();
        out.append(alloc, '.') catch obj.panicOom();
        out.appendSlice(alloc, digits[int_len..]) catch obj.panicOom();
    }
    return string.mkStringUnchecked(out.items, out.items.len);
}

pub fn floatScaleb(a: f64, b_obj: Obj) f64 {
    const exp: i32 = if (obj.isScalar(b_obj))
        @intCast(std.math.clamp(nat_int.scalarToInt64(b_obj), -2048, 2048))
    else if (nat_int.intDecNonneg(b_obj) != 0)
        2048
    else
        -2048;
    return std.math.ldexp(a, exp);
}

pub fn floatFrexp(a: f64) Obj {
    const r = std.math.frexp(a);
    const pair = obj.allocCtor(0, 2, 0);
    obj.ctorSet(pair, 0, obj.boxFloat(r.significand));
    obj.ctorSet(pair, 1, nat_int.int64ToInt(r.exponent));
    return pair;
}

pub inline fn floatSin(a: f64) f64 {
    return @sin(a);
}
pub inline fn floatCos(a: f64) f64 {
    return @cos(a);
}
pub inline fn floatTan(a: f64) f64 {
    return std.math.tan(a);
}
pub inline fn floatAsin(a: f64) f64 {
    return std.math.asin(a);
}
pub inline fn floatAcos(a: f64) f64 {
    return std.math.acos(a);
}
pub inline fn floatAtan(a: f64) f64 {
    return std.math.atan(a);
}
pub inline fn floatAtan2(y: f64, x: f64) f64 {
    return std.math.atan2(y, x);
}
pub inline fn floatSinh(a: f64) f64 {
    return std.math.sinh(a);
}
pub inline fn floatCosh(a: f64) f64 {
    return std.math.cosh(a);
}
pub inline fn floatTanh(a: f64) f64 {
    return std.math.tanh(a);
}
pub inline fn floatAsinh(a: f64) f64 {
    return std.math.asinh(a);
}
pub inline fn floatAcosh(a: f64) f64 {
    return std.math.acosh(a);
}
pub inline fn floatAtanh(a: f64) f64 {
    return std.math.atanh(a);
}
pub inline fn floatExp(a: f64) f64 {
    return @exp(a);
}
pub inline fn floatExp2(a: f64) f64 {
    return @exp2(a);
}
pub inline fn floatLog(a: f64) f64 {
    return @log(a);
}
pub inline fn floatLog2(a: f64) f64 {
    return @log2(a);
}
pub inline fn floatLog10(a: f64) f64 {
    return @log10(a);
}
pub inline fn floatPow(a: f64, b: f64) f64 {
    return std.math.pow(f64, a, b);
}
pub inline fn floatSqrt(a: f64) f64 {
    return @sqrt(a);
}
pub inline fn floatCbrt(a: f64) f64 {
    return std.math.cbrt(a);
}
pub inline fn floatFloor(a: f64) f64 {
    return @floor(a);
}
pub inline fn floatCeil(a: f64) f64 {
    return @ceil(a);
}
pub inline fn floatRound(a: f64) f64 {
    return @round(a);
}
pub inline fn floatAbs(a: f64) f64 {
    return @abs(a);
}

// Float32
pub inline fn float32Add(a: f32, b: f32) f32 {
    return a + b;
}
pub inline fn float32Sub(a: f32, b: f32) f32 {
    return a - b;
}
pub inline fn float32Mul(a: f32, b: f32) f32 {
    return a * b;
}
pub inline fn float32Div(a: f32, b: f32) f32 {
    return a / b;
}
pub inline fn float32Negate(a: f32) f32 {
    return -a;
}
pub inline fn float32Beq(a: f32, b: f32) u8 {
    return if (a == b) 1 else 0;
}
pub inline fn float32DecLe(a: f32, b: f32) u8 {
    return if (a <= b) 1 else 0;
}
pub inline fn float32DecLt(a: f32, b: f32) u8 {
    return if (a < b) 1 else 0;
}
pub inline fn float32OfBits(u: u32) f32 {
    return @bitCast(u);
}
pub inline fn float32ToBits(d: f32) u32 {
    // Canonicalize NaN to match Lean's single-NaN Float32 model (`0x7FC00000`).
    if (std.math.isNan(d)) return 0x7FC00000;
    return @bitCast(d);
}
pub inline fn float32IsNan(a: f32) u8 {
    return if (std.math.isNan(a)) 1 else 0;
}
pub inline fn float32IsFinite(a: f32) u8 {
    return if (std.math.isFinite(a)) 1 else 0;
}
pub inline fn float32IsInf(a: f32) u8 {
    return if (std.math.isInf(a)) 1 else 0;
}
pub inline fn float32ToUint8(a: f32) u8 {
    return floatToUint8(@floatCast(a));
}
pub inline fn float32ToUint16(a: f32) u16 {
    return floatToUint16(@floatCast(a));
}
pub inline fn float32ToUint32(a: f32) u32 {
    return floatToUint32(@floatCast(a));
}
pub inline fn float32ToUint64(a: f32) u64 {
    return floatToUint64(@floatCast(a));
}
pub inline fn float32ToUsize(a: f32) usize {
    return floatToUsize(@floatCast(a));
}
pub inline fn float32ToInt8(a: f32) u8 {
    return floatToInt8(@floatCast(a));
}
pub inline fn float32ToInt16(a: f32) u16 {
    return floatToInt16(@floatCast(a));
}
pub inline fn float32ToInt32(a: f32) u32 {
    return floatToInt32(@floatCast(a));
}
pub inline fn float32ToInt64(a: f32) u64 {
    return floatToInt64(@floatCast(a));
}
pub inline fn float32ToIsize(a: f32) usize {
    return floatToIsize(@floatCast(a));
}
pub inline fn uint8ToFloat32(a: u8) f32 {
    return @floatFromInt(a);
}
pub inline fn uint16ToFloat32(a: u16) f32 {
    return @floatFromInt(a);
}
pub inline fn uint32ToFloat32(a: u32) f32 {
    return @floatFromInt(a);
}
pub inline fn uint64ToFloat32(a: u64) f32 {
    return @floatFromInt(a);
}
pub inline fn usizeToFloat32(a: usize) f32 {
    return @floatFromInt(a);
}
pub inline fn int8ToFloat32(a: u8) f32 {
    return @floatFromInt(@as(i8, @bitCast(a)));
}
pub inline fn int16ToFloat32(a: u16) f32 {
    return @floatFromInt(@as(i16, @bitCast(a)));
}
pub inline fn int32ToFloat32(a: u32) f32 {
    return @floatFromInt(@as(i32, @bitCast(a)));
}
pub inline fn int64ToFloat32(a: u64) f32 {
    return @floatFromInt(@as(i64, @bitCast(a)));
}
pub inline fn isizeToFloat32(a: usize) f32 {
    return @floatFromInt(@as(isize, @bitCast(a)));
}
pub fn float32ToString(a: f32) Obj {
    return floatToString(@floatCast(a));
}
pub fn float32Scaleb(a: f32, b_obj: Obj) f32 {
    return @floatCast(floatScaleb(@floatCast(a), b_obj));
}
pub fn float32Frexp(a: f32) Obj {
    const r = std.math.frexp(a);
    const pair = obj.allocCtor(0, 2, 0);
    obj.ctorSet(pair, 0, obj.boxFloat32(r.significand));
    obj.ctorSet(pair, 1, nat_int.int64ToInt(r.exponent));
    return pair;
}
pub inline fn float32Sin(a: f32) f32 {
    return @sin(a);
}
pub inline fn float32Cos(a: f32) f32 {
    return @cos(a);
}
pub inline fn float32Tan(a: f32) f32 {
    return std.math.tan(a);
}
pub inline fn float32Asin(a: f32) f32 {
    return std.math.asin(a);
}
pub inline fn float32Acos(a: f32) f32 {
    return std.math.acos(a);
}
pub inline fn float32Atan(a: f32) f32 {
    return std.math.atan(a);
}
pub inline fn float32Atan2(y: f32, x: f32) f32 {
    return std.math.atan2(y, x);
}
pub inline fn float32Sinh(a: f32) f32 {
    return std.math.sinh(a);
}
pub inline fn float32Cosh(a: f32) f32 {
    return std.math.cosh(a);
}
pub inline fn float32Tanh(a: f32) f32 {
    return std.math.tanh(a);
}
pub inline fn float32Asinh(a: f32) f32 {
    return std.math.asinh(a);
}
pub inline fn float32Acosh(a: f32) f32 {
    return std.math.acosh(a);
}
pub inline fn float32Atanh(a: f32) f32 {
    return std.math.atanh(a);
}
pub inline fn float32Exp(a: f32) f32 {
    return @exp(a);
}
pub inline fn float32Exp2(a: f32) f32 {
    return @exp2(a);
}
pub inline fn float32Log(a: f32) f32 {
    return @log(a);
}
pub inline fn float32Log2(a: f32) f32 {
    return @log2(a);
}
pub inline fn float32Log10(a: f32) f32 {
    return @log10(a);
}
pub inline fn float32Pow(a: f32, b: f32) f32 {
    return std.math.pow(f32, a, b);
}
pub inline fn float32Sqrt(a: f32) f32 {
    return @sqrt(a);
}
pub inline fn float32Cbrt(a: f32) f32 {
    return std.math.cbrt(a);
}
pub inline fn float32Floor(a: f32) f32 {
    return @floor(a);
}
pub inline fn float32Ceil(a: f32) f32 {
    return @ceil(a);
}
pub inline fn float32Round(a: f32) f32 {
    return @round(a);
}
pub inline fn float32Abs(a: f32) f32 {
    return @abs(a);
}

// ---------------------------------------------------------------------------
// Name, HashMap/HashSet, Panic, Dbg, Runtime Metadata
// ---------------------------------------------------------------------------

pub inline fn ptrAddr(a: Obj) usize {
    return @intFromEnum(a);
}

pub inline fn nameHash(n: Obj) u64 {
    if (obj.isScalar(n)) return 1723;
    return obj.ctorGetUint64(n, @sizeOf(Obj) * 2);
}

pub fn nameEq(n1_in: Obj, n2_in: Obj) u8 {
    var n1 = n1_in;
    var n2 = n2_in;
    while (true) {
        if (n1 == n2) return 1;
        if (obj.isScalar(n1) or obj.isScalar(n2)) return 0;
        if (nameHash(n1) != nameHash(n2)) return 0;
        const t1 = obj.ptrTag(n1);
        const t2 = obj.ptrTag(n2);
        if (t1 != t2) return 0;
        if (t1 == 1) {
            // Name.str pre s
            if (string.stringDecEq(obj.ctorGet(n1, 1), obj.ctorGet(n2, 1)) == 0) return 0;
        } else {
            // Name.num pre i
            if (nat_int.natDecEq(obj.ctorGet(n1, 1), obj.ctorGet(n2, 1)) == 0) return 0;
        }
        n1 = obj.ctorGet(n1, 0);
        n2 = obj.ctorGet(n2, 0);
    }
}

pub inline fn hashmapMkIdx(sz: Obj, hash: u64) usize {
    return @truncate(hash & (@as(u64, obj.unbox(sz)) -% 1));
}

pub inline fn hashsetMkIdx(sz: Obj, hash: u64) usize {
    return hashmapMkIdx(sz, hash);
}

pub fn panicFn(default_val: Obj, msg_obj: Obj) Obj {
    if (obj.g_panic_messages) {
        obj.writeStderr(string.stringBytes(msg_obj));
        obj.writeStderr("\n");
    }
    rc.dec(msg_obj);
    if (obj.g_exit_on_panic) {
        obj.panicInternal("panic_fn abort");
    }
    return default_val;
}

pub fn panicFnBorrowed(default_val: Obj, msg_obj: Obj) Obj {
    rc.inc(default_val);
    return panicFn(default_val, msg_obj);
}

pub fn leanSorry(abort_flag: u8) Obj {
    if (abort_flag != 0) {
        obj.panicInternal("reached `sorry`");
    }
    return obj.box(0);
}

pub fn dbgTrace(s_obj: Obj, fn_obj: Obj) Obj {
    obj.writeStderr(string.stringBytes(s_obj));
    obj.writeStderr("\n");
    rc.dec(s_obj);
    return closure.apply1(fn_obj, obj.box(0));
}

pub fn dbgTraceIfShared(s_obj: Obj, a: Obj) Obj {
    if (!obj.isScalar(a) and !rc.isExclusive(a)) {
        obj.writeStderr("shared RC ");
        obj.writeStderr(string.stringBytes(s_obj));
        obj.writeStderr("\n");
    }
    return a;
}

pub fn dbgStackTrace(fn_obj: Obj) Obj {
    return closure.apply1(fn_obj, obj.box(0));
}

pub inline fn getMaxCtorFields(_: Obj) Obj {
    return obj.box(obj.max_ctor_fields);
}
pub inline fn getMaxCtorScalarsSize(_: Obj) Obj {
    return obj.box(obj.max_ctor_scalars_size);
}
pub inline fn getUsizeSize(_: Obj) Obj {
    return obj.box(@sizeOf(usize));
}
pub inline fn getMaxCtorTag(_: Obj) Obj {
    return obj.box(obj.max_ctor_tag);
}
pub inline fn versionGetMajor(_: Obj) Obj {
    return obj.box(4);
}
pub inline fn versionGetMinor(_: Obj) Obj {
    return obj.box(35);
}
pub inline fn versionGetPatch(_: Obj) Obj {
    return obj.box(0);
}
pub inline fn versionGetIsRelease(_: Obj) u8 {
    return 1;
}
pub fn versionGetSpecialDesc(_: Obj) Obj {
    return string.mkStringUnchecked("lean2zig", 8);
}
pub inline fn internalIsStage0(_: Obj) u8 {
    return 0;
}
pub inline fn internalHasLlvmBackend(_: Obj) u8 {
    return 0;
}
pub inline fn runtimeHold(_: Obj) Obj {
    return obj.box(0);
}
pub inline fn runtimeForget(a: Obj) Obj {
    rc.dec(a);
    return obj.box(0);
}
pub inline fn runtimeMarkPersistent(a: Obj) Obj {
    rc.markPersistent(a);
    return a;
}
pub inline fn runtimeMarkMultiThreaded(a: Obj) Obj {
    rc.markMultiThreaded(a);
    return a;
}
pub inline fn charDefaultValue() u32 {
    return 'A';
}
