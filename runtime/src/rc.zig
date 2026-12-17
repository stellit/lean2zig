const std = @import("std");
const obj = @import("object.zig");

const Obj = obj.Obj;
const ObjectHeader = obj.ObjectHeader;

pub fn isExclusive(o: Obj) bool {
    if (obj.isScalar(o)) return false;
    return obj.toPtr(o).rc == 1;
}

pub fn isExclusiveObj(o: Obj) u8 {
    return if (isExclusive(o)) 1 else 0;
}

pub fn isShared(o: Obj) u8 {
    return if (isExclusive(o)) 0 else 1;
}

pub fn isPersistent(o: Obj) bool {
    return !obj.isScalar(o) and obj.toPtr(o).rc == 0;
}

pub fn incRef(o: Obj) void {
    const hdr = obj.toPtr(o);
    if (hdr.rc > 0) {
        if (hdr.rc < std.math.maxInt(i32)) {
            hdr.rc += 1;
        } else {
            // Freeze on overflow to preserve memory safety.
            hdr.rc = -1;
        }
    }
}

pub fn incRefN(o: Obj, n: usize) void {
    const hdr = obj.toPtr(o);
    if (hdr.rc > 0) {
        const cur: i64 = hdr.rc;
        const next: i64 = cur + @as(i64, @intCast(n));
        if (next <= std.math.maxInt(i32)) {
            hdr.rc = @intCast(next);
        } else {
            hdr.rc = -1;
        }
    }
}

pub fn inc(o: Obj) void {
    if (!obj.isScalar(o)) incRef(o);
}

pub fn incN(o: Obj, n: usize) void {
    if (!obj.isScalar(o)) incRefN(o, n);
}

pub fn decRef(o: Obj) void {
    const hdr = obj.toPtr(o);
    if (hdr.rc > 1) {
        hdr.rc -= 1;
    } else if (hdr.rc == 1) {
        freeObjectIterative(hdr);
    }
    // rc == 0 (persistent) or rc < 0 (sticky): do nothing.
}

pub fn dec(o: Obj) void {
    if (!obj.isScalar(o)) decRef(o);
}

pub fn decRefKnown(o: Obj, _: usize) void {
    decRef(o);
}

/// Immediately release the memory of an object whose children have already been handled
/// (used by Lean IR `.del` instruction).
pub fn delObject(o: Obj) void {
    if (obj.isScalar(o)) return;
    const hdr = obj.toPtr(o);
    if (hdr.rc == 0) return;
    if (hdr.tag == obj.tag_mpz) {
        const mpz: *obj.MpzObject = @ptrCast(@alignCast(hdr));
        mpz.valuePtr().deinit();
    } else if (hdr.tag == obj.tag_external) {
        const ext: *obj.ExternalObject = @ptrCast(@alignCast(hdr));
        ext.class.finalize(ext.data);
    }
    obj.freeRaw(hdr, obj.objectAllocByteSize(hdr));
}

pub fn ctorRelease(o: Obj, i: usize) void {
    const child = obj.ctorGet(o, i);
    obj.ctorSet(o, i, obj.box(0));
    dec(child);
}

fn pushChildIfDead(worklist: *std.ArrayList(*ObjectHeader), child: Obj) void {
    if (obj.isScalar(child)) return;
    const hdr = obj.toPtr(child);
    if (hdr.rc > 1) {
        hdr.rc -= 1;
    } else if (hdr.rc == 1) {
        worklist.append(obj.getAllocator(), hdr) catch obj.panicOom();
    }
}

/// Iterative deallocation to prevent stack overflow on deeply nested data structures
/// such as long linked lists or unbalanced trees.
fn freeObjectIterative(root: *ObjectHeader) void {
    var stack_buf: [64]*ObjectHeader = undefined;
    var stack_len: usize = 0;
    var overflow: std.ArrayList(*ObjectHeader) = .empty;
    defer overflow.deinit(obj.getAllocator());

    stack_buf[0] = root;
    stack_len = 1;

    while (stack_len > 0 or overflow.items.len > 0) {
        const hdr: *ObjectHeader = if (overflow.items.len > 0)
            overflow.pop().?
        else blk: {
            stack_len -= 1;
            break :blk stack_buf[stack_len];
        };

        const enqueue = struct {
            inline fn call(
                s_buf: *[64]*ObjectHeader,
                s_len: *usize,
                ov: *std.ArrayList(*ObjectHeader),
                child: Obj,
            ) void {
                if (obj.isScalar(child)) return;
                const chdr = obj.toPtr(child);
                if (chdr.rc > 1) {
                    chdr.rc -= 1;
                } else if (chdr.rc == 1) {
                    if (s_len.* < s_buf.len) {
                        s_buf[s_len.*] = chdr;
                        s_len.* += 1;
                    } else {
                        pushChildIfDead(ov, child);
                    }
                }
            }
        }.call;

        const tag = hdr.tag;
        if (tag <= obj.max_ctor_tag) {
            const ctor: *obj.CtorObject = @ptrCast(@alignCast(hdr));
            const n: usize = hdr.other;
            const objs = ctor.objsPtr();
            var i: usize = 0;
            while (i < n) : (i += 1) {
                enqueue(&stack_buf, &stack_len, &overflow, objs[i]);
            }
        } else switch (tag) {
            obj.tag_closure => {
                const cl: *obj.ClosureObject = @ptrCast(@alignCast(hdr));
                const objs = cl.objsPtr();
                var i: usize = 0;
                while (i < cl.num_fixed) : (i += 1) {
                    enqueue(&stack_buf, &stack_len, &overflow, objs[i]);
                }
            },
            obj.tag_array => {
                const arr: *obj.ArrayObject = @ptrCast(@alignCast(hdr));
                const data = arr.dataPtr();
                var i: usize = 0;
                while (i < arr.size) : (i += 1) {
                    enqueue(&stack_buf, &stack_len, &overflow, data[i]);
                }
            },
            obj.tag_sarray, obj.tag_string => {},
            obj.tag_mpz => {
                const mpz: *obj.MpzObject = @ptrCast(@alignCast(hdr));
                mpz.valuePtr().deinit();
            },
            obj.tag_thunk => {
                const th: *obj.ThunkObject = @ptrCast(@alignCast(hdr));
                if (th.value != 0) enqueue(&stack_buf, &stack_len, &overflow, @enumFromInt(th.value));
                if (th.closure != 0) enqueue(&stack_buf, &stack_len, &overflow, @enumFromInt(th.closure));
            },
            obj.tag_task => {
                const tk: *obj.TaskObject = @ptrCast(@alignCast(hdr));
                enqueue(&stack_buf, &stack_len, &overflow, tk.value);
            },
            obj.tag_ref => {
                const r: *obj.RefObject = @ptrCast(@alignCast(hdr));
                enqueue(&stack_buf, &stack_len, &overflow, r.value);
            },
            obj.tag_external => {
                const ext: *obj.ExternalObject = @ptrCast(@alignCast(hdr));
                ext.class.finalize(ext.data);
            },
            else => obj.panicInternal("unknown object tag in freeObjectIterative"),
        }

        obj.freeRaw(hdr, obj.objectAllocByteSize(hdr));
    }
}

/// Mark an object and all heap objects reachable from it as persistent (`rc = 0`),
/// registering each newly persistent node so `deinitRuntime` can cleanly reclaim them.
pub fn markPersistent(root_obj: Obj) void {
    if (obj.isScalar(root_obj)) return;
    const root_hdr = obj.toPtr(root_obj);
    if (root_hdr.rc == 0) return;

    var work: std.ArrayList(*ObjectHeader) = .empty;
    defer work.deinit(obj.getAllocator());

    work.append(obj.getAllocator(), root_hdr) catch obj.panicOom();

    while (work.items.len > 0) {
        const hdr = work.pop().?;
        if (hdr.rc == 0) continue;
        hdr.rc = 0;
        obj.g_persistent_objs.append(obj.getAllocator(), hdr) catch obj.panicOom();

        const pushObj = struct {
            inline fn call(w: *std.ArrayList(*ObjectHeader), child: Obj) void {
                if (obj.isScalar(child)) return;
                const chdr = obj.toPtr(child);
                if (chdr.rc != 0) {
                    w.append(obj.getAllocator(), chdr) catch obj.panicOom();
                }
            }
        }.call;

        const tag = hdr.tag;
        if (tag <= obj.max_ctor_tag) {
            const ctor: *obj.CtorObject = @ptrCast(@alignCast(hdr));
            const n: usize = hdr.other;
            const objs = ctor.objsPtr();
            var i: usize = 0;
            while (i < n) : (i += 1) {
                pushObj(&work, objs[i]);
            }
        } else switch (tag) {
            obj.tag_closure => {
                const cl: *obj.ClosureObject = @ptrCast(@alignCast(hdr));
                const objs = cl.objsPtr();
                var i: usize = 0;
                while (i < cl.num_fixed) : (i += 1) {
                    pushObj(&work, objs[i]);
                }
            },
            obj.tag_array => {
                const arr: *obj.ArrayObject = @ptrCast(@alignCast(hdr));
                const data = arr.dataPtr();
                var i: usize = 0;
                while (i < arr.size) : (i += 1) {
                    pushObj(&work, data[i]);
                }
            },
            obj.tag_thunk => {
                const th: *obj.ThunkObject = @ptrCast(@alignCast(hdr));
                if (th.value != 0) pushObj(&work, @enumFromInt(th.value));
                if (th.closure != 0) pushObj(&work, @enumFromInt(th.closure));
            },
            obj.tag_task => {
                const tk: *obj.TaskObject = @ptrCast(@alignCast(hdr));
                pushObj(&work, tk.value);
            },
            obj.tag_ref => {
                const r: *obj.RefObject = @ptrCast(@alignCast(hdr));
                pushObj(&work, r.value);
            },
            obj.tag_sarray, obj.tag_string, obj.tag_mpz, obj.tag_external => {},
            else => {},
        }
    }
}

pub fn markMultiThreaded(o: Obj) void {
    // Tier-1 is single-threaded; no-op preserves reference counting semantics.
    _ = o;
}

/// Reclaim all persistent objects and reset module init flags.
/// Enables strict zero-leak checking under DebugAllocator / std.testing.allocator.
pub fn deinitRuntime() void {
    obj.runResetCallbacks();
    for (obj.g_persistent_objs.items) |hdr| {
        if (hdr.tag == obj.tag_mpz) {
            const mpz: *obj.MpzObject = @ptrCast(@alignCast(hdr));
            mpz.valuePtr().deinit();
        } else if (hdr.tag == obj.tag_external) {
            const ext: *obj.ExternalObject = @ptrCast(@alignCast(hdr));
            ext.class.finalize(ext.data);
        }
        obj.freeRaw(hdr, obj.objectAllocByteSize(hdr));
    }
    obj.g_persistent_objs.deinit(obj.getAllocator());
    obj.g_persistent_objs = .empty;
}
