const std = @import("std");
const builtin = @import("builtin");
const obj = @import("object.zig");
const rc = @import("rc.zig");
const closure = @import("closure.zig");

const Obj = obj.Obj;

inline fn backoff(spins: *usize) void {
    spins.* += 1;
    if (spins.* < 64) {
        std.atomic.spinLoopHint();
    } else {
        std.Thread.yield() catch std.atomic.spinLoopHint();
    }
}

// ---------------------------------------------------------------------------
// Thunk (tag_thunk = 251)
// ---------------------------------------------------------------------------

pub fn mkThunk(c: Obj) Obj {
    const hdr = obj.allocRaw(@sizeOf(obj.ThunkObject));
    hdr.* = .{
        .rc = 1,
        .cs_sz = 0,
        .other = 0,
        .tag = obj.tag_thunk,
    };
    const th: *obj.ThunkObject = @ptrCast(@alignCast(hdr));
    th.value = 0;
    th.closure = @intFromEnum(c);
    return obj.fromPtr(hdr);
}

pub fn thunkPure(v: Obj) Obj {
    const hdr = obj.allocRaw(@sizeOf(obj.ThunkObject));
    hdr.* = .{
        .rc = 1,
        .cs_sz = 0,
        .other = 0,
        .tag = obj.tag_thunk,
    };
    const th: *obj.ThunkObject = @ptrCast(@alignCast(hdr));
    th.value = @intFromEnum(v);
    th.closure = 0;
    return obj.fromPtr(hdr);
}

/// Borrowed Thunk.get -> returns borrowed result (matches `lean_thunk_get`).
/// Persistent (`rc == 0`) and multi-threaded (`rc < 0`) thunks synchronize first evaluation
/// via per-thunk CAS on `th.closure` (sentinel `1`), so nested thunks never deadlock and
/// fast-path reads are a single acquire load.
pub fn thunkGet(t: Obj) Obj {
    const th = obj.toThunk(t);
    const rc_val = rc.readRc(obj.toPtr(t));
    if (builtin.single_threaded or rc_val > 0) {
        if (th.value == 0) {
            const cl_obj: Obj = @enumFromInt(th.closure);
            const val = closure.apply1(cl_obj, obj.box(0));
            if (rc.isPersistentRc(rc_val)) {
                rc.markPersistent(val);
            } else if (rc_val < 0) {
                rc.markMultiThreaded(val);
            }
            th.value = @intFromEnum(val);
            th.closure = 0;
        }
        return @enumFromInt(th.value);
    }

    const fast = @atomicLoad(usize, &th.value, .acquire);
    if (fast != 0) return @enumFromInt(fast);

    var spins: usize = 0;
    while (true) {
        const v = @atomicLoad(usize, &th.value, .acquire);
        if (v != 0) return @enumFromInt(v);

        const c = @atomicLoad(usize, &th.closure, .acquire);
        if (c == 0) continue;
        if (c == 1) {
            backoff(&spins);
            continue;
        }
        if (@cmpxchgStrong(usize, &th.closure, c, 1, .acquire, .acquire) == null) {
            // Won exclusive evaluation of this shared thunk.
            const val = closure.apply1(@enumFromInt(c), obj.box(0));
            // Re-read rc in case the thunk was promoted to persistent while evaluating.
            if (rc.isPersistentRc(rc.readRc(obj.toPtr(t)))) {
                rc.markPersistent(val);
            } else {
                rc.markMultiThreaded(val);
            }
            const val_bits = @intFromEnum(val);
            @atomicStore(usize, &th.value, val_bits, .release);
            @atomicStore(usize, &th.closure, 0, .release);
            return val;
        }
    }
}

/// Borrowed Thunk.get -> returns owned result (matches `lean_thunk_get_own`).
pub fn thunkGetOwn(t: Obj) Obj {
    const r = thunkGet(t);
    rc.inc(r);
    return r;
}

// ---------------------------------------------------------------------------
// ST.Ref / IO.Ref (tag_ref = 253)
// - Local ST.Ref (`rc > 0`): zero-lock, zero-atomic fast path.
// - Shared persistent (`rc == 0`) or MT (`rc < 0`) IO.Ref:
//   stored values are promoted via `rc.markMultiThreaded` (negative atomic RC, NO global lock!),
//   so old values replaced by `set`/`swap`/`modify` are reclaimed IMMEDIATELY when their refcount
//   reaches 0 instead of accumulating history until shutdown (matches Lean `io.cpp`).
// ---------------------------------------------------------------------------

pub fn voidMk(a: Obj) Obj {
    rc.dec(a);
    return obj.box(0);
}

pub fn stMkRef(a: Obj) Obj {
    const hdr = obj.allocRaw(@sizeOf(obj.RefObject));
    hdr.* = .{
        .rc = 1,
        .cs_sz = 0,
        .other = 0,
        .tag = obj.tag_ref,
    };
    const r: *obj.RefObject = @ptrCast(@alignCast(hdr));
    r.value = @intFromEnum(a);
    return obj.fromPtr(hdr);
}

pub fn stRefGet(ref_obj: Obj) Obj {
    const r = obj.toRef(ref_obj);
    const rc_val = rc.readRc(obj.toPtr(ref_obj));
    if (builtin.single_threaded or rc_val > 0) {
        const v: Obj = @enumFromInt(r.value);
        rc.inc(v);
        return v;
    }
    // Temporarily lock this Ref cell with sentinel `0` while incrementing `v`'s atomic RC
    // so a concurrent `stRefSwap`/`stRefTake` cannot free `v` before `rc.inc(v)` completes.
    var spins: usize = 0;
    while (true) {
        const bits = @atomicRmw(usize, &r.value, .Xchg, 0, .acq_rel);
        if (bits != 0) {
            const v: Obj = @enumFromInt(bits);
            rc.inc(v);
            @atomicStore(usize, &r.value, bits, .release);
            return v;
        }
        backoff(&spins);
    }
}

pub fn stRefTake(ref_obj: Obj) Obj {
    const r = obj.toRef(ref_obj);
    const rc_val = rc.readRc(obj.toPtr(ref_obj));
    if (builtin.single_threaded or rc_val > 0) {
        const v: Obj = @enumFromInt(r.value);
        r.value = @intFromEnum(obj.box(0));
        return v;
    }
    var spins: usize = 0;
    while (true) {
        const bits = @atomicRmw(usize, &r.value, .Xchg, 0, .acq_rel);
        if (bits != 0) {
            return @enumFromInt(bits);
        }
        backoff(&spins);
    }
}

pub fn stRefPut(ref_obj: Obj, a: Obj) Obj {
    const r = obj.toRef(ref_obj);
    const rc_val = rc.readRc(obj.toPtr(ref_obj));
    if (rc_val <= 0) {
        // Promote to MT atomic RC (NOT persistent!) so future replacements immediately reclaim old values.
        rc.markMultiThreaded(a);
    }
    if (builtin.single_threaded or rc_val > 0) {
        const old_bits = r.value;
        r.value = @intFromEnum(a);
        if (old_bits != 0) rc.dec(@enumFromInt(old_bits));
        return obj.box(0);
    }
    @atomicStore(usize, &r.value, @intFromEnum(a), .release);
    return obj.box(0);
}

pub fn stRefSet(ref_obj: Obj, a: Obj) Obj {
    const old = stRefSwap(ref_obj, a);
    rc.dec(old);
    return obj.box(0);
}

pub fn stRefSwap(ref_obj: Obj, a: Obj) Obj {
    const r = obj.toRef(ref_obj);
    const rc_val = rc.readRc(obj.toPtr(ref_obj));
    if (rc_val <= 0) {
        rc.markMultiThreaded(a);
    }
    if (builtin.single_threaded or rc_val > 0) {
        const old: Obj = @enumFromInt(r.value);
        r.value = @intFromEnum(a);
        return old;
    }
    const new_bits = @intFromEnum(a);
    var spins: usize = 0;
    while (true) {
        const cur = @atomicLoad(usize, &r.value, .acquire);
        if (cur == 0) {
            backoff(&spins);
            continue;
        }
        if (@cmpxchgStrong(usize, &r.value, cur, new_bits, .acq_rel, .acquire) == null) {
            return @enumFromInt(cur);
        }
    }
}

pub fn stRefPtrEq(r1: Obj, r2: Obj) u8 {
    return if (@intFromEnum(r1) == @intFromEnum(r2)) 1 else 0;
}

// ---------------------------------------------------------------------------
// Synchronous Tier-1 Task shims (deterministic, works on wasm32-freestanding)
// ---------------------------------------------------------------------------

pub fn taskPure(v: Obj) Obj {
    const hdr = obj.allocRaw(@sizeOf(obj.TaskObject));
    hdr.* = .{
        .rc = 1,
        .cs_sz = 0,
        .other = 0,
        .tag = obj.tag_task,
    };
    const tk: *obj.TaskObject = @ptrCast(@alignCast(hdr));
    tk.value = v;
    return obj.fromPtr(hdr);
}

pub fn taskGetOwn(t: Obj) Obj {
    const tk = obj.toTask(t);
    const v = tk.value;
    rc.inc(v);
    rc.dec(t);
    return v;
}

pub fn taskSpawn(c: Obj, prio: Obj) Obj {
    rc.dec(prio);
    const val = closure.apply1(c, obj.box(0));
    return taskPure(val);
}

pub fn taskMap(f: Obj, t: Obj, prio: Obj, sync: u8) Obj {
    _ = sync;
    rc.dec(prio);
    const v = taskGetOwn(t);
    const res = closure.apply1(f, v);
    return taskPure(res);
}

pub fn taskBind(x: Obj, f: Obj, prio: Obj, sync: u8) Obj {
    _ = sync;
    rc.dec(prio);
    const v = taskGetOwn(x);
    return closure.apply1(f, v);
}

// ---------------------------------------------------------------------------
// IO Result helpers (EStateM.Result: tag 0 = ok(val), tag 1 = error(err))
// ---------------------------------------------------------------------------

pub fn ioResultMkOk(a: Obj) Obj {
    const r = obj.allocCtor(0, 1, 0);
    obj.ctorSet(r, 0, a);
    return r;
}

pub fn ioResultMkError(e: Obj) Obj {
    const r = obj.allocCtor(1, 1, 0);
    obj.ctorSet(r, 0, e);
    return r;
}

pub inline fn ioResultIsOk(r: Obj) bool {
    return obj.ptrTag(r) == 0;
}

pub inline fn ioResultIsError(r: Obj) bool {
    return obj.ptrTag(r) == 1;
}

pub inline fn ioResultGetValue(r: Obj) Obj {
    return obj.ctorGet(r, 0);
}

pub inline fn ioResultGetError(r: Obj) Obj {
    return obj.ctorGet(r, 0);
}

pub inline fn ioResultTakeValue(r: Obj) Obj {
    const v = obj.ctorGet(r, 0);
    rc.inc(v);
    rc.dec(r);
    return v;
}
