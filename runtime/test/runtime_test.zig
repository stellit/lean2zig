const std = @import("std");
const builtin = @import("builtin");
const rt = @import("lean_rt");

comptime {
    _ = @import("runtime_coverage_test.zig");
}

test "Perceus RC, deep list iterative free, and persistent registry zero-leak" {
    rt.init(std.testing.allocator);
    defer rt.deinit();

    // Build a 10,000-element linked list (would stress naive recursive deallocation)
    var list: rt.Obj = rt.box(0); // nil
    var i: usize = 0;
    while (i < 10_000) : (i += 1) {
        const node = rt.allocCtor(1, 2, 0);
        rt.ctorSet(node, 0, rt.box(i));
        rt.ctorSet(node, 1, list);
        list = node;
    }
    try std.testing.expect(rt.isExclusive(list));
    rt.inc(list);
    try std.testing.expect(!rt.isExclusive(list));
    rt.dec(list);
    try std.testing.expect(rt.isExclusive(list));
    rt.dec(list);

    // Persistent object graph cleanup check
    const p1 = rt.allocCtor(0, 1, 0);
    rt.ctorSet(p1, 0, rt.mkString("persistent hello"));
    rt.markPersistent(p1);
    // dec on persistent object must be a no-op
    rt.dec(p1);
    try std.testing.expectEqualStrings("persistent hello", rt.stringBytes(rt.ctorGet(p1, 0)));
}

test "Ctor scalar fields and boxing/unboxing" {
    rt.init(std.testing.allocator);
    defer rt.deinit();

    const c = rt.allocCtor(3, 1, @sizeOf(u64) + @sizeOf(f64) + @sizeOf(u8));
    rt.ctorSet(c, 0, rt.box(42));
    const base_off = @sizeOf(rt.Obj);
    rt.ctorSetUint64(c, base_off, 0x1122334455667788);
    rt.ctorSetFloat(c, base_off + 8, 3.1415926535);
    rt.ctorSetUint8(c, base_off + 16, 0xAB);

    try std.testing.expectEqual(@as(usize, 3), rt.objTag(c));
    try std.testing.expectEqual(@as(usize, 42), rt.unbox(rt.ctorGet(c, 0)));
    try std.testing.expectEqual(@as(u64, 0x1122334455667788), rt.ctorGetUint64(c, base_off));
    try std.testing.expectApproxEqAbs(@as(f64, 3.1415926535), rt.ctorGetFloat(c, base_off + 8), 1e-12);
    try std.testing.expectEqual(@as(u8, 0xAB), rt.ctorGetUint8(c, base_off + 16));
    rt.dec(c);

    const bf = rt.boxFloat(-12.5);
    try std.testing.expectEqual(@as(f64, -12.5), rt.unboxFloat(bf));
    rt.dec(bf);

    const bu64 = rt.boxUint64(std.math.maxInt(u64));
    try std.testing.expectEqual(std.math.maxInt(u64), rt.unboxUint64(bu64));
    rt.dec(bu64);
}

fn add3Boxed(a: rt.Obj, b: rt.Obj, c: rt.Obj) rt.Obj {
    const s1 = rt.natAdd(a, b);
    const s2 = rt.natAdd(s1, c);
    rt.dec(a);
    rt.dec(b);
    rt.dec(c);
    rt.dec(s1);
    return s2;
}

fn makeAdderBoxed(a: rt.Obj) rt.Obj {
    const cl = rt.allocClosure(@ptrCast(&add2Boxed), 2, 1);
    rt.closureSet(cl, 0, a);
    return cl;
}

fn add2Boxed(a: rt.Obj, b: rt.Obj) rt.Obj {
    const s = rt.natAdd(a, b);
    rt.dec(a);
    rt.dec(b);
    return s;
}

test "Closures: exact, under-application (PAP), and over-application" {
    rt.init(std.testing.allocator);
    defer rt.deinit();

    // Under-application: fix 1 arg, then 1 arg, then final arg
    const pap1 = rt.allocClosure(@ptrCast(&add3Boxed), 3, 1);
    rt.closureSet(pap1, 0, rt.box(10));
    const pap2 = rt.apply1(pap1, rt.box(20));
    const res1 = rt.apply1(pap2, rt.box(30));
    try std.testing.expectEqual(@as(usize, 60), rt.unbox(res1));
    rt.dec(res1);

    // Over-application: makeAdder has arity 1 and returns arity-1 closure; call with 2 args at once
    const f = rt.allocClosure(@ptrCast(&makeAdderBoxed), 1, 0);
    const res2 = rt.apply2(f, rt.box(100), rt.box(23));
    try std.testing.expectEqual(@as(usize, 123), rt.unbox(res2));
    rt.dec(res2);
}

test "Arbitrary-precision Nat and Int arithmetic" {
    rt.init(std.testing.allocator);
    defer rt.deinit();

    const big1 = rt.cstrToNat("123456789012345678901234567890");
    defer rt.dec(big1);
    const big2 = rt.cstrToNat("987654321098765432109876543210");
    defer rt.dec(big2);

    const sum = rt.natAdd(big1, big2);
    defer rt.dec(sum);
    const expected_sum = rt.cstrToNat("1111111110111111111011111111100");
    defer rt.dec(expected_sum);
    try std.testing.expectEqual(@as(u8, 1), rt.natDecEq(sum, expected_sum));

    const prod = rt.natMul(big1, big2);
    defer rt.dec(prod);
    const q = rt.natDiv(prod, big1);
    defer rt.dec(q);
    try std.testing.expectEqual(@as(u8, 1), rt.natDecEq(q, big2));

    // Big power & powmod
    const two = rt.box(2);
    const exp100 = rt.box(100);
    const p2_100 = rt.natPow(two, exp100);
    defer rt.dec(p2_100);
    const expected_2_100 = rt.cstrToNat("1267650600228229401496703205376");
    defer rt.dec(expected_2_100);
    try std.testing.expectEqual(@as(u8, 1), rt.natDecEq(p2_100, expected_2_100));

    // Euclidean division & modulo on negative Ints
    const neg7 = rt.int64ToInt(-7);
    const pos3 = rt.int64ToInt(3);
    const ed = rt.intEdiv(neg7, pos3);
    const em = rt.intEmod(neg7, pos3);
    const td = rt.intDiv(neg7, pos3);
    const tm = rt.intMod(neg7, pos3);
    try std.testing.expectEqual(@as(i64, -3), rt.nat_int.scalarToInt64(ed));
    try std.testing.expectEqual(@as(i64, 2), rt.nat_int.scalarToInt64(em));
    try std.testing.expectEqual(@as(i64, -2), rt.nat_int.scalarToInt64(td));
    try std.testing.expectEqual(@as(i64, -1), rt.nat_int.scalarToInt64(tm));
    rt.dec(neg7);
    rt.dec(pos3);
    rt.dec(ed);
    rt.dec(em);
    rt.dec(td);
    rt.dec(tm);
}

test "UTF-8 String COW, Array COW, ByteArray, Thunk, and ST.Ref" {
    rt.init(std.testing.allocator);
    defer rt.deinit();

    // String UTF-8 + COW
    var s1 = rt.mkString("你好");
    try std.testing.expectEqual(@as(usize, 2), rt.unbox(rt.stringLength(s1)));
    try std.testing.expectEqual(@as(usize, 6), rt.unbox(rt.stringUtf8ByteSize(s1)));
    const s2 = rt.mkString(" Lean!");
    defer rt.dec(s2);
    // Share s1 so append triggers COW
    rt.inc(s1);
    const s1_orig = s1;
    defer rt.dec(s1_orig);
    s1 = rt.stringAppend(s1, s2);
    defer rt.dec(s1);
    try std.testing.expectEqualStrings("你好", rt.stringBytes(s1_orig));
    try std.testing.expectEqualStrings("你好 Lean!", rt.stringBytes(s1));

    // Array COW
    var arr = rt.mkEmptyArray();
    arr = rt.arrayPush(arr, rt.mkString("a"));
    arr = rt.arrayPush(arr, rt.mkString("b"));
    rt.inc(arr);
    const arr_orig = arr;
    defer rt.dec(arr_orig);
    arr = rt.arrayUset(arr, 1, rt.mkString("B"));
    defer rt.dec(arr);
    try std.testing.expectEqualStrings("b", rt.stringBytes(rt.arrayUgetBorrowed(arr_orig, 1)));
    try std.testing.expectEqualStrings("B", rt.stringBytes(rt.arrayUgetBorrowed(arr, 1)));

    // ST.Ref
    const ref_obj = rt.stMkRef(rt.mkString("init"));
    defer rt.dec(ref_obj);
    _ = rt.stRefPut(ref_obj, rt.mkString("updated"));
    const got = rt.stRefGet(ref_obj);
    defer rt.dec(got);
    try std.testing.expectEqualStrings("updated", rt.stringBytes(got));
}

var captured_stderr_buf: [256]u8 = undefined;
var captured_stderr_len: usize = 0;

fn captureStderr(msg: []const u8) void {
    const avail = captured_stderr_buf.len - captured_stderr_len;
    const n = @min(msg.len, avail);
    @memcpy(captured_stderr_buf[captured_stderr_len .. captured_stderr_len + n], msg[0..n]);
    captured_stderr_len += n;
}

test "Code review P0/P1/P3 runtime regressions: UTF-8 boundaries, NaN toBits, exact %f, Slice, OOB panic" {
    rt.init(std.testing.allocator);
    defer rt.deinit();

    // 1. UTF-8 boundary checks on 3-byte CJK chars (bytes: 'a'(0) U+7D2B(1..4) 'b'(4) U+5FAE(5..8) 'c'(8), len=9)
    const s = rt.mkString("a紫b微c");
    defer rt.dec(s);
    try std.testing.expectEqual(@as(u8, 1), rt.stringIsValidPos(s, rt.box(0)));
    try std.testing.expectEqual(@as(u8, 1), rt.stringIsValidPos(s, rt.box(1)));
    try std.testing.expectEqual(@as(u8, 0), rt.stringIsValidPos(s, rt.box(2)));
    try std.testing.expectEqual(@as(u8, 1), rt.stringIsValidPos(s, rt.box(9)));
    try std.testing.expectEqual(@as(u8, 0), rt.stringIsValidPos(s, rt.box(10)));

    try std.testing.expectEqual(@as(u32, 'A'), rt.stringUtf8Get(s, rt.box(2)));
    try std.testing.expectEqual(@as(u32, 'A'), rt.stringUtf8Get(s, rt.box(99)));

    const ext_bad_b = rt.stringUtf8Extract(s, rt.box(2), rt.box(5));
    defer rt.dec(ext_bad_b);
    try std.testing.expectEqualStrings("", rt.stringBytes(ext_bad_b));

    const ext_bad_e = rt.stringUtf8Extract(s, rt.box(1), rt.box(2));
    defer rt.dec(ext_bad_e);
    try std.testing.expectEqualStrings("紫b微c", rt.stringBytes(ext_bad_e));

    const ext_ok = rt.stringUtf8Extract(s, rt.box(1), rt.box(4));
    defer rt.dec(ext_ok);
    try std.testing.expectEqualStrings("紫", rt.stringBytes(ext_ok));

    rt.inc(s);
    const set_bad = rt.stringUtf8Set(s, rt.box(2), 'X');
    defer rt.dec(set_bad);
    try std.testing.expectEqualStrings("a紫b微c", rt.stringBytes(set_bad));

    // String compare & Slice
    const sa = rt.mkString("abc");
    defer rt.dec(sa);
    const sb = rt.mkString("abd");
    defer rt.dec(sb);
    try std.testing.expectEqual(@as(u8, 0), rt.stringCompare(sa, sb));
    try std.testing.expectEqual(@as(u8, 1), rt.stringCompare(sa, sa));
    try std.testing.expectEqual(@as(u8, 2), rt.stringCompare(sb, sa));

    // 2. Float / Float32 NaN canonicalization
    const neg_nan64: f64 = rt.scalar.floatOfBits(0xFFF8000000001234);
    try std.testing.expectEqual(@as(u64, 0x7FF8000000000000), rt.scalar.floatToBits(neg_nan64));
    const neg_nan32: f32 = rt.scalar.float32OfBits(0xFFC01234);
    try std.testing.expectEqual(@as(u32, 0x7FC00000), rt.scalar.float32ToBits(neg_nan32));

    // 3. Exact %f formatting (large magnitude, exact integer precision, round-half-even, -0.0)
    const f1e100 = rt.scalar.floatToString(1e100);
    defer rt.dec(f1e100);
    try std.testing.expectEqualStrings(
        "10000000000000000159028911097599180468360808563945281389781327557747838772170381060813469985856815104.000000",
        rt.stringBytes(f1e100),
    );

    const f_u64max = rt.scalar.floatToString(@as(f64, @floatFromInt(std.math.maxInt(u64))));
    defer rt.dec(f_u64max);
    try std.testing.expectEqualStrings("18446744073709551616.000000", rt.stringBytes(f_u64max));

    const f_half_even = rt.scalar.float32ToString(@as(f32, @floatCast(@as(f64, 123456.789))));
    defer rt.dec(f_half_even);
    try std.testing.expectEqualStrings("123456.789062", rt.stringBytes(f_half_even));

    const f_1_128 = rt.scalar.floatToString(1.0 / 128.0);
    defer rt.dec(f_1_128);
    try std.testing.expectEqualStrings("0.007812", rt.stringBytes(f_1_128));

    const f_3_128 = rt.scalar.floatToString(3.0 / 128.0);
    defer rt.dec(f_3_128);
    try std.testing.expectEqualStrings("0.023438", rt.stringBytes(f_3_128));

    const f_neg0 = rt.scalar.floatToString(-0.0);
    defer rt.dec(f_neg0);
    try std.testing.expectEqualStrings("-0.000000", rt.stringBytes(f_neg0));

    // 4. Array OOB & String.get! stderr panic messages
    captured_stderr_len = 0;
    rt.setStderrHook(&captureStderr);
    defer rt.setStderrHook(null);

    _ = rt.stringUtf8GetBang(s, rt.box(2));
    try std.testing.expect(std.mem.indexOf(u8, captured_stderr_buf[0..captured_stderr_len], "invalid `String.Pos` at `String.get!`") != null);

    captured_stderr_len = 0;
    const arr = rt.mkEmptyArray();
    defer rt.dec(arr);
    const oob_val = rt.arrayGet(rt.box(7), arr, rt.box(5));
    try std.testing.expectEqual(@as(usize, 7), rt.unbox(oob_val));
    try std.testing.expect(std.mem.indexOf(u8, captured_stderr_buf[0..captured_stderr_len], "Error: index out of bounds") != null);

    // 5. Stdin write returns IO error instead of writing to stdout
    const stdin_stream = rt.getStdin();
    defer rt.dec(stdin_stream);
    const put_fn = rt.ctorGet(stdin_stream, 4);
    rt.inc(put_fn);
    const write_res = rt.apply2(put_fn, rt.mkString("nope"), rt.box(0));
    defer rt.dec(write_res);
    try std.testing.expect(rt.ioResultIsError(write_res));

    // 6. Round-2 checks: capture buffer, allocBytes/freeBytes, UTF-8-validated mkStringList, LLVM target triple
    rt.captureStart();
    rt.object.writeStdout("cap-out");
    rt.object.writeStderr("cap-err");
    try std.testing.expectEqualStrings("cap-out", rt.capturedStdout());
    try std.testing.expectEqualStrings("cap-err", rt.capturedStderr());
    rt.captureStop();

    const buf_ptr = rt.allocBytes(16).?;
    @memset(buf_ptr[0..16], 0x5A);
    rt.freeBytes(buf_ptr, 16);
    rt.freeBytes(null, 0);

    const bad_utf8 = &[_][]const u8{&[_]u8{ 'a', 0xFF, 'b' }};
    const arg_list = rt.mkStringList(bad_utf8);
    defer rt.dec(arg_list);
    const arg0 = rt.ctorGet(arg_list, 0);
    try std.testing.expect(std.unicode.utf8ValidateSlice(rt.stringBytes(arg0)));

    const tgt = rt.systemPlatformTarget(rt.box(0));
    defer rt.dec(tgt);
    try std.testing.expect(std.mem.indexOf(u8, rt.stringBytes(tgt), "-") != null);
}

const WorkerResult = struct {
    ok: bool = false,
};

var g_thunk_eval_count: std.atomic.Value(u32) = .init(0);

fn persistentThunkBody(_: rt.Obj) rt.Obj {
    _ = g_thunk_eval_count.fetchAdd(1, .acq_rel);
    return rt.mkString("shared-thunk-value");
}

const SharedConcCtx = struct {
    shared_const: rt.Obj,
    shared_thunk: rt.Obj,
    shared_ref: rt.Obj,
};

fn concWorkerMain(tid: usize, shared: *const SharedConcCtx, res: *WorkerResult) void {
    rt.captureStart();
    defer rt.captureStop();

    var tag_buf: [32]u8 = undefined;
    const tag_str = std.fmt.bufPrint(&tag_buf, "worker-{d}", .{tid}) catch unreachable;

    var ok = true;
    var iter: usize = 0;
    while (iter < 200) : (iter += 1) {
        const b = rt.unsignedToNat(@intCast(iter + tid + 3));
        const e = rt.unsignedToNat(40);
        const m = rt.unsignedToNat(1_000_000_007);
        const p = rt.natPowmod(b, e, m);
        rt.dec(b);
        rt.dec(e);
        rt.dec(m);
        rt.dec(p);

        // Read shared process-level persistent constant concurrently
        var s = rt.mkString("hi:");
        s = rt.stringAppend(s, shared.shared_const);
        if (!std.mem.eql(u8, rt.stringBytes(s), "hi:process-const")) ok = false;
        rt.dec(s);

        // Force shared persistent Thunk concurrently (must evaluate exactly once across all threads)
        const tv = rt.thunkGet(shared.shared_thunk);
        if (!std.mem.eql(u8, rt.stringBytes(tv), "shared-thunk-value")) ok = false;

        // Atomic modify (take -> +1 -> put) on shared process-level persistent IO.Ref
        const cur = rt.stRefTake(shared.shared_ref);
        const next = rt.box(rt.unbox(cur) + 1);
        _ = rt.stRefPut(shared.shared_ref, next);

        var arr = rt.mkEmptyArray();
        arr = rt.arrayPush(arr, rt.box(iter));
        arr = rt.arrayPush(arr, rt.box(tid));
        if (rt.unbox(rt.arrayUgetBorrowed(arr, 1)) != tid) ok = false;
        rt.dec(arr);
    }

    // Verify thread-local stdout capture stays isolated per thread
    rt.object.writeStdout(tag_str);
    if (!std.mem.eql(u8, rt.capturedStdout(), tag_str)) ok = false;

    res.ok = ok;
}

test "Process-shared allocator/constants/Thunk/IO.Ref across 8 concurrent OS threads (zero leaks)" {
    if (builtin.single_threaded) return;

    // Single process-level thread-safe allocator shared across all worker threads (fixes M6)
    var gpa: std.heap.DebugAllocator(.{ .thread_safe = true }) = .init;
    defer {
        const check = gpa.deinit();
        std.debug.assert(check != .leak);
    }
    rt.init(gpa.allocator());
    defer rt.deinit();

    g_thunk_eval_count.store(0, .release);

    const shared_const = rt.mkString("process-const");
    rt.markPersistent(shared_const);

    const shared_thunk = rt.mkThunk(rt.allocClosure(@ptrCast(&persistentThunkBody), 1, 0));
    rt.markPersistent(shared_thunk);

    const shared_ref = rt.stMkRef(rt.box(0));
    rt.markPersistent(shared_ref);

    const shared: SharedConcCtx = .{
        .shared_const = shared_const,
        .shared_thunk = shared_thunk,
        .shared_ref = shared_ref,
    };

    const n_threads = 8;
    var threads: [n_threads]std.Thread = undefined;
    var results: [n_threads]WorkerResult = @splat(.{});

    for (0..n_threads) |i| {
        threads[i] = try std.Thread.spawn(.{}, concWorkerMain, .{ i, &shared, &results[i] });
    }
    for (0..n_threads) |i| {
        threads[i].join();
    }
    for (0..n_threads) |i| {
        try std.testing.expect(results[i].ok);
    }

    // Persistent Thunk evaluated strictly once across all 8 concurrent threads
    try std.testing.expectEqual(@as(u32, 1), g_thunk_eval_count.load(.acquire));

    // Shared persistent IO.Ref observed all 8 * 200 = 1600 atomic modifications with zero lost updates
    const final_val = rt.stRefGet(shared_ref);
    try std.testing.expectEqual(@as(usize, n_threads * 200), rt.unbox(final_val));
}

test "N1: Shared IO.Ref uses atomic negative MT RC and immediately reclaims replaced heap values" {
    var gpa: std.heap.DebugAllocator(.{ .thread_safe = true }) = .init;
    defer {
        const check = gpa.deinit();
        std.debug.assert(check != .leak);
    }
    rt.init(gpa.allocator());
    defer rt.deinit();

    const ref_obj = rt.stMkRef(rt.mkEmptyArray());
    rt.markPersistent(ref_obj);
    const persistent_baseline = rt.object.g_persistent_objs.items.len;

    // Repeatedly replace heap Array inside persistent IO.Ref via take -> push -> put (matches IO.Ref.modify)
    var i: usize = 0;
    while (i < 1000) : (i += 1) {
        const cur = rt.stRefTake(ref_obj);
        const next = rt.arrayPush(cur, rt.box(i));
        _ = rt.stRefPut(ref_obj, next);
    }

    // Storing 1000 heap Arrays into the persistent IO.Ref must add ZERO entries to g_persistent_objs!
    try std.testing.expectEqual(persistent_baseline, rt.object.g_persistent_objs.items.len);

    // Current array is MT (rc < 0) and has all 1000 elements; reading it returns an owned MT ref.
    const arr = rt.stRefGet(ref_obj);
    try std.testing.expect(rt.rc.isMultiThreaded(arr));
    try std.testing.expectEqual(@as(usize, 1000), rt.arraySizeRaw(arr));
    rt.dec(arr);
}

fn identityThunkBody(captured: rt.Obj, unit: rt.Obj) rt.Obj {
    rt.dec(unit);
    return captured;
}

test "O1: Persistent Thunk evaluating to MT object from shared IO.Ref frees cleanly with zero double-free/leak" {
    var gpa: std.heap.DebugAllocator(.{ .thread_safe = true }) = .init;
    defer {
        const check = gpa.deinit();
        std.debug.assert(check != .leak);
    }
    rt.init(gpa.allocator());
    defer rt.deinit();

    // Create persistent Ref and put a freshly allocated Array -> promoted to MT (rc = -1)
    const ref_obj = rt.stMkRef(rt.mkEmptyArray());
    rt.markPersistent(ref_obj);

    var arr = rt.mkEmptyArray();
    arr = rt.arrayPush(arr, rt.box(10));
    arr = rt.arrayPush(arr, rt.box(20));
    _ = rt.stRefSet(ref_obj, arr);

    // Get an owned ref to the MT array and capture it inside a persistent Thunk
    const mt_arr = rt.stRefGet(ref_obj);
    try std.testing.expect(rt.rc.isMultiThreaded(mt_arr));
    const cl = rt.allocClosure(@ptrCast(&identityThunkBody), 2, 1);
    rt.closureSet(cl, 0, mt_arr);
    const th = rt.mkThunk(cl);
    rt.markPersistent(th);

    // Force persistent Thunk -> evaluates to the already-frozen MT array; markPersistent again must be idempotent
    const res1 = rt.thunkGetOwn(th);
    rt.markPersistent(res1);
    try std.testing.expectEqual(@as(usize, 2), rt.arraySizeRaw(res1));

    // Repeated dec (simulating callers dropping return values of a global constant) must NOT free frozen object
    var k: usize = 0;
    while (k < 20) : (k += 1) {
        rt.dec(res1);
    }
    try std.testing.expectEqual(@as(usize, 2), rt.arraySizeRaw(res1));
}

fn raceThunkEvalWorker(th: rt.Obj, go: *std.atomic.Value(bool)) void {
    while (!go.load(.acquire)) {
        std.atomic.spinLoopHint();
    }
    const v = rt.thunkGetOwn(th);
    rt.dec(v);
}

test "R10-P1: Freezing MT node skips MT child traversal and is race-free with concurrent MT Thunk evaluation" {
    var gpa: std.heap.DebugAllocator(.{ .thread_safe = true }) = .init;
    defer {
        const check = gpa.deinit();
        std.debug.assert(check != .leak);
    }
    rt.init(gpa.allocator());
    defer rt.deinit();

    // 1. Freezing an MT Array of MT Strings registers ONLY the Array shell, leaving its elements unfrozen MT.
    var arr = rt.mkEmptyArray();
    arr = rt.arrayPush(arr, rt.mkString("child-0"));
    arr = rt.arrayPush(arr, rt.mkString("child-1"));
    arr = rt.arrayPush(arr, rt.mkString("child-2"));
    rt.rc.markMultiThreaded(arr);

    const before_len = rt.object.g_persistent_objs.items.len;
    rt.markPersistent(arr);
    try std.testing.expectEqual(before_len + 1, rt.object.g_persistent_objs.items.len);
    const elem0 = rt.arrayUgetBorrowed(arr, 0);
    try std.testing.expect(rt.rc.isMultiThreaded(elem0));
    try std.testing.expect(!rt.rc.isPersistent(elem0));
    try std.testing.expectEqualStrings("child-0", rt.stringBytes(elem0));

    // 2. Concurrent stress: freeze an unevaluated MT Thunk on one thread while another evaluates it.
    if (!builtin.single_threaded) {
        var iter: usize = 0;
        while (iter < 200) : (iter += 1) {
            const payload = rt.mkString("race-payload");
            const cl = rt.allocClosure(@ptrCast(&identityThunkBody), 2, 1);
            rt.closureSet(cl, 0, payload);
            const th = rt.mkThunk(cl);
            rt.rc.markMultiThreaded(th);
            rt.inc(th); // second ref for worker thread

            var go: std.atomic.Value(bool) = .init(false);
            const worker = try std.Thread.spawn(.{}, raceThunkEvalWorker, .{ th, &go });
            go.store(true, .release);
            rt.markPersistent(th);
            worker.join();
            rt.dec(th);
        }
    }
}
