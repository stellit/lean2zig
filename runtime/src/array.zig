const std = @import("std");
const obj = @import("object.zig");
const rc = @import("rc.zig");
const string = @import("string.zig");
const scalar = @import("scalar.zig");

const Obj = obj.Obj;

// ---------------------------------------------------------------------------
// Object Arrays (`Array α`, tag_array = 246)
// ---------------------------------------------------------------------------

pub fn allocArray(size: usize, capacity: usize) Obj {
    const cap = @max(capacity, size);
    const data_bytes = std.math.mul(usize, cap, @sizeOf(Obj)) catch obj.panicOverflow();
    const total = std.math.add(usize, @sizeOf(obj.ArrayObject), data_bytes) catch obj.panicOverflow();
    const hdr = obj.allocRaw(total);
    hdr.* = .{
        .rc = 1,
        .cs_sz = 0,
        .other = 0,
        .tag = obj.tag_array,
    };
    const arr: *obj.ArrayObject = @ptrCast(@alignCast(hdr));
    arr.size = size;
    arr.capacity = cap;
    return obj.fromPtr(hdr);
}

pub inline fn arraySizeRaw(a: Obj) usize {
    return obj.toArray(a).size;
}

/// Consumes `a`, returns boxed size (matches `lean_array_sz`).
pub fn arraySz(a: Obj) Obj {
    const r = obj.box(arraySizeRaw(a));
    rc.decRef(a);
    return r;
}

/// Borrows `a`, returns boxed size (matches `lean_array_get_size`).
pub inline fn arrayGetSize(a: Obj) Obj {
    return obj.box(arraySizeRaw(a));
}

pub fn mkEmptyArray() Obj {
    return allocArray(0, 0);
}

pub fn mkEmptyArrayWithCapacity(cap_obj: Obj) Obj {
    if (!obj.isScalar(cap_obj)) obj.panicOom();
    return allocArray(0, obj.unbox(cap_obj));
}

/// Consumes `n` and `v`, returns owned Array of length `n` filled with `v`.
pub fn mkArray(n_obj: Obj, v: Obj) Obj {
    if (!obj.isScalar(n_obj)) obj.panicOom();
    const n = obj.unbox(n_obj);
    const arr_obj = allocArray(n, n);
    const data = obj.toArray(arr_obj).dataPtr();
    if (n == 0) {
        rc.dec(v);
        return arr_obj;
    }
    if (n > 1) rc.incN(v, n - 1);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        data[i] = v;
    }
    return arr_obj;
}

pub fn arrayUget(a: Obj, i: usize) Obj {
    const r = obj.toArray(a).dataPtr()[i];
    rc.inc(r);
    return r;
}

pub inline fn arrayUgetBorrowed(a: Obj, i: usize) Obj {
    return obj.toArray(a).dataPtr()[i];
}

pub fn arrayFget(a: Obj, i_obj: Obj) Obj {
    return arrayUget(a, obj.unbox(i_obj));
}

pub inline fn arrayFgetBorrowed(a: Obj, i_obj: Obj) Obj {
    return arrayUgetBorrowed(a, obj.unbox(i_obj));
}

pub fn arrayGetPanic(def_val: Obj) Obj {
    return scalar.panicFn(def_val, string.mkStringUnchecked("Error: index out of bounds", 26));
}

pub fn arraySetPanic(a: Obj, v: Obj) Obj {
    rc.dec(v);
    return scalar.panicFn(a, string.mkStringUnchecked("Error: index out of bounds", 26));
}

pub fn arrayGet(def_val: Obj, a: Obj, i_obj: Obj) Obj {
    if (obj.isScalar(i_obj)) {
        const idx = obj.unbox(i_obj);
        if (idx < arraySizeRaw(a)) {
            return arrayUget(a, idx);
        }
    }
    rc.inc(def_val);
    return arrayGetPanic(def_val);
}

pub fn arrayGetBorrowed(def_val: Obj, a: Obj, i_obj: Obj) Obj {
    if (obj.isScalar(i_obj)) {
        const idx = obj.unbox(i_obj);
        if (idx < arraySizeRaw(a)) {
            return arrayUgetBorrowed(a, idx);
        }
    }
    // Matches `lean.h`: increment `def_val` before passing through `arrayGetPanic` so
    // dynamically-allocated `Inhabited` defaults cannot be freed while the borrowed result is live.
    rc.inc(def_val);
    return arrayGetPanic(def_val);
}

pub fn copyExpandArray(a_obj: Obj, expand: bool) Obj {
    const a = obj.toArray(a_obj);
    const old_cap = a.capacity;
    const new_cap = if (!expand)
        old_cap
    else if (old_cap == 0)
        1
    else
        std.math.mul(usize, old_cap, 2) catch obj.panicOverflow();
    const r_obj = allocArray(a.size, new_cap);
    const src = a.dataPtr();
    const dst = obj.toArray(r_obj).dataPtr();
    if (rc.isExclusive(a_obj)) {
        // Move elements directly when exclusive and only expanding capacity.
        if (a.size > 0) @memcpy(dst[0..a.size], src[0..a.size]);
        obj.freeRaw(obj.toPtr(a_obj), obj.objectAllocByteSize(obj.toPtr(a_obj)));
    } else {
        var i: usize = 0;
        while (i < a.size) : (i += 1) {
            const elem = src[i];
            rc.inc(elem);
            dst[i] = elem;
        }
        rc.decRef(a_obj);
    }
    return r_obj;
}

pub fn ensureExclusiveArray(a_obj: Obj) Obj {
    if (rc.isExclusive(a_obj)) return a_obj;
    return copyExpandArray(a_obj, false);
}

pub fn arrayMarkLinear(a_obj: Obj) Obj {
    const r = ensureExclusiveArray(a_obj);
    obj.toPtr(r).other |= obj.linear_mark_mask;
    return r;
}

pub fn arrayPropagateMark(src: Obj, dst: Obj) Obj {
    if ((obj.toPtr(src).other & obj.linear_mark_mask) == 0) return dst;
    return arrayMarkLinear(dst);
}

pub fn arrayUset(a_obj: Obj, i: usize, v: Obj) Obj {
    const r = ensureExclusiveArray(a_obj);
    const data = obj.toArray(r).dataPtr();
    rc.dec(data[i]);
    data[i] = v;
    return r;
}

pub fn arrayFset(a_obj: Obj, i_obj: Obj, v: Obj) Obj {
    return arrayUset(a_obj, obj.unbox(i_obj), v);
}

pub fn arraySet(a_obj: Obj, i_obj: Obj, v: Obj) Obj {
    if (obj.isScalar(i_obj)) {
        const idx = obj.unbox(i_obj);
        if (idx < arraySizeRaw(a_obj)) {
            return arrayUset(a_obj, idx, v);
        }
    }
    return arraySetPanic(a_obj, v);
}

pub fn arrayPush(a_obj: Obj, v: Obj) Obj {
    const a_cur = obj.toArray(a_obj);
    var r_obj = a_obj;
    if (rc.isExclusive(a_obj)) {
        if (a_cur.size >= a_cur.capacity) {
            r_obj = copyExpandArray(a_obj, true);
        }
    } else {
        r_obj = copyExpandArray(a_obj, a_cur.size >= a_cur.capacity);
    }
    const r = obj.toArray(r_obj);
    r.dataPtr()[r.size] = v;
    r.size += 1;
    return r_obj;
}

pub fn arrayPop(a_obj: Obj) Obj {
    const r_obj = ensureExclusiveArray(a_obj);
    const r = obj.toArray(r_obj);
    if (r.size == 0) return r_obj;
    r.size -= 1;
    rc.dec(r.dataPtr()[r.size]);
    return r_obj;
}

pub fn arrayUswap(a_obj: Obj, i: usize, j: usize) Obj {
    const r_obj = ensureExclusiveArray(a_obj);
    const data = obj.toArray(r_obj).dataPtr();
    const tmp = data[i];
    data[i] = data[j];
    data[j] = tmp;
    return r_obj;
}

pub fn arrayFswap(a_obj: Obj, i_obj: Obj, j_obj: Obj) Obj {
    return arrayUswap(a_obj, obj.unbox(i_obj), obj.unbox(j_obj));
}

pub fn arraySwap(a_obj: Obj, i_obj: Obj, j_obj: Obj) Obj {
    if (!obj.isScalar(i_obj) or !obj.isScalar(j_obj)) return a_obj;
    const ui = obj.unbox(i_obj);
    const uj = obj.unbox(j_obj);
    const sz = arraySizeRaw(a_obj);
    if (ui >= sz or uj >= sz) return a_obj;
    return arrayUswap(a_obj, ui, uj);
}

/// Consumes `l : List α` -> owned `Array α` (matches `lean_array_mk`).
pub fn arrayMk(l_obj: Obj) Obj {
    var count: usize = 0;
    var cur = l_obj;
    while (!obj.isScalar(cur)) {
        count += 1;
        cur = obj.ctorGet(cur, 1);
    }
    const arr_obj = allocArray(count, count);
    const data = obj.toArray(arr_obj).dataPtr();
    cur = l_obj;
    var i: usize = 0;
    while (!obj.isScalar(cur)) : (i += 1) {
        const elem = obj.ctorGet(cur, 0);
        rc.inc(elem);
        data[i] = elem;
        cur = obj.ctorGet(cur, 1);
    }
    rc.dec(l_obj);
    return arr_obj;
}

/// Consumes `a : Array α` -> owned `List α` (matches `lean_array_data`).
pub fn arrayData(a_obj: Obj) Obj {
    const a = obj.toArray(a_obj);
    const data = a.dataPtr();
    var list: Obj = obj.box(0); // List.nil
    var i: usize = a.size;
    while (i > 0) {
        i -= 1;
        const elem = data[i];
        rc.inc(elem);
        const node = obj.allocCtor(1, 2, 0);
        obj.ctorSet(node, 0, elem);
        obj.ctorSet(node, 1, list);
        list = node;
    }
    rc.decRef(a_obj);
    return list;
}

// ---------------------------------------------------------------------------
// Scalar Arrays (`ByteArray` & `FloatArray`, tag_sarray = 248)
// ---------------------------------------------------------------------------

pub fn allocSArray(elem_size: u8, size: usize, capacity: usize) Obj {
    std.debug.assert(elem_size < obj.linear_mark_mask);
    const cap = @max(capacity, size);
    const data_bytes = std.math.mul(usize, @as(usize, elem_size), cap) catch obj.panicOverflow();
    const total = std.math.add(usize, @sizeOf(obj.SArrayObject), data_bytes) catch obj.panicOverflow();
    const hdr = obj.allocRaw(total);
    hdr.* = .{
        .rc = 1,
        .cs_sz = 0,
        .other = elem_size,
        .tag = obj.tag_sarray,
    };
    const sarr: *obj.SArrayObject = @ptrCast(@alignCast(hdr));
    sarr.size = size;
    sarr.capacity = cap;
    return obj.fromPtr(hdr);
}

pub inline fn sarrayElemSize(o: Obj) u8 {
    return obj.toPtr(o).other & ~obj.linear_mark_mask;
}

pub inline fn sarraySizeRaw(o: Obj) usize {
    return obj.toSArray(o).size;
}

pub fn sarraySize(o: Obj) Obj {
    return obj.box(sarraySizeRaw(o));
}

pub fn copySArray(a_obj: Obj, cap: usize) Obj {
    const a = obj.toSArray(a_obj);
    const esz = sarrayElemSize(a_obj);
    const new_cap = @max(cap, a.size);
    const r_obj = allocSArray(esz, a.size, new_cap);
    const byte_len = a.size * @as(usize, esz);
    if (byte_len > 0) {
        @memcpy(obj.toSArray(r_obj).dataPtr()[0..byte_len], a.dataPtr()[0..byte_len]);
    }
    rc.decRef(a_obj);
    return r_obj;
}

pub fn sarrayEnsureExclusive(a_obj: Obj) Obj {
    if (rc.isExclusive(a_obj)) return a_obj;
    return copySArray(a_obj, obj.toSArray(a_obj).capacity);
}

pub fn sarrayMarkLinear(a_obj: Obj) Obj {
    const r = sarrayEnsureExclusive(a_obj);
    obj.toPtr(r).other |= obj.linear_mark_mask;
    return r;
}

pub fn sarrayPropagateMark(src: Obj, dst: Obj) Obj {
    if ((obj.toPtr(src).other & obj.linear_mark_mask) == 0) return dst;
    return sarrayMarkLinear(dst);
}

pub fn sarrayDecEq(a1_obj: Obj, a2_obj: Obj) u8 {
    if (a1_obj == a2_obj) return 1;
    const a1 = obj.toSArray(a1_obj);
    const a2 = obj.toSArray(a2_obj);
    if (a1.size != a2.size) return 0;
    const esz: usize = sarrayElemSize(a1_obj);
    const byte_len = a1.size * esz;
    return if (std.mem.eql(u8, a1.dataPtr()[0..byte_len], a2.dataPtr()[0..byte_len])) 1 else 0;
}

// --- ByteArray ---

pub fn mkEmptyByteArray(cap_obj: Obj) Obj {
    if (!obj.isScalar(cap_obj)) obj.panicOom();
    return allocSArray(1, 0, obj.unbox(cap_obj));
}

pub inline fn byteArraySize(a: Obj) Obj {
    return obj.box(sarraySizeRaw(a));
}

pub inline fn byteArrayUget(a: Obj, i: usize) u8 {
    return obj.toSArray(a).dataPtr()[i];
}

pub inline fn byteArrayFget(a: Obj, i_obj: Obj) u8 {
    return byteArrayUget(a, obj.unbox(i_obj));
}

pub fn byteArrayGet(a: Obj, i_obj: Obj) u8 {
    if (obj.isScalar(i_obj)) {
        const idx = obj.unbox(i_obj);
        if (idx < sarraySizeRaw(a)) return byteArrayUget(a, idx);
    }
    return 0;
}

pub fn byteArrayPush(a_obj: Obj, b: u8) Obj {
    const a = obj.toSArray(a_obj);
    var r_obj = a_obj;
    if (!rc.isExclusive(a_obj) or a.size >= a.capacity) {
        const new_cap = if (a.capacity == 0) 1 else a.capacity * 2;
        r_obj = copySArray(a_obj, @max(new_cap, a.size + 1));
    }
    const r = obj.toSArray(r_obj);
    r.dataPtr()[r.size] = b;
    r.size += 1;
    return r_obj;
}

pub fn byteArrayUset(a_obj: Obj, i: usize, b: u8) Obj {
    const r = sarrayEnsureExclusive(a_obj);
    obj.toSArray(r).dataPtr()[i] = b;
    return r;
}

pub fn byteArrayFset(a_obj: Obj, i_obj: Obj, b: u8) Obj {
    return byteArrayUset(a_obj, obj.unbox(i_obj), b);
}

pub fn byteArraySet(a_obj: Obj, i_obj: Obj, b: u8) Obj {
    if (obj.isScalar(i_obj)) {
        const idx = obj.unbox(i_obj);
        if (idx < sarraySizeRaw(a_obj)) return byteArrayUset(a_obj, idx, b);
    }
    return a_obj;
}

/// Consumes `a : Array UInt8` -> owned `ByteArray`.
pub fn byteArrayMk(a_obj: Obj) Obj {
    const a = obj.toArray(a_obj);
    const ba_obj = allocSArray(1, a.size, a.size);
    const src = a.dataPtr();
    const dst = obj.toSArray(ba_obj).dataPtr();
    var i: usize = 0;
    while (i < a.size) : (i += 1) {
        dst[i] = @truncate(obj.unbox(src[i]));
    }
    rc.decRef(a_obj);
    return ba_obj;
}

/// Consumes `ba : ByteArray` -> owned `Array UInt8`.
pub fn byteArrayData(ba_obj: Obj) Obj {
    const ba = obj.toSArray(ba_obj);
    const arr_obj = allocArray(ba.size, ba.size);
    const src = ba.dataPtr();
    const dst = obj.toArray(arr_obj).dataPtr();
    var i: usize = 0;
    while (i < ba.size) : (i += 1) {
        dst[i] = obj.box(@as(usize, src[i]));
    }
    rc.decRef(ba_obj);
    return arr_obj;
}

pub fn byteArrayHash(ba_obj: Obj) u64 {
    const ba = obj.toSArray(ba_obj);
    return string.hashBytes(ba.dataPtr()[0..ba.size]);
}

pub fn byteArrayCopySlice(src_obj: Obj, src_off_obj: Obj, dst_obj: Obj, dst_off_obj: Obj, len_obj: Obj, exact: u8) Obj {
    const src = obj.toSArray(src_obj);
    const src_off = if (obj.isScalar(src_off_obj)) obj.unbox(src_off_obj) else src.size;
    const req_len = if (obj.isScalar(len_obj)) obj.unbox(len_obj) else src.size;
    if (src_off >= src.size or req_len == 0) return dst_obj;
    const copy_len = @min(req_len, src.size - src_off);
    const dst_off = if (obj.isScalar(dst_off_obj)) @min(obj.unbox(dst_off_obj), sarraySizeRaw(dst_obj)) else sarraySizeRaw(dst_obj);
    const new_size = @max(sarraySizeRaw(dst_obj), dst_off + copy_len);

    const dst_cur = obj.toSArray(dst_obj);
    var r_obj = dst_obj;
    const aliased = src_obj == dst_obj;
    if (aliased or !rc.isExclusive(dst_obj) or new_size > dst_cur.capacity) {
        const cap = if (exact != 0) new_size else @max(new_size, dst_cur.capacity * 2);
        r_obj = copySArray(dst_obj, cap);
    }
    const r = obj.toSArray(r_obj);
    // Note: if aliased and dst_obj was exclusive, `copySArray` freed `dst_obj`,
    // so only read from `src` when `!aliased`; handle aliasing safely via `r` copy.
    if (aliased) {
        // `r` already contains a fresh copy of `src`'s original bytes.
        const tmp = obj.getAllocator().alloc(u8, copy_len) catch obj.panicOom();
        defer obj.getAllocator().free(tmp);
        @memcpy(tmp, r.dataPtr()[src_off .. src_off + copy_len]);
        @memcpy(r.dataPtr()[dst_off .. dst_off + copy_len], tmp);
    } else {
        @memcpy(r.dataPtr()[dst_off .. dst_off + copy_len], src.dataPtr()[src_off .. src_off + copy_len]);
    }
    r.size = new_size;
    return r_obj;
}

// --- FloatArray ---

pub fn mkEmptyFloatArray(cap_obj: Obj) Obj {
    if (!obj.isScalar(cap_obj)) obj.panicOom();
    return allocSArray(@sizeOf(f64), 0, obj.unbox(cap_obj));
}

pub inline fn floatArraySize(a: Obj) Obj {
    return obj.box(sarraySizeRaw(a));
}

inline fn floatArrayPtr(a: Obj) [*]align(1) f64 {
    return @ptrCast(obj.toSArray(a).dataPtr());
}

pub inline fn floatArrayUget(a: Obj, i: usize) f64 {
    return floatArrayPtr(a)[i];
}

pub inline fn floatArrayFget(a: Obj, i_obj: Obj) f64 {
    return floatArrayUget(a, obj.unbox(i_obj));
}

pub fn floatArrayGet(a: Obj, i_obj: Obj) f64 {
    if (obj.isScalar(i_obj)) {
        const idx = obj.unbox(i_obj);
        if (idx < sarraySizeRaw(a)) return floatArrayUget(a, idx);
    }
    return 0.0;
}

pub fn floatArrayPush(a_obj: Obj, d: f64) Obj {
    const a = obj.toSArray(a_obj);
    var r_obj = a_obj;
    if (!rc.isExclusive(a_obj) or a.size >= a.capacity) {
        const new_cap = if (a.capacity == 0) 1 else a.capacity * 2;
        r_obj = copySArray(a_obj, @max(new_cap, a.size + 1));
    }
    const r = obj.toSArray(r_obj);
    floatArrayPtr(r_obj)[r.size] = d;
    r.size += 1;
    return r_obj;
}

pub fn floatArrayUset(a_obj: Obj, i: usize, d: f64) Obj {
    const r = sarrayEnsureExclusive(a_obj);
    floatArrayPtr(r)[i] = d;
    return r;
}

pub fn floatArrayFset(a_obj: Obj, i_obj: Obj, d: f64) Obj {
    return floatArrayUset(a_obj, obj.unbox(i_obj), d);
}

pub fn floatArraySet(a_obj: Obj, i_obj: Obj, d: f64) Obj {
    if (obj.isScalar(i_obj)) {
        const idx = obj.unbox(i_obj);
        if (idx < sarraySizeRaw(a_obj)) return floatArrayUset(a_obj, idx, d);
    }
    return a_obj;
}

pub fn floatArrayMk(a_obj: Obj) Obj {
    const a = obj.toArray(a_obj);
    const fa_obj = allocSArray(@sizeOf(f64), a.size, a.size);
    const src = a.dataPtr();
    const dst = floatArrayPtr(fa_obj);
    var i: usize = 0;
    while (i < a.size) : (i += 1) {
        dst[i] = obj.unboxFloat(src[i]);
    }
    rc.decRef(a_obj);
    return fa_obj;
}

pub fn floatArrayData(fa_obj: Obj) Obj {
    const fa = obj.toSArray(fa_obj);
    const arr_obj = allocArray(fa.size, fa.size);
    const src = floatArrayPtr(fa_obj);
    const dst = obj.toArray(arr_obj).dataPtr();
    var i: usize = 0;
    while (i < fa.size) : (i += 1) {
        dst[i] = obj.boxFloat(src[i]);
    }
    rc.decRef(fa_obj);
    return arr_obj;
}
