const std = @import("std");
const obj = @import("object.zig");
const rc = @import("rc.zig");

const Obj = obj.Obj;

pub fn allocClosure(fun: *const anyopaque, arity: u16, num_fixed: u16) Obj {
    const fixed_bytes = std.math.mul(usize, @as(usize, num_fixed), @sizeOf(Obj)) catch obj.panicOverflow();
    const total = std.math.add(usize, @sizeOf(obj.ClosureObject), fixed_bytes) catch obj.panicOverflow();
    if (total > std.math.maxInt(u16)) obj.panicOverflow();
    const hdr = obj.allocRaw(total);
    hdr.* = .{
        .rc = 1,
        .cs_sz = @intCast(total),
        .other = 0,
        .tag = obj.tag_closure,
    };
    const cl: *obj.ClosureObject = @ptrCast(@alignCast(hdr));
    cl.fun = fun;
    cl.arity = arity;
    cl.num_fixed = num_fixed;
    return obj.fromPtr(hdr);
}

pub inline fn closureSet(o: Obj, i: usize, v: Obj) void {
    const cl = obj.toClosure(o);
    std.debug.assert(i < cl.num_fixed);
    cl.objsPtr()[i] = v;
}

pub inline fn closureGet(o: Obj, i: usize) Obj {
    const cl = obj.toClosure(o);
    std.debug.assert(i < cl.num_fixed);
    return cl.objsPtr()[i];
}

pub inline fn closureArity(o: Obj) u16 {
    return obj.toClosure(o).arity;
}

pub inline fn closureNumFixed(o: Obj) u16 {
    return obj.toClosure(o).num_fixed;
}

pub inline fn closureFun(o: Obj) *const anyopaque {
    return obj.toClosure(o).fun;
}

fn invokeRaw(fun: *const anyopaque, arity: usize, args: []const Obj) Obj {
    std.debug.assert(args.len == arity);
    return switch (arity) {
        1 => (@as(*const fn (Obj) Obj, @ptrCast(@alignCast(fun))))(args[0]),
        2 => (@as(*const fn (Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1]),
        3 => (@as(*const fn (Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2]),
        4 => (@as(*const fn (Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3]),
        5 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4]),
        6 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5]),
        7 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5], args[6]),
        8 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7]),
        9 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8]),
        10 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9]),
        11 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10]),
        12 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11]),
        13 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11], args[12]),
        14 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11], args[12], args[13]),
        15 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11], args[12], args[13], args[14]),
        16 => (@as(*const fn (Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj, Obj) Obj, @ptrCast(@alignCast(fun))))(args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11], args[12], args[13], args[14], args[15]),
        else => blk: {
            // Functions with arity > 16 take a pointer to an argument array `[*]Obj`.
            const mut_args = obj.getAllocator().alloc(Obj, arity) catch obj.panicOom();
            defer obj.getAllocator().free(mut_args);
            @memcpy(mut_args, args);
            break :blk (@as(*const fn ([*]Obj) Obj, @ptrCast(@alignCast(fun))))(mut_args.ptr);
        },
    };
}

/// Core closure application consuming `f_obj` and every argument in `args`.
/// Handles exact application, under-application (PAP allocation), and over-application.
pub fn applySlice(f_obj: Obj, args: []const Obj) Obj {
    var cur_f = f_obj;
    var rem = args;

    while (rem.len > 0) {
        const cl = obj.toClosure(cur_f);
        const arity: usize = cl.arity;
        const fixed: usize = cl.num_fixed;
        const needed: usize = arity - fixed;
        const fixed_ptr = cl.objsPtr();

        if (rem.len < needed) {
            // Under-application: build a new closure holding existing fixed args + rem.
            const new_fixed: u16 = @intCast(fixed + rem.len);
            const new_cl = allocClosure(cl.fun, cl.arity, new_fixed);
            var i: usize = 0;
            while (i < fixed) : (i += 1) {
                const v = fixed_ptr[i];
                rc.inc(v);
                closureSet(new_cl, i, v);
            }
            for (rem, 0..) |a, j| {
                closureSet(new_cl, fixed + j, a);
            }
            rc.decRef(cur_f);
            return new_cl;
        }

        // Exact or over-application: assemble `arity` owned arguments and call `cl.fun`.
        var stack_buf: [32]Obj = undefined;
        const heap_buf: ?[]Obj = if (arity > stack_buf.len)
            (obj.getAllocator().alloc(Obj, arity) catch obj.panicOom())
        else
            null;
        defer if (heap_buf) |hb| obj.getAllocator().free(hb);

        const call_args: []Obj = if (heap_buf) |hb| hb else stack_buf[0..arity];

        const fun_ptr = cl.fun;
        if (rc.isExclusive(cur_f)) {
            // Fast path: move fixed args directly and free the closure shell without RC traffic.
            var i: usize = 0;
            while (i < fixed) : (i += 1) {
                call_args[i] = fixed_ptr[i];
            }
            obj.freeRaw(obj.toPtr(cur_f), obj.objectAllocByteSize(obj.toPtr(cur_f)));
        } else {
            var i: usize = 0;
            while (i < fixed) : (i += 1) {
                const v = fixed_ptr[i];
                rc.inc(v);
                call_args[i] = v;
            }
            rc.decRef(cur_f);
        }

        for (0..needed) |j| {
            call_args[fixed + j] = rem[j];
        }

        const res = invokeRaw(fun_ptr, arity, call_args);
        if (rem.len == needed) {
            return res;
        }
        cur_f = res;
        rem = rem[needed..];
    }
    return cur_f;
}

pub fn applyM(f: Obj, n: usize, args: [*]const Obj) Obj {
    return applySlice(f, args[0..n]);
}

pub fn apply1(f: Obj, a1: Obj) Obj {
    return applySlice(f, &.{a1});
}
pub fn apply2(f: Obj, a1: Obj, a2: Obj) Obj {
    return applySlice(f, &.{ a1, a2 });
}
pub fn apply3(f: Obj, a1: Obj, a2: Obj, a3: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3 });
}
pub fn apply4(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4 });
}
pub fn apply5(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5 });
}
pub fn apply6(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6 });
}
pub fn apply7(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj, a7: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6, a7 });
}
pub fn apply8(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj, a7: Obj, a8: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6, a7, a8 });
}
pub fn apply9(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj, a7: Obj, a8: Obj, a9: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6, a7, a8, a9 });
}
pub fn apply10(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj, a7: Obj, a8: Obj, a9: Obj, a10: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6, a7, a8, a9, a10 });
}
pub fn apply11(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj, a7: Obj, a8: Obj, a9: Obj, a10: Obj, a11: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11 });
}
pub fn apply12(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj, a7: Obj, a8: Obj, a9: Obj, a10: Obj, a11: Obj, a12: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12 });
}
pub fn apply13(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj, a7: Obj, a8: Obj, a9: Obj, a10: Obj, a11: Obj, a12: Obj, a13: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13 });
}
pub fn apply14(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj, a7: Obj, a8: Obj, a9: Obj, a10: Obj, a11: Obj, a12: Obj, a13: Obj, a14: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14 });
}
pub fn apply15(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj, a7: Obj, a8: Obj, a9: Obj, a10: Obj, a11: Obj, a12: Obj, a13: Obj, a14: Obj, a15: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15 });
}
pub fn apply16(f: Obj, a1: Obj, a2: Obj, a3: Obj, a4: Obj, a5: Obj, a6: Obj, a7: Obj, a8: Obj, a9: Obj, a10: Obj, a11: Obj, a12: Obj, a13: Obj, a14: Obj, a15: Obj, a16: Obj) Obj {
    return applySlice(f, &.{ a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15, a16 });
}
