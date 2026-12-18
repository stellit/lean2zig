const std = @import("std");
const builtin = @import("builtin");
const obj = @import("object.zig");

const Obj = obj.Obj;
const ObjectHeader = obj.ObjectHeader;

// Sticky overflow & persistent-frozen thresholds matching Lean 4.35 `lean.h`:
// - rc > 0: single-threaded refcount (non-atomic fast path)
// - rc == 0: persistent / immortal object (originated as ST)
// - rc_sticky < rc < 0: multi-threaded object using atomic refcount (-1 = 1 ref, -2 = 2 refs, ...)
// - rc <= rc_sticky_drop: frozen sticky range (never freed; inc stops at rc <= rc_sticky)
// - rc_persistent_mt: sentinel inside (INT_MIN, rc_sticky) with 134M headroom on both sides,
//   used when `markPersistent` freezes an already-MT object atomically without racing with
//   concurrent atomic inc/dec operations.
const rc_inc_max: usize = 0x10000;
const rc_sticky: i32 = std.math.minInt(i32) + 0x10000000;
const rc_sticky_drop: i32 = std.math.minInt(i32) + 0x20000000;
const rc_persistent_mt: i32 = std.math.minInt(i32) + 0x08000000;
const rc_stuck_st: i32 = std.math.minInt(i32) + @as(i32, @intCast(rc_inc_max));

/// Atomic monotonic read of `hdr.rc` to avoid formal data races under Zig/C memory models
/// when classifying objects whose rc may be atomically modified by other threads (compiles to a plain load).
pub inline fn readRc(hdr: *const ObjectHeader) i32 {
    if (builtin.single_threaded) return hdr.rc;
    return @atomicLoad(i32, &hdr.rc, .monotonic);
}

pub inline fn isUnfrozenMtRc(rc_val: i32) bool {
    return rc_val < 0 and rc_val > rc_sticky_drop;
}

pub inline fn isPersistentRc(rc_val: i32) bool {
    return rc_val == 0 or rc_val <= rc_sticky;
}

pub fn isExclusive(o: Obj) bool {
    if (obj.isScalar(o)) return false;
    return readRc(obj.toPtr(o)) == 1;
}

pub fn isExclusiveObj(o: Obj) u8 {
    return if (isExclusive(o)) 1 else 0;
}

pub fn isShared(o: Obj) u8 {
    return if (isExclusive(o)) 0 else 1;
}

pub fn isPersistent(o: Obj) bool {
    if (obj.isScalar(o)) return false;
    return isPersistentRc(readRc(obj.toPtr(o)));
}

pub fn isMultiThreaded(o: Obj) bool {
    if (obj.isScalar(o)) return false;
    return isUnfrozenMtRc(readRc(obj.toPtr(o)));
}

pub fn incRef(o: Obj) void {
    incRefN(o, 1);
}

pub fn incRefN(o: Obj, n: usize) void {
    if (n == 0) return;
    const hdr = obj.toPtr(o);
    const cur = readRc(hdr);
    if (cur > 0) {
        const next: i64 = @as(i64, cur) + @as(i64, @intCast(n));
        if (next <= std.math.maxInt(i32)) {
            hdr.rc = @intCast(next);
        } else {
            // Freeze on overflow to preserve memory safety.
            hdr.rc = rc_stuck_st;
        }
    } else if (cur < 0 and cur > rc_sticky) {
        if (builtin.single_threaded) {
            const next: i64 = @as(i64, cur) - @as(i64, @intCast(n));
            hdr.rc = if (next > rc_sticky) @intCast(next) else rc_sticky;
        } else if (n <= rc_inc_max) {
            _ = @atomicRmw(i32, &hdr.rc, .Sub, @as(i32, @intCast(n)), .monotonic);
        } else {
            var expected = @atomicLoad(i32, &hdr.rc, .monotonic);
            while (expected < 0 and expected > rc_sticky) {
                const next: i64 = @as(i64, expected) - @as(i64, @intCast(n));
                const target: i32 = if (next > rc_sticky) @intCast(next) else rc_sticky;
                if (@cmpxchgWeak(i32, &hdr.rc, expected, target, .monotonic, .monotonic)) |actual| {
                    expected = actual;
                } else {
                    break;
                }
            }
        }
    }
}

pub fn inc(o: Obj) void {
    if (!obj.isScalar(o)) incRef(o);
}

pub fn incN(o: Obj, n: usize) void {
    if (!obj.isScalar(o)) incRefN(o, n);
}

/// Decrement reference count of `hdr`; returns `true` iff `hdr` just reached 0 references
/// and is now exclusively owned by this thread for deallocation.
inline fn decHeader(hdr: *ObjectHeader) bool {
    const cur = readRc(hdr);
    if (cur > 1) {
        hdr.rc = cur - 1;
        return false;
    }
    if (cur == 1) {
        return true;
    }
    if (cur == 0) {
        return false;
    }
    // Negative RC: multi-threaded or frozen sticky/persistent.
    if (cur <= rc_sticky_drop) {
        return false;
    }
    if (builtin.single_threaded) {
        const next = cur + 1;
        hdr.rc = next;
        return next == 0;
    }
    const prev = @atomicRmw(i32, &hdr.rc, .Add, 1, .acq_rel);
    return prev == -1;
}

pub fn decRef(o: Obj) void {
    const hdr = obj.toPtr(o);
    if (decHeader(hdr)) {
        freeObjectIterative(hdr);
    }
}

pub fn dec(o: Obj) void {
    if (!obj.isScalar(o)) decRef(o);
}

pub fn decRefKnown(o: Obj, _: usize) void {
    decRef(o);
}

/// Immediately release the memory of an object whose children have already been handled
/// (used by Lean IR `.del` instruction, only emitted after `isExclusive` so `rc == 1`).
pub fn delObject(o: Obj) void {
    if (obj.isScalar(o)) return;
    const hdr = obj.toPtr(o);
    if (readRc(hdr) <= 0) return;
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
    if (decHeader(hdr)) {
        worklist.append(obj.getAllocator(), hdr) catch obj.panicOom();
    }
}

/// Iterative deallocation to prevent stack overflow on deeply nested data structures
/// such as long linked lists or unbalanced trees. Handles both ST and MT objects.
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
                if (decHeader(chdr)) {
                    if (s_len.* < s_buf.len) {
                        s_buf[s_len.*] = chdr;
                        s_len.* += 1;
                    } else {
                        ov.append(obj.getAllocator(), chdr) catch obj.panicOom();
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
                if (th.closure > 1) enqueue(&stack_buf, &stack_len, &overflow, @enumFromInt(th.closure));
            },
            obj.tag_task => {
                const tk: *obj.TaskObject = @ptrCast(@alignCast(hdr));
                enqueue(&stack_buf, &stack_len, &overflow, tk.value);
            },
            obj.tag_ref => {
                const r: *obj.RefObject = @ptrCast(@alignCast(hdr));
                if (r.value != 0) enqueue(&stack_buf, &stack_len, &overflow, @enumFromInt(r.value));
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

/// Promote a single-threaded object graph (`rc > 0`) to multi-threaded atomic RC (`rc = -rc`)
/// before publishing it into a shared `IO.Ref` or `Thunk`. Stops at persistent (`0`) or
/// already-MT (`< 0`) subgraphs; requires NO global lock because ST nodes are thread-private.
pub fn markMultiThreaded(root_obj: Obj) void {
    if (obj.isScalar(root_obj)) return;
    const root_hdr = obj.toPtr(root_obj);
    if (readRc(root_hdr) <= 0) return;

    var stack_buf: [64]*ObjectHeader = undefined;
    var stack_len: usize = 0;
    var overflow: std.ArrayList(*ObjectHeader) = .empty;
    defer overflow.deinit(obj.getAllocator());

    stack_buf[0] = root_hdr;
    stack_len = 1;

    while (stack_len > 0 or overflow.items.len > 0) {
        const hdr: *ObjectHeader = if (overflow.items.len > 0)
            overflow.pop().?
        else blk: {
            stack_len -= 1;
            break :blk stack_buf[stack_len];
        };

        const cur = readRc(hdr);
        if (cur <= 0) continue;
        // Negate ST refcount to enter atomic MT domain (exact count preserved across internal DAGs).
        hdr.rc = -cur;

        const pushIfSt = struct {
            inline fn call(
                s_buf: *[64]*ObjectHeader,
                s_len: *usize,
                ov: *std.ArrayList(*ObjectHeader),
                child: Obj,
            ) void {
                if (obj.isScalar(child)) return;
                const chdr = obj.toPtr(child);
                if (readRc(chdr) > 0) {
                    if (s_len.* < s_buf.len) {
                        s_buf[s_len.*] = chdr;
                        s_len.* += 1;
                    } else {
                        ov.append(obj.getAllocator(), chdr) catch obj.panicOom();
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
                pushIfSt(&stack_buf, &stack_len, &overflow, objs[i]);
            }
        } else switch (tag) {
            obj.tag_closure => {
                const cl: *obj.ClosureObject = @ptrCast(@alignCast(hdr));
                const objs = cl.objsPtr();
                var i: usize = 0;
                while (i < cl.num_fixed) : (i += 1) {
                    pushIfSt(&stack_buf, &stack_len, &overflow, objs[i]);
                }
            },
            obj.tag_array => {
                const arr: *obj.ArrayObject = @ptrCast(@alignCast(hdr));
                const data = arr.dataPtr();
                var i: usize = 0;
                while (i < arr.size) : (i += 1) {
                    pushIfSt(&stack_buf, &stack_len, &overflow, data[i]);
                }
            },
            obj.tag_thunk => {
                const th: *obj.ThunkObject = @ptrCast(@alignCast(hdr));
                if (th.value != 0) pushIfSt(&stack_buf, &stack_len, &overflow, @enumFromInt(th.value));
                if (th.closure > 1) pushIfSt(&stack_buf, &stack_len, &overflow, @enumFromInt(th.closure));
            },
            obj.tag_task => {
                const tk: *obj.TaskObject = @ptrCast(@alignCast(hdr));
                pushIfSt(&stack_buf, &stack_len, &overflow, tk.value);
            },
            obj.tag_ref => {
                const r: *obj.RefObject = @ptrCast(@alignCast(hdr));
                if (r.value != 0) pushIfSt(&stack_buf, &stack_len, &overflow, @enumFromInt(r.value));
            },
            obj.tag_sarray, obj.tag_string, obj.tag_mpz, obj.tag_external => {},
            else => {},
        }
    }
}

/// Mark an object graph as persistent so it stays alive until `deinitRuntime()`:
/// - ST nodes (`rc > 0`) are set to `rc = 0` and registered once in `g_persistent_objs`.
/// - Unfrozen MT nodes (`rc_sticky < rc < 0`) are atomically frozen via CAS to `rc_persistent_mt`
///   and registered once in `g_persistent_objs`, preventing both double-frees (O1) and UAF when
///   Lean IR elides `inc` on persistent global constants that happen to hold MT objects.
/// - Already persistent (`0`) or frozen (`<= rc_sticky`) nodes are idempotently skipped.
pub fn markPersistent(root_obj: Obj) void {
    if (obj.isScalar(root_obj)) return;
    const root_hdr = obj.toPtr(root_obj);
    if (isPersistentRc(readRc(root_hdr))) return;

    obj.g_rt_lock.lock();
    defer obj.g_rt_lock.unlock();

    if (isPersistentRc(readRc(root_hdr))) return;

    var work: std.ArrayList(*ObjectHeader) = .empty;
    defer work.deinit(obj.getAllocator());

    work.append(obj.getAllocator(), root_hdr) catch obj.panicOom();

    while (work.items.len > 0) {
        const hdr = work.pop().?;
        var cur = readRc(hdr);
        if (isPersistentRc(cur)) continue;

        if (cur > 0) {
            if (builtin.single_threaded) {
                hdr.rc = 0;
            } else {
                @atomicStore(i32, &hdr.rc, 0, .release);
            }
            obj.g_persistent_objs.append(obj.getAllocator(), hdr) catch obj.panicOom();
        } else {
            // Unfrozen MT node: atomically transition to `rc_persistent_mt` so concurrent atomic
            // inc/dec operations on other threads safely land in the frozen band without freeing it.
            // Do NOT traverse children of an MT node:
            // - No ST (`rc > 0`) node can exist underneath an MT node.
            // - The frozen MT node keeps its MT children alive until `deinitRuntime()` Phase 1
            //   releases them and Phase 2 frees the frozen shell itself.
            // - Skipping child traversal prevents racing with another thread concurrently
            //   evaluating an unevaluated MT `Thunk` and freeing its `closure`.
            if (builtin.single_threaded) {
                hdr.rc = rc_persistent_mt;
            } else {
                var froze = false;
                while (!isPersistentRc(cur)) {
                    if (@cmpxchgWeak(i32, &hdr.rc, cur, rc_persistent_mt, .acq_rel, .acquire)) |actual| {
                        cur = actual;
                    } else {
                        froze = true;
                        break;
                    }
                }
                if (!froze) continue;
            }
            obj.g_persistent_objs.append(obj.getAllocator(), hdr) catch obj.panicOom();
            continue;
        }

        const pushChild = struct {
            inline fn call(w: *std.ArrayList(*ObjectHeader), child: Obj) void {
                if (obj.isScalar(child)) return;
                const chdr = obj.toPtr(child);
                if (!isPersistentRc(readRc(chdr))) {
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
                pushChild(&work, objs[i]);
            }
        } else switch (tag) {
            obj.tag_closure => {
                const cl: *obj.ClosureObject = @ptrCast(@alignCast(hdr));
                const objs = cl.objsPtr();
                var i: usize = 0;
                while (i < cl.num_fixed) : (i += 1) {
                    pushChild(&work, objs[i]);
                }
            },
            obj.tag_array => {
                const arr: *obj.ArrayObject = @ptrCast(@alignCast(hdr));
                const data = arr.dataPtr();
                var i: usize = 0;
                while (i < arr.size) : (i += 1) {
                    pushChild(&work, data[i]);
                }
            },
            obj.tag_thunk => {
                const th: *obj.ThunkObject = @ptrCast(@alignCast(hdr));
                const v_bits = if (builtin.single_threaded) th.value else @atomicLoad(usize, &th.value, .acquire);
                const c_bits = if (builtin.single_threaded) th.closure else @atomicLoad(usize, &th.closure, .acquire);
                if (v_bits != 0) pushChild(&work, @enumFromInt(v_bits));
                if (c_bits > 1) pushChild(&work, @enumFromInt(c_bits));
            },
            obj.tag_task => {
                const tk: *obj.TaskObject = @ptrCast(@alignCast(hdr));
                pushChild(&work, tk.value);
            },
            obj.tag_ref => {
                const r: *obj.RefObject = @ptrCast(@alignCast(hdr));
                const v_bits = if (builtin.single_threaded) r.value else @atomicLoad(usize, &r.value, .acquire);
                if (v_bits != 0) {
                    const child: Obj = @enumFromInt(v_bits);
                    // Only freeze ST initial values of a newly persistent Ref; leave already-MT
                    // values unfrozen so subsequent `IO.Ref.set`/`modify` immediately reclaims them
                    // and `deinitRuntime()` Phase 1 releases the latest value at shutdown.
                    if (!obj.isScalar(child) and readRc(obj.toPtr(child)) > 0) {
                        work.append(obj.getAllocator(), obj.toPtr(child)) catch obj.panicOom();
                    }
                }
            },
            obj.tag_sarray, obj.tag_string, obj.tag_mpz, obj.tag_external => {},
            else => {},
        }
    }
}

inline fn releaseMtChildIfAny(child: Obj) void {
    if (obj.isScalar(child)) return;
    if (isUnfrozenMtRc(readRc(obj.toPtr(child)))) {
        decRef(child);
    }
}

/// Reclaim all process-level persistent objects (and any unfrozen MT values held in persistent
/// `IO.Ref`s) and reset module init flags. Must be called only when no Lean calls are in flight.
pub fn deinitRuntime() void {
    // N2 & O3: Dekker `.seq_cst` synchronization with `enterCall()` so concurrent finalize
    // or finalize-while-running always fails loudly instead of silent UAF.
    if (builtin.single_threaded) {
        if (obj.g_finalizing != 0) obj.panicInternal("concurrent lean_rt_finalize() detected");
        obj.g_finalizing = 1;
    } else {
        if (@cmpxchgStrong(u8, &obj.g_finalizing, 0, 1, .seq_cst, .seq_cst) != null) {
            obj.panicInternal("concurrent lean_rt_finalize() detected");
        }
    }
    defer if (builtin.single_threaded) {
        obj.g_finalizing = 0;
    } else {
        @atomicStore(u8, &obj.g_finalizing, 0, .seq_cst);
    };

    const active = if (builtin.single_threaded)
        obj.g_active_calls
    else
        @atomicLoad(u32, &obj.g_active_calls, .seq_cst);
    if (active != 0) {
        var msg_buf: [96]u8 = undefined;
        const msg = std.fmt.bufPrint(&msg_buf, "lean_rt_finalize() called while {d} Lean call(s) are still running", .{active}) catch
            "lean_rt_finalize() called while Lean calls are still running";
        obj.panicInternal(msg);
    }

    obj.runResetCallbacks();
    obj.g_rt_lock.lock();
    defer obj.g_rt_lock.unlock();

    // Phase 1: Release any unfrozen MT objects held inside persistent containers (e.g., IO.Ref values)
    // BEFORE freeing persistent object shells. Persistent (`0`) and frozen (`<= rc_sticky`) children
    // are skipped here and freed exactly once in Phase 2.
    for (obj.g_persistent_objs.items) |hdr| {
        const tag = hdr.tag;
        if (tag <= obj.max_ctor_tag) {
            const ctor: *obj.CtorObject = @ptrCast(@alignCast(hdr));
            const n: usize = hdr.other;
            const objs = ctor.objsPtr();
            var i: usize = 0;
            while (i < n) : (i += 1) {
                releaseMtChildIfAny(objs[i]);
                objs[i] = obj.box(0);
            }
        } else switch (tag) {
            obj.tag_closure => {
                const cl: *obj.ClosureObject = @ptrCast(@alignCast(hdr));
                const objs = cl.objsPtr();
                var i: usize = 0;
                while (i < cl.num_fixed) : (i += 1) {
                    releaseMtChildIfAny(objs[i]);
                    objs[i] = obj.box(0);
                }
            },
            obj.tag_array => {
                const arr: *obj.ArrayObject = @ptrCast(@alignCast(hdr));
                const data = arr.dataPtr();
                var i: usize = 0;
                while (i < arr.size) : (i += 1) {
                    releaseMtChildIfAny(data[i]);
                    data[i] = obj.box(0);
                }
            },
            obj.tag_thunk => {
                const th: *obj.ThunkObject = @ptrCast(@alignCast(hdr));
                if (th.value != 0) {
                    releaseMtChildIfAny(@enumFromInt(th.value));
                    th.value = 0;
                }
                if (th.closure > 1) {
                    releaseMtChildIfAny(@enumFromInt(th.closure));
                    th.closure = 0;
                }
            },
            obj.tag_task => {
                const tk: *obj.TaskObject = @ptrCast(@alignCast(hdr));
                releaseMtChildIfAny(tk.value);
                tk.value = obj.box(0);
            },
            obj.tag_ref => {
                const r: *obj.RefObject = @ptrCast(@alignCast(hdr));
                if (r.value != 0) {
                    releaseMtChildIfAny(@enumFromInt(r.value));
                    r.value = 0;
                }
            },
            else => {},
        }
    }

    // Phase 2: Free all persistent & frozen-MT shells exactly once.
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
