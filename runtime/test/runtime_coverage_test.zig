const std = @import("std");
const builtin = @import("builtin");
const rt = @import("lean_rt");

var g_external_finalized_count: usize = 0;

fn testExternalFinalize(data: ?*anyopaque) callconv(.c) void {
    if (data) |p| {
        const val: *usize = @ptrCast(@alignCast(p));
        g_external_finalized_count += val.*;
    }
}

fn testExternalForeach(_: ?*anyopaque, _: rt.Obj) callconv(.c) void {}

var g_test_ext_class: rt.object.ExternalClass = .{
    .finalize = &testExternalFinalize,
    .foreach = &testExternalForeach,
};

fn noopResetCb() void {}
fn noopPanicHook(_: []const u8) void {}

test "Coverage: object.zig, rc.zig, ExternalObject finalizer, scalar ctor fields, CallGuard" {
    rt.init(std.testing.allocator);
    defer rt.deinit();

    // Scalar & pointer classification
    const sc = rt.box(123);
    try std.testing.expect(rt.object.isScalar(sc));
    try std.testing.expectEqual(@as(u8, 1), rt.isScalarU8(sc));
    try std.testing.expectEqual(@as(u8, 0), rt.isExclusiveObj(sc));

    // Constructor with 1 obj field + scalar payload (u16, f32, usize via separate ctor)
    const c = rt.allocCtor(3, 1, @sizeOf(u16) + @sizeOf(f32));
    const inner = rt.mkString("inner");
    rt.ctorSet(c, 0, inner);
    rt.ctorSetUint16(c, @sizeOf(rt.Obj), 0xBEEF);
    rt.ctorSetFloat32(c, @sizeOf(rt.Obj) + @sizeOf(u16), 3.25);

    try std.testing.expect(!rt.object.isScalar(c));
    try std.testing.expectEqual(@as(u8, 0), rt.isScalarU8(c));
    try std.testing.expectEqual(@as(u8, 1), rt.isExclusiveObj(c));
    try std.testing.expectEqual(@as(u8, 3), rt.object.ptrTag(c));
    try std.testing.expectEqual(@as(u8, 1), rt.object.ptrOther(c));
    try std.testing.expectEqual(@as(usize, 1), rt.object.ctorNumObjs(c));
    try std.testing.expectEqual(c, rt.object.fromPtr(rt.object.toPtr(c)));
    try std.testing.expect(rt.object.objectAllocByteSize(rt.object.toPtr(c)) > 0);
    const c_ptr = rt.object.toCtor(c);
    try std.testing.expectEqual(inner, c_ptr.objsPtr()[0]);
    try std.testing.expect(@intFromPtr(c_ptr.scalarBasePtr()) == @intFromPtr(c_ptr.objsPtr()));
    try std.testing.expectEqual(@as(u16, 0xBEEF), rt.ctorGetUint16(c, @sizeOf(rt.Obj)));
    try std.testing.expectApproxEqAbs(@as(f32, 3.25), rt.ctorGetFloat32(c, @sizeOf(rt.Obj) + @sizeOf(u16)), 1e-6);

    // rc.ctorRelease releases child and zeroes slot
    rt.rc.ctorRelease(c, 0);
    try std.testing.expectEqual(rt.box(0), rt.ctorGet(c, 0));
    rt.rc.decRefKnown(c, 1);

    // boxUsize / unboxUsize / ctorGetUsize / ctorSetUsize / boxFloat32 / unboxFloat32
    const bu = rt.boxUsize(0x12345678);
    try std.testing.expectEqual(@as(usize, 0x12345678), rt.unboxUsize(bu));
    rt.ctorSetUsize(bu, 0, 0x55AA);
    try std.testing.expectEqual(@as(usize, 0x55AA), rt.ctorGetUsize(bu, 0));
    rt.dec(bu);

    const bf32 = rt.boxFloat32(-7.5);
    try std.testing.expectApproxEqAbs(@as(f32, -7.5), rt.unboxFloat32(bf32), 1e-6);
    rt.dec(bf32);

    // ExternalObject allocation, toExternal, and automatic finalizer invocation on dec
    g_external_finalized_count = 0;
    var ext_payload: usize = 42;
    const ext_hdr = rt.object.allocRaw(@sizeOf(rt.object.ExternalObject));
    ext_hdr.* = .{ .rc = 1, .cs_sz = 0, .other = 0, .tag = rt.object.tag_external };
    const ext_obj = rt.object.fromPtr(ext_hdr);
    const ext_ptr = rt.object.toExternal(ext_obj);
    ext_ptr.class = &g_test_ext_class;
    ext_ptr.data = @ptrCast(&ext_payload);
    try std.testing.expectEqual(@as(usize, @sizeOf(rt.object.ExternalObject)), rt.object.objectAllocByteSize(ext_hdr));
    rt.dec(ext_obj);
    try std.testing.expectEqual(@as(usize, 42), g_external_finalized_count);

    // Raw allocRaw/freeRaw, SpinLock, CallGuard, setPanicHook, registerResetCallback/runResetCallbacks
    const raw_hdr = rt.object.allocRaw(32);
    rt.object.freeRaw(raw_hdr, 32);

    var lk: rt.object.SpinLock = .{};
    lk.lock();
    lk.unlock();

    {
        const guard = rt.CallGuard.enter();
        defer guard.leave();
        try std.testing.expect(rt.object.g_active_calls >= 1);
    }

    rt.setPanicHook(&noopPanicHook);
    rt.setPanicHook(null);
    rt.registerResetCallback(&noopResetCb);
    rt.object.runResetCallbacks();

    // rc classifiers
    const st_s = rt.mkString("rc-check");
    try std.testing.expectEqual(@as(i32, 1), rt.rc.readRc(rt.object.toPtr(st_s)));
    try std.testing.expect(!rt.rc.isUnfrozenMtRc(1));
    try std.testing.expect(rt.rc.isUnfrozenMtRc(-1));
    try std.testing.expect(rt.rc.isPersistentRc(0));
    try std.testing.expect(!rt.rc.isPersistentRc(1));
    rt.dec(st_s);
}

test "Coverage: array.zig (Array, ByteArray, FloatArray, linear marks, COW, OOB panic)" {
    rt.init(std.testing.allocator);
    defer rt.deinit();

    // allocArray, arraySz, mkArray (n=0, n=3), arrayMarkLinear, arrayPropagateMark
    const a_empty = rt.array.allocArray(0, 2);
    _ = rt.object.toArray(a_empty).dataPtr();
    try std.testing.expectEqual(@as(usize, 0), rt.unbox(rt.arraySz(a_empty)));

    const a0 = rt.mkArray(rt.box(0), rt.mkString("dropped"));
    try std.testing.expectEqual(@as(usize, 0), rt.arraySizeRaw(a0));
    rt.dec(a0);

    var a3 = rt.mkArray(rt.box(3), rt.mkString("elem"));
    try std.testing.expectEqual(@as(usize, 3), rt.arraySizeRaw(a3));
    a3 = rt.arrayFset(a3, rt.box(1), rt.mkString("mid"));
    a3 = rt.arrayUswap(a3, 0, 1);
    a3 = rt.arrayFswap(a3, rt.box(1), rt.box(2));
    a3 = rt.arraySwap(a3, rt.box(0), rt.box(2));
    a3 = rt.arraySwap(a3, rt.box(0), rt.box(99)); // OOB no-op
    try std.testing.expectEqualStrings("elem", rt.stringBytes(rt.arrayUgetBorrowed(a3, 0)));

    // arrayMarkLinear & arrayPropagateMark
    const unmarked = rt.mkEmptyArray();
    var dst_a = rt.mkEmptyArray();
    dst_a = rt.arrayPropagateMark(unmarked, dst_a);
    try std.testing.expectEqual(@as(u8, 0), rt.object.ptrOther(dst_a) & rt.object.linear_mark_mask);
    const marked = rt.arrayMarkLinear(unmarked);
    dst_a = rt.arrayPropagateMark(marked, dst_a);
    try std.testing.expect((rt.object.ptrOther(dst_a) & rt.object.linear_mark_mask) != 0);
    rt.dec(marked);
    rt.dec(dst_a);

    // copyExpandArray (shared path) & ensureExclusiveArray
    rt.inc(a3);
    const a3_copy = rt.array.copyExpandArray(a3, true);
    const a3_excl = rt.array.ensureExclusiveArray(a3_copy);
    rt.dec(a3_excl);

    // arrayGetBorrowed (in-bounds & OOB with stderr capture), arrayGetPanic, arraySetPanic
    rt.captureStart();
    const b_in = rt.arrayGetBorrowed(rt.box(999), a3, rt.box(0));
    try std.testing.expectEqualStrings("elem", rt.stringBytes(b_in));
    const b_oob = rt.arrayGetBorrowed(rt.box(999), a3, rt.box(50));
    try std.testing.expectEqual(@as(usize, 999), rt.unbox(b_oob));
    const p_get = rt.arrayGetPanic(rt.box(77));
    try std.testing.expectEqual(@as(usize, 77), rt.unbox(p_get));
    a3 = rt.arraySetPanic(a3, rt.mkString("oob-val"));
    try std.testing.expect(std.mem.indexOf(u8, rt.capturedStderr(), "Error: index out of bounds") != null);
    rt.captureStop();
    rt.dec(a3);

    // SArray & ByteArray full coverage
    const sa = rt.array.allocSArray(1, 0, 4);
    _ = rt.object.toSArray(sa).dataPtr();
    try std.testing.expectEqual(@as(u8, 1), rt.array.sarrayElemSize(sa));
    try std.testing.expectEqual(@as(usize, 0), rt.array.sarraySizeRaw(sa));
    try std.testing.expectEqual(@as(usize, 0), rt.unbox(rt.sarraySize(sa)));
    const sa_c = rt.array.copySArray(sa, 8);
    var sa_e = rt.array.sarrayEnsureExclusive(sa_c);
    var sa_dst = rt.mkEmptyByteArray(rt.box(2));
    sa_dst = rt.sarrayPropagateMark(sa_e, sa_dst);
    sa_e = rt.sarrayMarkLinear(sa_e);
    sa_dst = rt.sarrayPropagateMark(sa_e, sa_dst);
    try std.testing.expect((rt.object.ptrOther(sa_dst) & rt.object.linear_mark_mask) != 0);
    try std.testing.expectEqual(@as(u8, 1), rt.sarrayDecEq(sa_e, sa_dst));
    rt.dec(sa_e);
    rt.dec(sa_dst);

    var ba = rt.mkEmptyByteArray(rt.box(4));
    ba = rt.byteArrayPush(ba, 10);
    ba = rt.byteArrayPush(ba, 20);
    ba = rt.byteArrayPush(ba, 30);
    try std.testing.expectEqual(@as(u8, 20), rt.byteArrayUget(ba, 1));
    ba = rt.byteArrayUset(ba, 0, 11);
    ba = rt.byteArrayFset(ba, rt.box(1), 22);
    ba = rt.byteArraySet(ba, rt.box(2), 33);
    ba = rt.byteArraySet(ba, rt.box(99), 44); // OOB no-op
    try std.testing.expectEqual(@as(u8, 11), rt.byteArrayUget(ba, 0));
    try std.testing.expectEqual(@as(u8, 22), rt.byteArrayUget(ba, 1));
    try std.testing.expectEqual(@as(u8, 33), rt.byteArrayUget(ba, 2));
    try std.testing.expect(rt.byteArrayHash(ba) != 0);
    const ba2 = rt.byteArrayCopySlice(ba, rt.box(0), rt.mkEmptyByteArray(rt.box(3)), rt.box(0), rt.box(3), 1);
    try std.testing.expectEqual(@as(u8, 1), rt.sarrayDecEq(ba, ba2));
    rt.dec(ba2);
    const ba_arr = rt.byteArrayData(ba);
    try std.testing.expectEqual(@as(usize, 3), rt.arraySizeRaw(ba_arr));
    rt.dec(ba_arr);

    // FloatArray full coverage
    var fa = rt.mkEmptyFloatArray(rt.box(2));
    fa = rt.floatArrayPush(fa, 1.5);
    fa = rt.floatArrayPush(fa, 2.5);
    fa = rt.floatArrayPush(fa, 3.5);
    try std.testing.expectEqual(@as(usize, 3), rt.unbox(rt.floatArraySize(fa)));
    try std.testing.expectApproxEqAbs(@as(f64, 1.5), rt.floatArrayUget(fa, 0), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), rt.floatArrayFget(fa, rt.box(1)), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5), rt.floatArrayGet(fa, rt.box(2)), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), rt.floatArrayGet(fa, rt.box(99)), 1e-12);
    fa = rt.floatArrayUset(fa, 0, 10.5);
    fa = rt.floatArrayFset(fa, rt.box(1), 20.5);
    fa = rt.floatArraySet(fa, rt.box(2), 30.5);
    fa = rt.floatArraySet(fa, rt.box(99), 40.5);
    const fa_arr = rt.floatArrayData(fa);
    const fa_back = rt.floatArrayMk(fa_arr);
    try std.testing.expectApproxEqAbs(@as(f64, 30.5), rt.floatArrayUget(fa_back, 2), 1e-12);
    rt.dec(fa_back);
}

fn sumArity18(args: [*]rt.Obj) rt.Obj {
    var total: usize = 0;
    for (0..18) |i| {
        total += rt.unbox(args[i]);
    }
    return rt.box(total);
}

test "Coverage: closure.zig introspection and applyM (>16 args)" {
    rt.init(std.testing.allocator);
    defer rt.deinit();

    const cl = rt.allocClosure(@ptrCast(&sumArity18), 18, 2);
    rt.closureSet(cl, 0, rt.box(1));
    rt.closureSet(cl, 1, rt.box(2));
    try std.testing.expectEqual(rt.box(1), rt.object.toClosure(cl).objsPtr()[0]);
    try std.testing.expectEqual(@as(u16, 18), rt.closure.closureArity(cl));
    try std.testing.expectEqual(@as(u16, 2), rt.closure.closureNumFixed(cl));
    try std.testing.expectEqual(rt.box(2), rt.closure.closureGet(cl, 1));
    try std.testing.expectEqual(@as(*const anyopaque, @ptrCast(&sumArity18)), rt.closure.closureFun(cl));

    var rem: [16]rt.Obj = undefined;
    for (0..16) |i| rem[i] = rt.box(i + 3);
    rt.inc(cl);
    const res = rt.applyM(cl, 16, &rem);
    // 1 + 2 + ... + 18 = 171
    try std.testing.expectEqual(@as(usize, 171), rt.unbox(res));
    const res_slice = rt.closure.applySlice(cl, &rem);
    try std.testing.expectEqual(@as(usize, 171), rt.unbox(res_slice));
}

test "Coverage: string.zig, nat_int.zig, thunk_ref.zig, io_shim.zig, scalar.zig metadata" {
    rt.init(std.testing.allocator);
    defer rt.deinit();

    // string.zig extras
    const s_raw = rt.string.allocString(4, 8, 3);
    const s_ptr = rt.object.toStringObj(s_raw);
    @memcpy(s_ptr.dataPtr()[0..4], "abc\x00");
    try std.testing.expectEqual(@as(usize, 4), rt.string.stringSize(s_raw));
    try std.testing.expectEqual(@as(usize, 3), rt.string.stringLen(s_raw));
    try std.testing.expectEqual(@as(u8, 'b'), rt.stringUgetByteFast(s_raw, 1));
    try std.testing.expect(rt.string.isCharBoundary("abc", 2));
    try std.testing.expectEqual(@as(usize, 3), rt.string.utf8CountCodepoints("abc"));
    try std.testing.expect(rt.string.hashBytes("abc") != 0);

    const opt_ok = rt.stringUtf8GetOpt(s_raw, rt.box(1));
    try std.testing.expectEqual(@as(usize, 1), rt.objTag(opt_ok));
    try std.testing.expectEqual(@as(u32, 'b'), rt.unboxUint32(rt.ctorGet(opt_ok, 0)));
    rt.dec(opt_ok);
    const opt_oob = rt.stringUtf8GetOpt(s_raw, rt.box(99));
    try std.testing.expectEqual(@as(usize, 0), rt.objTag(opt_oob));

    var s_copy = rt.string.copyString(s_raw, 16);
    s_copy = rt.string.stringEnsureExclusive(s_copy);
    var s_dst = rt.mkStringFromBytesUnchecked("xyz");
    s_dst = rt.stringPropagateMark(s_copy, s_dst);
    s_copy = rt.stringMarkLinear(s_copy);
    s_dst = rt.stringPropagateMark(s_copy, s_dst);
    try std.testing.expect((rt.object.ptrOther(s_dst) & rt.object.linear_mark_mask) != 0);
    rt.dec(s_copy);
    rt.dec(s_dst);

    const s_tmp = rt.mkString("utf8-ok");
    const ba_valid = rt.stringToUtf8(s_tmp);
    rt.dec(s_tmp);
    try std.testing.expectEqual(@as(u8, 1), rt.stringValidateUtf8(ba_valid));
    const s_round = rt.stringFromUtf8Unchecked(ba_valid);
    try std.testing.expectEqualStrings("utf8-ok", rt.stringBytes(s_round));
    rt.dec(s_round);

    // nat_int.zig extras (small & big MPZ)
    const big_n = rt.cstrToNat("123456789012345678901234567890");
    try std.testing.expect(!rt.object.toMpz(big_n).valuePtr().eqlZero());
    const small_u = rt.nat_int.usizeToNat(99);
    try std.testing.expectEqual(@as(usize, 99), rt.unbox(small_u));
    try std.testing.expect(rt.natSizeInBytes(big_n) >= 12);
    try std.testing.expectEqual(@as(usize, @sizeOf(usize)), rt.natSizeInBytes(rt.box(5)));
    const succ_small = rt.natSucc(rt.box(41));
    try std.testing.expectEqual(@as(usize, 42), rt.unbox(succ_small));
    const succ_big = rt.natSucc(big_n);
    const dec_str = try rt.nat_int.natToDecimalAlloc(std.testing.allocator, succ_big);
    defer std.testing.allocator.free(dec_str);
    try std.testing.expectEqualStrings("123456789012345678901234567891", dec_str);
    rt.dec(succ_big);

    const u64_n = rt.uint64ToNat(0xFFFF_FFFF_FFFF_FFFE);
    try std.testing.expectEqual(@as(u8, 0xFE), rt.uint8OfNat(u64_n));
    try std.testing.expectEqual(@as(u16, 0xFFFE), rt.uint16OfNat(u64_n));
    rt.inc(u64_n);
    try std.testing.expectEqual(@as(u8, 0xFE), rt.uint8OfNatMk(u64_n));
    rt.inc(u64_n);
    try std.testing.expectEqual(@as(u16, 0xFFFE), rt.uint16OfNatMk(u64_n));
    rt.inc(u64_n);
    try std.testing.expectEqual(@as(u32, 0xFFFF_FFFE), rt.uint32OfNatMk(u64_n));
    try std.testing.expectEqual(@as(usize, std.math.maxInt(usize) - 1), rt.usizeOfNatMk(u64_n));

    const neg_big = rt.cstrToInt("-999999999999999999999999999");
    try std.testing.expectEqual(@as(u8, 0), rt.intDecNonneg(neg_big));
    const pos_i = rt.nat_int.intToInt(120);
    try std.testing.expectEqual(@as(u8, 1), rt.intDecNonneg(pos_i));
    const q_exact = rt.intDivExact(pos_i, rt.nat_int.intToInt(6));
    try std.testing.expectEqual(@as(usize, 20), rt.unbox(rt.intToNat(q_exact)));
    rt.dec(neg_big);
    rt.dec(big_n);

    // thunk_ref.zig extras
    const tp = rt.thunkPure(rt.box(55));
    _ = rt.object.toThunk(tp);
    try std.testing.expectEqual(@as(usize, 55), rt.unbox(rt.thunkGet(tp)));
    rt.dec(tp);

    const tk = rt.taskPure(rt.box(88));
    _ = rt.object.toTask(tk);
    try std.testing.expectEqual(@as(usize, 88), rt.unbox(rt.taskGetOwn(tk)));

    const r1 = rt.stMkRef(rt.box(1));
    _ = rt.object.toRef(r1);
    const r2 = rt.stMkRef(rt.box(1));
    try std.testing.expectEqual(@as(u8, 1), rt.stRefPtrEq(r1, r1));
    try std.testing.expectEqual(@as(u8, 0), rt.stRefPtrEq(r1, r2));
    rt.dec(r1);
    rt.dec(r2);

    const ok_res = rt.ioResultMkOk(rt.mkString("taken"));
    const taken = rt.ioResultTakeValue(ok_res);
    try std.testing.expectEqualStrings("taken", rt.stringBytes(taken));
    rt.dec(taken);

    // io_shim.zig extras
    rt.captureStart();
    const s_out = rt.mkString("prim-out");
    const r_pout = rt.ioPrimPutStr(s_out);
    rt.dec(r_pout);
    const r_hp1 = rt.ioPrimHandlePutStr(rt.box(1), s_out);
    rt.dec(r_hp1);
    const r_hp2 = rt.ioPrimHandlePutStr(rt.box(2), s_out);
    rt.dec(r_hp2);
    const r_hf = rt.ioPrimHandleFlush(rt.box(1));
    rt.dec(r_hf);
    rt.dec(s_out);
    try std.testing.expectEqualStrings("prim-outprim-out", rt.capturedStdout());
    try std.testing.expectEqualStrings("prim-out", rt.capturedStderr());

    const g_so = rt.io_shim.ioPrimGetStdout();
    const g_se = rt.io_shim.ioPrimGetStderr();
    try std.testing.expect(rt.ioResultIsOk(g_so));
    try std.testing.expect(rt.ioResultIsOk(g_se));
    const se_stream = rt.ioResultGetValue(g_se);
    const se_write = rt.ctorGet(se_stream, 2);
    rt.inc(se_write);
    const s_e = rt.mkString("err-bytes");
    const ba_e = rt.stringToUtf8(s_e);
    rt.dec(s_e);
    const w_res = rt.apply2(se_write, ba_e, rt.box(0));
    rt.dec(w_res);
    rt.dec(g_so);
    rt.dec(g_se);
    try std.testing.expect(std.mem.indexOf(u8, rt.capturedStderr(), "err-bytes") != null);
    rt.captureStop();

    try std.testing.expectEqual(@as(u8, 0), rt.ioInitializing());
    rt.io_shim.ioMarkEndInitialization();
    const u_err = rt.mkIoUserError(rt.mkString("boom"));
    const e_res = rt.ioResultMkError(u_err);
    try std.testing.expect(rt.ioResultIsError(e_res));
    rt.dec(e_res);

    const unsup0 = rt.io_shim.ioUnsupported("tier2_op0");
    try std.testing.expect(rt.ioResultIsError(unsup0));
    rt.dec(unsup0);
    const unsup1 = rt.io_shim.ioPrimUnsupported1("tier2_op", rt.mkString("arg"));
    try std.testing.expect(rt.ioResultIsError(unsup1));
    rt.dec(unsup1);

    const plat_sum = rt.systemPlatformWindows(rt.box(0)) + rt.systemPlatformOsx(rt.box(0)) +
        rt.systemPlatformLinux(rt.box(0)) + rt.systemPlatformEmscripten(rt.box(0));
    try std.testing.expect(plat_sum <= 1);
    try std.testing.expectEqual(@as(u32, 1), rt.internalGetHardwareConcurrency(rt.box(0)));

    // scalar.zig metadata, debug, panic, runtime hints, and platform-width USz/ISz boundaries
    try std.testing.expectEqual(@intFromEnum(rt.box(7)), rt.scalar.ptrAddr(rt.box(7)));
    try std.testing.expectEqual(@as(u64, 1723), rt.scalar.nameHash(rt.box(0)));
    try std.testing.expectEqual(@as(usize, 5), rt.scalar.hashmapMkIdx(rt.box(16), 21));
    try std.testing.expectEqual(@as(usize, 5), rt.scalar.hashsetMkIdx(rt.box(16), 21));
    try std.testing.expectEqual(@as(u32, 'A'), rt.scalar.charDefaultValue());
    try std.testing.expectEqual(@as(usize, 256), rt.unbox(rt.scalar.getMaxCtorFields(rt.box(0))));
    try std.testing.expectEqual(@as(usize, 1024), rt.unbox(rt.scalar.getMaxCtorScalarsSize(rt.box(0))));
    try std.testing.expectEqual(@as(usize, @sizeOf(usize)), rt.unbox(rt.scalar.getUsizeSize(rt.box(0))));
    try std.testing.expectEqual(@as(usize, 243), rt.unbox(rt.scalar.getMaxCtorTag(rt.box(0))));
    try std.testing.expectEqual(@as(usize, 4), rt.unbox(rt.scalar.versionGetMajor(rt.box(0))));
    try std.testing.expectEqual(@as(usize, 35), rt.unbox(rt.scalar.versionGetMinor(rt.box(0))));
    try std.testing.expectEqual(@as(usize, 0), rt.unbox(rt.scalar.versionGetPatch(rt.box(0))));
    try std.testing.expectEqual(@as(u8, 1), rt.scalar.versionGetIsRelease(rt.box(0)));
    const spec_desc = rt.scalar.versionGetSpecialDesc(rt.box(0));
    try std.testing.expectEqualStrings("lean2zig", rt.stringBytes(spec_desc));
    rt.dec(spec_desc);
    try std.testing.expectEqual(@as(u8, 0), rt.scalar.internalIsStage0(rt.box(0)));
    try std.testing.expectEqual(@as(u8, 0), rt.scalar.internalHasLlvmBackend(rt.box(0)));
    try std.testing.expectEqual(rt.box(0), rt.scalar.leanSorry(0));

    // dbgTraceIfShared, dbgStackTrace, panicFn, runtimeHold/Forget/MarkPersistent/MarkMultiThreaded
    rt.captureStart();
    const shared_s = rt.mkString("shared");
    const tag_s = rt.mkString("tag");
    rt.inc(shared_s);
    const d1 = rt.scalar.dbgTraceIfShared(tag_s, shared_s);
    try std.testing.expectEqual(shared_s, d1);
    try std.testing.expect(std.mem.indexOf(u8, rt.capturedStderr(), "shared RC tag") != null);
    rt.dec(tag_s);
    rt.dec(shared_s);
    rt.dec(shared_s);
    const pf = rt.scalar.panicFn(rt.box(123), rt.mkString("soft-panic"));
    try std.testing.expectEqual(@as(usize, 123), rt.unbox(pf));
    try std.testing.expect(std.mem.indexOf(u8, rt.capturedStderr(), "soft-panic") != null);
    rt.captureStop();

    const st_cl = rt.allocClosure(@ptrCast(&dbgStackBody), 1, 0);
    try std.testing.expectEqual(@as(usize, 777), rt.unbox(rt.scalar.dbgStackTrace(st_cl)));

    const hold_s = rt.mkString("hold-me");
    try std.testing.expectEqual(rt.box(0), rt.scalar.runtimeHold(hold_s));
    try std.testing.expectEqual(rt.box(0), rt.scalar.runtimeForget(hold_s));
    const mt_s = rt.scalar.runtimeMarkMultiThreaded(rt.mkString("mt-hint"));
    try std.testing.expect(rt.rc.isMultiThreaded(mt_s));
    rt.dec(mt_s);
    const pers_s = rt.scalar.runtimeMarkPersistent(rt.mkString("pers-hint"));
    try std.testing.expect(rt.rc.isPersistent(pers_s));

    // Platform-width USz & ISz boundary checks (x64 & x86 32-bit)
    const min_isz: usize = @bitCast(@as(isize, std.math.minInt(isize)));
    const neg1_isz: usize = @bitCast(@as(isize, -1));
    try std.testing.expectEqual(min_isz, rt.scalar.ISz.div(min_isz, neg1_isz));
    try std.testing.expectEqual(@as(usize, 0), rt.scalar.ISz.mod(min_isz, neg1_isz));
    try std.testing.expectEqual(@as(usize, 0), rt.scalar.USz.add(std.math.maxInt(usize), 1));
}

fn dbgStackBody(_: rt.Obj) rt.Obj {
    return rt.box(777);
}
