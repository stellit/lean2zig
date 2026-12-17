const std = @import("std");
const obj = @import("object.zig");
const rc = @import("rc.zig");
const nat_int = @import("nat_int.zig");

const Obj = obj.Obj;

// ---------------------------------------------------------------------------
// Allocation & basic inspection
// ---------------------------------------------------------------------------

pub fn allocString(size: usize, capacity: usize, length: usize) Obj {
    const cap = @max(capacity, size);
    const total = std.math.add(usize, @sizeOf(obj.StringObject), cap) catch obj.panicOverflow();
    const hdr = obj.allocRaw(total);
    hdr.* = .{
        .rc = 1,
        .cs_sz = 0,
        .other = 0,
        .tag = obj.tag_string,
    };
    const s: *obj.StringObject = @ptrCast(@alignCast(hdr));
    s.size = size;
    s.capacity = cap;
    s.length = length;
    return obj.fromPtr(hdr);
}

pub fn utf8CountCodepoints(bytes: []const u8) usize {
    var count: usize = 0;
    for (bytes) |b| {
        if ((b & 0xC0) != 0x80) count += 1;
    }
    return count;
}

pub fn mkStringUnchecked(bytes: []const u8, length: usize) Obj {
    const sz = bytes.len + 1;
    const o = allocString(sz, sz, length);
    const s = obj.toStringObj(o);
    const dst = s.dataPtr();
    if (bytes.len > 0) @memcpy(dst[0..bytes.len], bytes);
    dst[bytes.len] = 0;
    return o;
}

pub fn mkString(bytes: []const u8) Obj {
    return mkStringUnchecked(bytes, utf8CountCodepoints(bytes));
}

pub fn mkStringFromBytesUnchecked(bytes: []const u8) Obj {
    return mkString(bytes);
}

pub fn mkStringFromBytes(bytes: []const u8) Obj {
    if (std.unicode.utf8ValidateSlice(bytes)) {
        return mkString(bytes);
    }
    // Replace invalid UTF-8 sequences with U+FFFD to match Lean's `lean_mk_string_from_bytes`.
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(obj.getAllocator());
    var i: usize = 0;
    while (i < bytes.len) {
        const seq_len = std.unicode.utf8ByteSequenceLength(bytes[i]) catch {
            out.appendSlice(obj.getAllocator(), "\u{FFFD}") catch obj.panicOom();
            i += 1;
            continue;
        };
        if (i + seq_len <= bytes.len) {
            if (std.unicode.utf8Decode(bytes[i .. i + seq_len])) |_| {
                out.appendSlice(obj.getAllocator(), bytes[i .. i + seq_len]) catch obj.panicOom();
                i += seq_len;
                continue;
            } else |_| {}
        }
        out.appendSlice(obj.getAllocator(), "\u{FFFD}") catch obj.panicOom();
        i += 1;
    }
    return mkString(out.items);
}

pub inline fn stringBytes(o: Obj) []const u8 {
    const s = obj.toStringObj(o);
    return s.dataPtr()[0 .. s.size - 1];
}

pub inline fn stringSize(o: Obj) usize {
    return obj.toStringObj(o).size;
}

pub inline fn stringLen(o: Obj) usize {
    return obj.toStringObj(o).length;
}

pub inline fn stringLength(o: Obj) Obj {
    return obj.box(stringLen(o));
}

pub inline fn stringUtf8ByteSize(o: Obj) Obj {
    return obj.box(stringSize(o) - 1);
}

pub fn copyString(s_obj: Obj, cap: usize) Obj {
    const src = obj.toStringObj(s_obj);
    const new_cap = @max(cap, src.size);
    const dst_obj = allocString(src.size, new_cap, src.length);
    const dst = obj.toStringObj(dst_obj);
    @memcpy(dst.dataPtr()[0..src.size], src.dataPtr()[0..src.size]);
    rc.decRef(s_obj);
    return dst_obj;
}

pub fn stringEnsureExclusive(s_obj: Obj) Obj {
    if (rc.isExclusive(s_obj)) return s_obj;
    return copyString(s_obj, obj.toStringObj(s_obj).capacity);
}

pub fn stringMarkLinear(s_obj: Obj) Obj {
    const r = stringEnsureExclusive(s_obj);
    obj.toPtr(r).other |= obj.linear_mark_mask;
    return r;
}

pub fn stringPropagateMark(src: Obj, dst: Obj) Obj {
    if ((obj.toPtr(src).other & obj.linear_mark_mask) == 0) return dst;
    return stringMarkLinear(dst);
}

// ---------------------------------------------------------------------------
// UTF-8 helpers & mutations (COW)
// ---------------------------------------------------------------------------

fn encodeUtf8(cp: u32, buf: *[4]u8) usize {
    const c: u21 = if (cp <= 0x10FFFF) @intCast(cp) else 0xFFFD;
    return std.unicode.utf8Encode(c, buf) catch blk: {
        buf[0] = 0xEF;
        buf[1] = 0xBF;
        buf[2] = 0xBD;
        break :blk 3;
    };
}

pub fn isCharBoundary(bytes: []const u8, idx: usize) bool {
    if (idx > bytes.len) return false;
    return idx == bytes.len or (bytes[idx] & 0xC0) != 0x80;
}

const DecodedChar = struct { cp: u32, len: usize };

fn decodeUtf8At(bytes: []const u8, idx: usize) ?DecodedChar {
    if (idx >= bytes.len) return null;
    const b0 = bytes[idx];
    if ((b0 & 0xC0) == 0x80) return null;
    if ((b0 & 0x80) == 0) return .{ .cp = b0, .len = 1 };
    const seq_len = std.unicode.utf8ByteSequenceLength(b0) catch return null;
    if (idx + seq_len > bytes.len) return null;
    const cp = std.unicode.utf8Decode(bytes[idx .. idx + seq_len]) catch return null;
    return .{ .cp = cp, .len = seq_len };
}

/// Consumes `s`, appends Unicode codepoint `c`, returns owned String.
pub fn stringPush(s_obj: Obj, c: u32) Obj {
    var buf: [4]u8 = undefined;
    const nbytes = encodeUtf8(c, &buf);
    const s_cur = obj.toStringObj(s_obj);
    const new_size = s_cur.size + nbytes;
    var r_obj = s_obj;
    if (!rc.isExclusive(s_obj) or new_size > s_cur.capacity) {
        const grown = @max(new_size, s_cur.capacity * 2);
        r_obj = copyString(s_obj, grown);
    }
    const s = obj.toStringObj(r_obj);
    const old_end = s.size - 1;
    const data = s.dataPtr();
    @memcpy(data[old_end .. old_end + nbytes], buf[0..nbytes]);
    data[old_end + nbytes] = 0;
    s.size = new_size;
    s.length += 1;
    return r_obj;
}

/// Consumes `s1`, borrows `s2`, returns owned concatenated String.
pub fn stringAppend(s1_obj: Obj, s2_obj: Obj) Obj {
    const s2 = obj.toStringObj(s2_obj);
    const add_bytes = s2.size - 1;
    if (add_bytes == 0) return s1_obj;

    const s1_cur = obj.toStringObj(s1_obj);
    const new_size = s1_cur.size + add_bytes;
    const new_len = s1_cur.length + s2.length;

    // Handle aliasing (`s1 == s2`) safely by copying before mutation if needed.
    const aliased = s1_obj == s2_obj;
    if (aliased or !rc.isExclusive(s1_obj) or new_size > s1_cur.capacity) {
        const grown = @max(new_size, s1_cur.capacity * 2);
        const dst_obj = allocString(new_size, grown, new_len);
        const dst = obj.toStringObj(dst_obj);
        const dst_ptr = dst.dataPtr();
        const s1_len = s1_cur.size - 1;
        if (s1_len > 0) @memcpy(dst_ptr[0..s1_len], s1_cur.dataPtr()[0..s1_len]);
        @memcpy(dst_ptr[s1_len .. s1_len + add_bytes], s2.dataPtr()[0..add_bytes]);
        dst_ptr[s1_len + add_bytes] = 0;
        rc.decRef(s1_obj);
        return dst_obj;
    }

    const s1 = obj.toStringObj(s1_obj);
    const old_end = s1.size - 1;
    const dst_ptr = s1.dataPtr();
    @memcpy(dst_ptr[old_end .. old_end + add_bytes], s2.dataPtr()[0..add_bytes]);
    dst_ptr[old_end + add_bytes] = 0;
    s1.size = new_size;
    s1.length = new_len;
    return s1_obj;
}

/// Consumes `cs : List Char` and returns owned String.
pub fn stringMk(cs_obj: Obj) Obj {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(obj.getAllocator());
    var cur = cs_obj;
    var count: usize = 0;
    var buf: [4]u8 = undefined;
    while (!obj.isScalar(cur)) {
        const head = obj.ctorGet(cur, 0);
        const cp = obj.unboxUint32(head);
        const n = encodeUtf8(cp, &buf);
        out.appendSlice(obj.getAllocator(), buf[0..n]) catch obj.panicOom();
        count += 1;
        cur = obj.ctorGet(cur, 1);
    }
    rc.dec(cs_obj);
    return mkStringUnchecked(out.items, count);
}

/// Consumes `s : String` and returns owned `List Char`.
pub fn stringData(s_obj: Obj) Obj {
    const bytes = stringBytes(s_obj);
    var cps: std.ArrayList(u32) = .empty;
    defer cps.deinit(obj.getAllocator());
    var i: usize = 0;
    while (i < bytes.len) {
        if (decodeUtf8At(bytes, i)) |d| {
            cps.append(obj.getAllocator(), d.cp) catch obj.panicOom();
            i += d.len;
        } else {
            cps.append(obj.getAllocator(), 0xFFFD) catch obj.panicOom();
            i += 1;
        }
    }
    rc.decRef(s_obj);
    var list: Obj = obj.box(0); // List.nil
    var j: usize = cps.items.len;
    while (j > 0) {
        j -= 1;
        const node = obj.allocCtor(1, 2, 0); // List.cons
        obj.ctorSet(node, 0, obj.boxUint32(cps.items[j]));
        obj.ctorSet(node, 1, list);
        list = node;
    }
    return list;
}

pub fn stringDecEq(s1_obj: Obj, s2_obj: Obj) u8 {
    if (s1_obj == s2_obj) return 1;
    const b1 = stringBytes(s1_obj);
    const b2 = stringBytes(s2_obj);
    return if (std.mem.eql(u8, b1, b2)) 1 else 0;
}

pub fn stringDecLt(s1_obj: Obj, s2_obj: Obj) u8 {
    if (s1_obj == s2_obj) return 0;
    const b1 = stringBytes(s1_obj);
    const b2 = stringBytes(s2_obj);
    return if (std.mem.order(u8, b1, b2) == .lt) 1 else 0;
}

/// Returns Lean `Ordering` tag: 0 = lt, 1 = eq, 2 = gt.
pub fn stringCompare(s1_obj: Obj, s2_obj: Obj) u8 {
    if (s1_obj == s2_obj) return 1;
    return switch (std.mem.order(u8, stringBytes(s1_obj), stringBytes(s2_obj))) {
        .lt => 0,
        .eq => 1,
        .gt => 2,
    };
}

pub fn stringMemcmp(s1_obj: Obj, s2_obj: Obj, lstart: Obj, rstart: Obj, len_obj: Obj) u8 {
    const b1 = stringBytes(s1_obj);
    const b2 = stringBytes(s2_obj);
    const l = obj.unbox(lstart);
    const r = obj.unbox(rstart);
    const n = obj.unbox(len_obj);
    return if (std.mem.eql(u8, b1[l .. l + n], b2[r .. r + n])) 1 else 0;
}

pub fn stringIsValidPos(s_obj: Obj, p_obj: Obj) u8 {
    if (!obj.isScalar(p_obj)) return 0;
    return if (isCharBoundary(stringBytes(s_obj), obj.unbox(p_obj))) 1 else 0;
}

pub fn stringUtf8Get(s_obj: Obj, i_obj: Obj) u32 {
    if (!obj.isScalar(i_obj)) return 'A';
    const idx = obj.unbox(i_obj);
    const bytes = stringBytes(s_obj);
    const d = decodeUtf8At(bytes, idx) orelse return 'A';
    return d.cp;
}

pub fn stringUtf8GetBang(s_obj: Obj, i_obj: Obj) u32 {
    if (obj.isScalar(i_obj)) {
        const idx = obj.unbox(i_obj);
        if (decodeUtf8At(stringBytes(s_obj), idx)) |d| {
            return d.cp;
        }
    }
    if (obj.g_panic_messages) {
        obj.writeStderr("Error: invalid `String.Pos` at `String.get!`\n");
    }
    if (obj.g_exit_on_panic) {
        obj.panicInternal("invalid `String.Pos` at `String.get!`");
    }
    return 'A';
}

pub fn stringUtf8GetFast(s_obj: Obj, i_obj: Obj) u32 {
    const idx = obj.unbox(i_obj);
    const bytes = stringBytes(s_obj);
    const b0 = bytes[idx];
    if ((b0 & 0x80) == 0) return b0;
    const d = decodeUtf8At(bytes, idx) orelse return 'A';
    return d.cp;
}

pub fn stringUtf8GetOpt(s_obj: Obj, i_obj: Obj) Obj {
    if (!obj.isScalar(i_obj)) return obj.box(0); // Option.none
    const idx = obj.unbox(i_obj);
    const d = decodeUtf8At(stringBytes(s_obj), idx) orelse return obj.box(0);
    const opt = obj.allocCtor(1, 1, 0); // Option.some
    obj.ctorSet(opt, 0, obj.boxUint32(d.cp));
    return opt;
}

pub fn stringGetByteFast(s_obj: Obj, i_obj: Obj) u8 {
    return stringBytes(s_obj)[obj.unbox(i_obj)];
}

pub fn stringUgetByteFast(s_obj: Obj, i: usize) u8 {
    return stringBytes(s_obj)[i];
}

pub fn stringUtf8Next(s_obj: Obj, i_obj: Obj) Obj {
    if (!obj.isScalar(i_obj)) {
        rc.inc(i_obj);
        return i_obj;
    }
    const idx = obj.unbox(i_obj);
    const bytes = stringBytes(s_obj);
    if (idx >= bytes.len) return obj.box(idx);
    const step = if (decodeUtf8At(bytes, idx)) |d| d.len else 1;
    return nat_int.usizeToNat(idx + step);
}

pub fn stringUtf8NextFast(s_obj: Obj, i_obj: Obj) Obj {
    const idx = obj.unbox(i_obj);
    const bytes = stringBytes(s_obj);
    const step = if (decodeUtf8At(bytes, idx)) |d| d.len else 1;
    return nat_int.usizeToNat(idx + step);
}

pub fn stringUtf8Prev(s_obj: Obj, i_obj: Obj) Obj {
    if (!obj.isScalar(i_obj)) return obj.box(0);
    var idx = obj.unbox(i_obj);
    const bytes = stringBytes(s_obj);
    if (idx == 0) return obj.box(0);
    if (idx > bytes.len) idx = bytes.len;
    idx -= 1;
    while (idx > 0 and (bytes[idx] & 0xC0) == 0x80) {
        idx -= 1;
    }
    return obj.box(idx);
}

pub fn stringUtf8AtEnd(s_obj: Obj, i_obj: Obj) u8 {
    if (!obj.isScalar(i_obj)) return 1;
    const idx = obj.unbox(i_obj);
    return if (idx >= stringBytes(s_obj).len) 1 else 0;
}

/// Consumes `s_obj`, borrows `i_obj`, returns owned String with codepoint at `i` replaced by `c`.
/// Returns `s_obj` unchanged when `i` is out of bounds or not on a UTF-8 character boundary.
pub fn stringUtf8Set(s_obj: Obj, i_obj: Obj, c: u32) Obj {
    if (!obj.isScalar(i_obj)) return s_obj;
    const idx = obj.unbox(i_obj);
    const bytes = stringBytes(s_obj);
    const decoded = decodeUtf8At(bytes, idx) orelse return s_obj;
    const old_len = decoded.len;
    var buf: [4]u8 = undefined;
    const new_len = encodeUtf8(c, &buf);
    if (old_len == new_len) {
        const r = stringEnsureExclusive(s_obj);
        const dst = obj.toStringObj(r).dataPtr();
        @memcpy(dst[idx .. idx + new_len], buf[0..new_len]);
        return r;
    }
    const new_byte_len = bytes.len - old_len + new_len;
    const r = allocString(new_byte_len + 1, new_byte_len + 1, stringLen(s_obj));
    const dst = obj.toStringObj(r).dataPtr();
    if (idx > 0) @memcpy(dst[0..idx], bytes[0..idx]);
    @memcpy(dst[idx .. idx + new_len], buf[0..new_len]);
    const tail_start = idx + old_len;
    const tail_len = bytes.len - tail_start;
    if (tail_len > 0) @memcpy(dst[idx + new_len .. idx + new_len + tail_len], bytes[tail_start..]);
    dst[new_byte_len] = 0;
    rc.decRef(s_obj);
    return r;
}

/// Matches Lean 4.35.0 `lean_string_utf8_extract`:
/// - If `b` is out of bounds, `b >= e`, or `b` is not a UTF-8 char boundary -> `""`.
/// - If `e` lands on a UTF-8 char boundary (`< bytes.len`), stop at `e`;
///   otherwise (non-boundary `e` or `e >= bytes.len`), extract through `bytes.len`.
pub fn stringUtf8Extract(s_obj: Obj, b_obj: Obj, e_obj: Obj) Obj {
    if (!obj.isScalar(b_obj)) return mkStringUnchecked("", 0);
    const bytes = stringBytes(s_obj);
    const b = obj.unbox(b_obj);
    const e_raw = if (obj.isScalar(e_obj)) obj.unbox(e_obj) else bytes.len;
    if (b >= e_raw or b >= bytes.len or !isCharBoundary(bytes, b)) {
        return mkStringUnchecked("", 0);
    }
    const eff_end = if (e_raw < bytes.len and isCharBoundary(bytes, e_raw)) e_raw else bytes.len;
    return mkString(bytes[b..eff_end]);
}

/// Matches Lean 4.35.0 `lean_string_utf8_extract_fast` (for valid `s.Pos` endpoints).
pub fn stringUtf8ExtractFast(s_obj: Obj, b_obj: Obj, e_obj: Obj) Obj {
    const bytes = stringBytes(s_obj);
    const b = obj.unbox(b_obj);
    const e = @min(obj.unbox(e_obj), bytes.len);
    if (b >= e or b >= bytes.len) return mkStringUnchecked("", 0);
    return mkString(bytes[b..e]);
}

// ---------------------------------------------------------------------------
// String.Slice primitives (`structure Slice { str, startInclusive, endExclusive }`)
// ---------------------------------------------------------------------------

inline fn sliceBytes(slice_obj: Obj) []const u8 {
    const str_obj = obj.ctorGet(slice_obj, 0);
    const bytes = stringBytes(str_obj);
    const start = obj.unbox(obj.ctorGet(slice_obj, 1));
    const end = @min(obj.unbox(obj.ctorGet(slice_obj, 2)), bytes.len);
    if (start >= end) return bytes[0..0];
    return bytes[start..end];
}

pub fn sliceHash(slice_obj: Obj) u64 {
    return hashBytes(sliceBytes(slice_obj));
}

pub fn sliceDecLt(s1_obj: Obj, s2_obj: Obj) u8 {
    if (s1_obj == s2_obj) return 0;
    return if (std.mem.order(u8, sliceBytes(s1_obj), sliceBytes(s2_obj)) == .lt) 1 else 0;
}

/// FNV-1a / Murmur-compatible hash matching Lean's `lean_string_hash` (`hash_str`).
pub fn hashBytes(bytes: []const u8) u64 {
    // Lean 4 uses `hash_str` (a 64-bit MurmurHash2A / mix_hash variant).
    const m: u64 = 0xc6a4a7935bd1e995;
    const r: u6 = 47;
    var h: u64 = 11 ^ (@as(u64, bytes.len) *% m);
    var i: usize = 0;
    while (i + 8 <= bytes.len) : (i += 8) {
        var k = std.mem.readInt(u64, bytes[i..][0..8], .little);
        k *%= m;
        k ^= k >> r;
        k *%= m;
        h ^= k;
        h *%= m;
    }
    const rem = bytes.len - i;
    if (rem > 0) {
        var tail: u64 = 0;
        var j: usize = rem;
        while (j > 0) {
            j -= 1;
            tail = (tail << 8) | bytes[i + j];
        }
        h ^= tail;
        h *%= m;
    }
    h ^= h >> r;
    h *%= m;
    h ^= h >> r;
    return h;
}

pub fn stringHash(s_obj: Obj) u64 {
    return hashBytes(stringBytes(s_obj));
}

pub fn stringValidateUtf8(ba_obj: Obj) u8 {
    const sarr = obj.toSArray(ba_obj);
    const bytes = sarr.dataPtr()[0..sarr.size];
    return if (std.unicode.utf8ValidateSlice(bytes)) 1 else 0;
}

/// Borrowed `String` -> owned `ByteArray`.
pub fn stringToUtf8(s_obj: Obj) Obj {
    const bytes = stringBytes(s_obj);
    const total = std.math.add(usize, @sizeOf(obj.SArrayObject), bytes.len) catch obj.panicOverflow();
    const hdr = obj.allocRaw(total);
    hdr.* = .{
        .rc = 1,
        .cs_sz = 0,
        .other = 1, // elem_size = 1
        .tag = obj.tag_sarray,
    };
    const ba: *obj.SArrayObject = @ptrCast(@alignCast(hdr));
    ba.size = bytes.len;
    ba.capacity = bytes.len;
    if (bytes.len > 0) @memcpy(ba.dataPtr()[0..bytes.len], bytes);
    return obj.fromPtr(hdr);
}

/// Owned `ByteArray` -> owned `String` (unchecked).
pub fn stringFromUtf8Unchecked(ba_obj: Obj) Obj {
    const sarr = obj.toSArray(ba_obj);
    const bytes = sarr.dataPtr()[0..sarr.size];
    const res = mkString(bytes);
    rc.decRef(ba_obj);
    return res;
}

pub fn stringOfUSize(n: usize) Obj {
    var buf: [32]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "{d}", .{n}) catch unreachable;
    return mkStringUnchecked(s, s.len);
}
