const obj = @import("object.zig");
const rc = @import("rc.zig");
const closure = @import("closure.zig");

const Obj = obj.Obj;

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
pub fn thunkGet(t: Obj) Obj {
    const th = obj.toThunk(t);
    if (th.value == 0) {
        const cl_obj: Obj = @enumFromInt(th.closure);
        // Keep closure alive if thunk is persistent (already rc=0).
        const val = closure.apply1(cl_obj, obj.box(0));
        if (rc.isPersistent(t)) {
            rc.markPersistent(val);
        }
        th.value = @intFromEnum(val);
        th.closure = 0;
    }
    return @enumFromInt(th.value);
}

/// Borrowed Thunk.get -> returns owned result (matches `lean_thunk_get_own`).
pub fn thunkGetOwn(t: Obj) Obj {
    const r = thunkGet(t);
    rc.inc(r);
    return r;
}

// ---------------------------------------------------------------------------
// ST.Ref (tag_ref = 253)
// Note: In Lean 4.35.0, BaseIO/ST void world tokens are erased in IR!
// So `lean_st_mk_ref(a)` takes 1 arg (or 2 when un-erased via extern wrapper).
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
    r.value = a;
    return obj.fromPtr(hdr);
}

pub fn stRefGet(ref_obj: Obj) Obj {
    const r = obj.toRef(ref_obj);
    const v = r.value;
    rc.inc(v);
    return v;
}

pub fn stRefTake(ref_obj: Obj) Obj {
    const r = obj.toRef(ref_obj);
    const v = r.value;
    if (rc.isPersistent(ref_obj)) {
        rc.inc(v);
    }
    r.value = obj.box(0);
    return v;
}

pub fn stRefSet(ref_obj: Obj, a: Obj) Obj {
    const r = obj.toRef(ref_obj);
    if (rc.isPersistent(ref_obj)) {
        rc.markPersistent(a);
    }
    const old = r.value;
    r.value = a;
    rc.dec(old);
    return obj.box(0);
}

pub fn stRefPut(ref_obj: Obj, a: Obj) Obj {
    return stRefSet(ref_obj, a);
}

pub fn stRefSwap(ref_obj: Obj, a: Obj) Obj {
    const r = obj.toRef(ref_obj);
    if (rc.isPersistent(ref_obj)) {
        rc.markPersistent(a);
    }
    const old = r.value;
    if (rc.isPersistent(ref_obj)) {
        rc.inc(old);
    }
    r.value = a;
    return old;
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
