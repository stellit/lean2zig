const std = @import("std");
const builtin = @import("builtin");

/// Opaque word-sized Lean object representation.
/// LSB == 1 encodes an unboxed scalar `((val << 1) | 1)`.
/// LSB == 0 encodes an 8-byte aligned heap pointer to `ObjectHeader`.
/// Using a distinct `usize`-backed enum avoids alignment traps in Debug/ReleaseSafe
/// while keeping zero overhead and C ABI register compatibility on 32-bit and 64-bit targets.
pub const Obj = enum(usize) {
    _,
};

pub const max_ctor_tag: u8 = 243;
pub const tag_promise: u8 = 244;
pub const tag_closure: u8 = 245;
pub const tag_array: u8 = 246;
pub const tag_struct_array: u8 = 247;
pub const tag_sarray: u8 = 248;
pub const tag_string: u8 = 249;
pub const tag_mpz: u8 = 250;
pub const tag_thunk: u8 = 251;
pub const tag_task: u8 = 252;
pub const tag_ref: u8 = 253;
pub const tag_external: u8 = 254;
pub const tag_reserved: u8 = 255;

pub const linear_mark_mask: u8 = 0x80;
pub const max_ctor_fields: usize = 256;
pub const max_ctor_scalars_size: usize = 1024;
pub const closure_max_args: usize = 16;

pub const obj_align: std.mem.Alignment = .@"8";

/// Lean object header (8 bytes).
/// `rc > 0`: single-threaded reference count.
/// `rc == 0`: persistent / immortal object (never freed by `dec`).
/// `rc < 0`: sticky or multi-threaded sentinel (Tier-1 keeps sticky frozen).
pub const ObjectHeader = extern struct {
    rc: i32,
    cs_sz: u16,
    other: u8,
    tag: u8,
};

pub const CtorObject = extern struct {
    header: ObjectHeader,

    pub inline fn objsPtr(self: *CtorObject) [*]Obj {
        const base: [*]u8 = @ptrCast(self);
        return @ptrCast(@alignCast(base + @sizeOf(CtorObject)));
    }

    pub inline fn scalarBasePtr(self: *CtorObject) [*]u8 {
        const base: [*]u8 = @ptrCast(self);
        return base + @sizeOf(CtorObject);
    }
};

pub const ArrayObject = extern struct {
    header: ObjectHeader,
    size: usize,
    capacity: usize,

    pub inline fn dataPtr(self: *ArrayObject) [*]Obj {
        const base: [*]u8 = @ptrCast(self);
        return @ptrCast(@alignCast(base + @sizeOf(ArrayObject)));
    }
};

pub const SArrayObject = extern struct {
    header: ObjectHeader,
    size: usize,
    capacity: usize,

    pub inline fn dataPtr(self: *SArrayObject) [*]u8 {
        const base: [*]u8 = @ptrCast(self);
        return base + @sizeOf(SArrayObject);
    }
};

pub const StringObject = extern struct {
    header: ObjectHeader,
    /// Byte length including trailing NUL terminator.
    size: usize,
    capacity: usize,
    /// Unicode scalar count (UTF-8 codepoints).
    length: usize,

    pub inline fn dataPtr(self: *StringObject) [*]u8 {
        const base: [*]u8 = @ptrCast(self);
        return base + @sizeOf(StringObject);
    }
};

pub const ClosureObject = extern struct {
    header: ObjectHeader,
    fun: *const anyopaque,
    arity: u16,
    num_fixed: u16,

    pub inline fn objsPtr(self: *ClosureObject) [*]Obj {
        const base: [*]u8 = @ptrCast(self);
        return @ptrCast(@alignCast(base + @sizeOf(ClosureObject)));
    }
};

pub const MpzObject = extern struct {
    header: ObjectHeader,
    storage: [@sizeOf(std.math.big.int.Managed)]u8 align(@alignOf(std.math.big.int.Managed)),

    pub inline fn valuePtr(self: *MpzObject) *std.math.big.int.Managed {
        return @ptrCast(&self.storage);
    }
};

pub const ThunkObject = extern struct {
    header: ObjectHeader,
    value: usize, // 0 means unevaluated, non-zero is Obj
    closure: usize, // 0 = cleared, 1 = evaluating (persistent CAS lock), >=2 = Obj closure ptr
};

pub const RefObject = extern struct {
    header: ObjectHeader,
    value: usize, // 0 = taken sentinel on persistent Ref, non-zero is Obj
};

pub const TaskObject = extern struct {
    header: ObjectHeader,
    value: Obj,
};

pub const ExternalFinalizeProc = *const fn (?*anyopaque) callconv(.c) void;
pub const ExternalForeachProc = *const fn (?*anyopaque, Obj) callconv(.c) void;

pub const ExternalClass = extern struct {
    finalize: ExternalFinalizeProc,
    foreach: ExternalForeachProc,
};

pub const ExternalObject = extern struct {
    header: ObjectHeader,
    class: *ExternalClass,
    data: ?*anyopaque,
};

comptime {
    if (@sizeOf(ObjectHeader) != 8) @compileError("ObjectHeader must be 8 bytes");
    if (@sizeOf(Obj) != @sizeOf(usize)) @compileError("Obj must be pointer-sized");
    // Ensure flexible trailing arrays start at an alignment compatible with Obj.
    if (@sizeOf(CtorObject) % @alignOf(Obj) != 0) @compileError("CtorObject alignment mismatch");
    if (@sizeOf(ArrayObject) % @alignOf(Obj) != 0) @compileError("ArrayObject alignment mismatch");
    if (@sizeOf(ClosureObject) % @alignOf(Obj) != 0) @compileError("ClosureObject alignment mismatch");
}

// ---------------------------------------------------------------------------
// Lock-free / cold-path synchronization primitives (zero libc/OS thread dep)
// ---------------------------------------------------------------------------

/// Tiny 1-byte spin lock built on `std.atomic.Mutex` (no-op in single-threaded / wasm32 builds).
pub const SpinLock = struct {
    inner: std.atomic.Mutex = .unlocked,

    pub fn lock(self: *SpinLock) void {
        if (builtin.single_threaded) return;
        var spins: usize = 0;
        while (!self.inner.tryLock()) {
            spins += 1;
            if (spins < 64) {
                std.atomic.spinLoopHint();
            } else {
                std.Thread.yield() catch std.atomic.spinLoopHint();
            }
        }
    }

    pub fn unlock(self: *SpinLock) void {
        if (builtin.single_threaded) return;
        self.inner.unlock();
    }
};

pub const OnceResult = enum { run, done, failed };

/// Fast-path lock-free acquire load for process-level once-initialized constants/modules.
/// States: 0 = uninit, 1 = running, 2 = done, 3 = failed.
pub inline fn onceIsDone(state: *const u8) bool {
    if (builtin.single_threaded) return state.* == 2;
    return @atomicLoad(u8, state, .acquire) == 2;
}

pub fn onceBegin(state: *u8) OnceResult {
    if (builtin.single_threaded) {
        return switch (state.*) {
            0 => blk: {
                state.* = 1;
                break :blk .run;
            },
            2 => .done,
            3 => .failed,
            else => panicInternal("recursive constant initialization cycle"),
        };
    }
    var spins: usize = 0;
    while (true) {
        const cur = @atomicLoad(u8, state, .acquire);
        switch (cur) {
            2 => return .done,
            3 => return .failed,
            0 => {
                if (@cmpxchgStrong(u8, state, 0, 1, .acquire, .acquire) == null) {
                    return .run;
                }
            },
            1 => {
                spins += 1;
                if (spins < 64) {
                    std.atomic.spinLoopHint();
                } else {
                    std.Thread.yield() catch std.atomic.spinLoopHint();
                }
            },
            else => unreachable,
        }
    }
}

pub fn onceEnd(state: *u8, ok: bool) void {
    const final: u8 = if (ok) 2 else 3;
    if (builtin.single_threaded) {
        state.* = final;
    } else {
        @atomicStore(u8, state, final, .release);
    }
}

// ---------------------------------------------------------------------------
// Global runtime allocator, persistent registry, and hooks
// ---------------------------------------------------------------------------

pub const ResetFn = *const fn () void;
pub const OutputHook = *const fn ([]const u8) void;
pub const PanicHook = *const fn ([]const u8) void;

var g_st_gpa = if (builtin.target.cpu.arch != .wasm32 and builtin.single_threaded)
    std.heap.DebugAllocator(.{ .safety = false, .thread_safe = false }).init
else
    {};

fn defaultAllocator() std.mem.Allocator {
    if (builtin.target.cpu.arch == .wasm32) {
        return std.heap.wasm_allocator;
    } else if (use_raw_fd_write or builtin.target.abi.isAndroid()) {
        // iOS family (libSystem) and Android (Bionic) always link libc. Using their native
        // thread-safe malloc avoids std.Io.Threaded on iOS and avoids Zig's emutls overhead
        // inside SmpAllocator on Android API 24-28.
        return std.heap.c_allocator;
    } else if (builtin.single_threaded) {
        return g_st_gpa.allocator();
    } else {
        return std.heap.smp_allocator;
    }
}

// Layer 1 & 3 (process-level): allocator, persistent registry, active-call guard, and panic config.
var g_allocator: std.mem.Allocator = defaultAllocator();
pub var g_rt_lock: SpinLock = .{};
pub var g_persistent_objs: std.ArrayList(*ObjectHeader) = .empty;
var g_reset_callbacks: std.ArrayList(ResetFn) = .empty;
pub var g_active_calls: u32 = 0;
pub var g_finalizing: u8 = 0;
pub var g_panic_hook: ?PanicHook = null;
pub var g_panic_messages: bool = true;
pub var g_exit_on_panic: bool = false;
pub var g_initializing: bool = false;
var g_io_lock: SpinLock = .{};

/// Track an in-flight entry into Lean code so `lean_rt_finalize()` / `rt.deinit()`
/// fails loudly with a clear diagnostic instead of causing use-after-free on concurrent threads.
/// Uses `.seq_cst` Dekker ordering with `deinitRuntime()` so neither side can miss the other's write.
pub fn enterCall() void {
    if (builtin.single_threaded) {
        if (g_finalizing != 0) {
            panicInternal("Lean exported function called concurrently with lean_rt_finalize()");
        }
        g_active_calls += 1;
        return;
    }
    _ = @atomicRmw(u32, &g_active_calls, .Add, 1, .seq_cst);
    if (@atomicLoad(u8, &g_finalizing, .seq_cst) != 0) {
        _ = @atomicRmw(u32, &g_active_calls, .Sub, 1, .seq_cst);
        panicInternal("Lean exported function called concurrently with lean_rt_finalize()");
    }
}

pub fn leaveCall() void {
    if (builtin.single_threaded) {
        std.debug.assert(g_active_calls > 0);
        g_active_calls -= 1;
        return;
    }
    const prev = @atomicRmw(u32, &g_active_calls, .Sub, 1, .seq_cst);
    std.debug.assert(prev > 0);
}

/// RAII call guard for Zig hosts calling generated `gen.l_*` functions directly (outside C ABI exports).
/// Usage: `const guard = rt.CallGuard.enter(); defer guard.leave();`
pub const CallGuard = struct {
    pub inline fn enter() CallGuard {
        enterCall();
        return .{};
    }

    pub inline fn leave(_: CallGuard) void {
        leaveCall();
    }
};

// Thread-local I/O test/capture hooks so concurrent workers can capture stdout/stderr independently.
pub threadlocal var g_stdout_hook: ?OutputHook = null;
pub threadlocal var g_stderr_hook: ?OutputHook = null;
threadlocal var g_capture_stdout: std.ArrayList(u8) = .empty;
threadlocal var g_capture_stderr: std.ArrayList(u8) = .empty;
threadlocal var g_capturing: bool = false;

fn captureStdoutHook(msg: []const u8) void {
    g_capture_stdout.appendSlice(getAllocator(), msg) catch panicOom();
}

fn captureStderrHook(msg: []const u8) void {
    g_capture_stderr.appendSlice(getAllocator(), msg) catch panicOom();
}

pub fn captureStart() void {
    g_capture_stdout.clearRetainingCapacity();
    g_capture_stderr.clearRetainingCapacity();
    g_capturing = true;
    g_stdout_hook = &captureStdoutHook;
    g_stderr_hook = &captureStderrHook;
}

pub fn captureStop() void {
    if (g_capturing) {
        g_stdout_hook = null;
        g_stderr_hook = null;
        g_capturing = false;
    }
    const alloc = getAllocator();
    g_capture_stdout.deinit(alloc);
    g_capture_stderr.deinit(alloc);
    g_capture_stdout = .empty;
    g_capture_stderr = .empty;
}

pub fn capturedStdout() []const u8 {
    return g_capture_stdout.items;
}

pub fn capturedStderr() []const u8 {
    return g_capture_stderr.items;
}

pub inline fn getAllocator() std.mem.Allocator {
    return g_allocator;
}

/// Set the process-level allocator (must be thread-safe when called from multiple threads).
/// Call once during host startup before spawning concurrent workers.
pub fn initRuntime(alloc: std.mem.Allocator) void {
    g_rt_lock.lock();
    defer g_rt_lock.unlock();
    g_allocator = alloc;
    g_persistent_objs = .empty;
    g_reset_callbacks = .empty;
    g_active_calls = 0;
    g_finalizing = 0;
    g_panic_hook = null;
    g_panic_messages = true;
    g_exit_on_panic = false;
    g_initializing = false;
    g_capture_stdout = .empty;
    g_capture_stderr = .empty;
    g_capturing = false;
    g_stdout_hook = null;
    g_stderr_hook = null;
}

pub fn registerResetCallback(cb: ResetFn) void {
    g_rt_lock.lock();
    defer g_rt_lock.unlock();
    // Avoid duplicates.
    for (g_reset_callbacks.items) |existing| {
        if (existing == cb) return;
    }
    g_reset_callbacks.append(getAllocator(), cb) catch panicOom();
}

pub fn runResetCallbacks() void {
    g_rt_lock.lock();
    for (g_reset_callbacks.items) |cb| {
        cb();
    }
    g_reset_callbacks.deinit(getAllocator());
    g_reset_callbacks = .empty;
    g_rt_lock.unlock();
    captureStop();
}

pub fn setStdoutHook(hook: ?OutputHook) void {
    g_stdout_hook = hook;
}

pub fn setStderrHook(hook: ?OutputHook) void {
    g_stderr_hook = hook;
}

pub fn setPanicHook(hook: ?PanicHook) void {
    g_panic_hook = hook;
}

/// Zig 0.17 `std.Io.Threaded` does not compile for the embedded Darwin targets
/// (iOS / tvOS / visionOS / watchOS: its `NullFile` struct has no `fd` field there), and its
/// `global_single_threaded` instance is not concurrency-safe on any OS. The runtime therefore
/// uses OS-native fd/handle writes directly on all native targets and provides `rt.panic` for iOS.
pub const use_raw_fd_write = switch (builtin.target.os.tag) {
    .ios, .tvos, .visionos, .watchos => true,
    else => false,
};

fn rawFdPanic(msg: []const u8, ra: ?usize) noreturn {
    @branchHint(.cold);
    _ = ra;
    writeRawFd(2, "panic: ");
    writeRawFd(2, msg);
    writeRawFd(2, "\n");
    std.c.abort();
}

/// Zig safety-panic namespace for the **root** source file (`pub const panic = rt.panic;`).
///
/// Zig 0.17's default panic handler reaches `std.Io.Threaded` through `std.Options.debug_io`, which
/// does not compile for iOS / tvOS / visionOS / watchOS. Any Debug or ReleaseSafe build for those
/// targets therefore fails unless the root file overrides `panic`. On those targets this namespace
/// prints `panic: <msg>` to fd 2 and aborts. On every other target it selects exactly what
/// `std.lang.panic` would select by default, so behaviour is unchanged there.
pub const panic: type = if (use_raw_fd_write)
    std.debug.FullPanic(rawFdPanic)
else switch (builtin.zig_backend) {
    .stage2_loongarch, .stage2_powerpc, .stage2_riscv64 => std.debug.simple_panic,
    else => std.debug.FullPanic(std.debug.defaultPanic),
};

const WinStdIo = if (builtin.target.os.tag == .windows) struct {
    extern "kernel32" fn GetStdHandle(u32) callconv(.winapi) ?std.os.windows.HANDLE;
    extern "kernel32" fn WriteFile(
        std.os.windows.HANDLE,
        [*]const u8,
        u32,
        ?*u32,
        ?*anyopaque,
    ) callconv(.winapi) i32;
    const STD_OUTPUT_HANDLE: u32 = @bitCast(@as(i32, -11));
    const STD_ERROR_HANDLE: u32 = @bitCast(@as(i32, -12));

    fn write(comptime is_stderr: bool, msg: []const u8) void {
        const h = GetStdHandle(if (is_stderr) STD_ERROR_HANDLE else STD_OUTPUT_HANDLE) orelse return;
        if (h == std.os.windows.INVALID_HANDLE_VALUE) return;
        var rest = msg;
        while (rest.len > 0) {
            const chunk: u32 = @intCast(@min(rest.len, std.math.maxInt(u32)));
            var written: u32 = 0;
            if (WriteFile(h, rest.ptr, chunk, &written, null) == 0 or written == 0) return;
            rest = rest[written..];
        }
    }
} else struct {};

fn writeLinuxFd(fd: i32, msg: []const u8) void {
    var rest = msg;
    while (rest.len > 0) {
        const rc_raw = std.os.linux.write(fd, rest.ptr, rest.len);
        const signed: isize = @bitCast(rc_raw);
        if (signed < 0) {
            if (std.os.linux.errno(rc_raw) == .INTR) continue;
            return;
        }
        if (signed == 0) return;
        rest = rest[@intCast(signed)..];
    }
}

fn writeRawFd(fd: std.c.fd_t, msg: []const u8) void {
    var rest = msg;
    while (rest.len > 0) {
        const n = std.c.write(fd, rest.ptr, rest.len);
        if (n <= 0) return;
        rest = rest[@intCast(n)..];
    }
}

/// Thread-safe, OS-native streaming write to stdout/stderr (never uses `std.Io.Threaded`).
/// Serializes full write slices via `g_io_lock` so concurrent `IO.println` lines do not interleave.
fn writeOsStream(comptime is_stderr: bool, msg: []const u8) void {
    if (builtin.target.cpu.arch == .wasm32 or msg.len == 0) return;
    g_io_lock.lock();
    defer g_io_lock.unlock();
    if (builtin.target.os.tag == .windows) {
        WinStdIo.write(is_stderr, msg);
    } else if (builtin.target.os.tag == .linux) {
        writeLinuxFd(if (is_stderr) 2 else 1, msg);
    } else {
        writeRawFd(if (is_stderr) 2 else 1, msg);
    }
}

pub fn writeStderr(msg: []const u8) void {
    if (g_stderr_hook) |hook| {
        hook(msg);
        return;
    }
    writeOsStream(true, msg);
}

pub fn writeStdout(msg: []const u8) void {
    if (g_stdout_hook) |hook| {
        hook(msg);
        return;
    }
    writeOsStream(false, msg);
}

pub fn panicInternal(msg: []const u8) noreturn {
    @branchHint(.cold);
    if (g_panic_hook) |hook| {
        hook(msg);
    }
    if (g_panic_messages) {
        writeStderr("LEAN PANIC: ");
        writeStderr(msg);
        writeStderr("\n");
    }
    @panic(msg);
}

pub fn panicOom() noreturn {
    panicInternal("out of memory");
}

pub fn panicUnreachable() noreturn {
    panicInternal("unreachable code reached");
}

pub fn panicOverflow() noreturn {
    panicInternal("integer overflow in runtime allocation");
}

// ---------------------------------------------------------------------------
// Raw aligned allocation helpers
// ---------------------------------------------------------------------------

pub fn allocRaw(byte_len: usize) *ObjectHeader {
    const ptr = getAllocator().rawAlloc(byte_len, obj_align, @returnAddress()) orelse panicOom();
    return @ptrCast(@alignCast(ptr));
}

pub fn freeRaw(hdr: *ObjectHeader, byte_len: usize) void {
    const raw: [*]u8 = @ptrCast(hdr);
    getAllocator().rawFree(raw[0..byte_len], obj_align, @returnAddress());
}

pub fn allocBytes(len: usize) ?[*]u8 {
    if (len == 0) return null;
    const slice = getAllocator().alloc(u8, len) catch return null;
    return slice.ptr;
}

pub fn freeBytes(ptr: ?[*]u8, len: usize) void {
    if (len == 0) return;
    if (ptr) |p| {
        getAllocator().free(p[0..len]);
    }
}

/// Compute exact allocation byte size for any heap object so Zig's Allocator
/// receives the exact slice length on deallocation.
pub fn objectAllocByteSize(hdr: *const ObjectHeader) usize {
    const tag = hdr.tag;
    if (tag <= max_ctor_tag) {
        return @as(usize, hdr.cs_sz);
    }
    return switch (tag) {
        tag_closure => @as(usize, hdr.cs_sz),
        tag_array => blk: {
            const arr: *const ArrayObject = @ptrCast(@alignCast(hdr));
            break :blk @sizeOf(ArrayObject) + arr.capacity * @sizeOf(Obj);
        },
        tag_sarray => blk: {
            const sarr: *const SArrayObject = @ptrCast(@alignCast(hdr));
            const elem_size: usize = @as(usize, hdr.other & ~linear_mark_mask);
            break :blk @sizeOf(SArrayObject) + elem_size * sarr.capacity;
        },
        tag_string => blk: {
            const s: *const StringObject = @ptrCast(@alignCast(hdr));
            break :blk @sizeOf(StringObject) + s.capacity;
        },
        tag_mpz => @sizeOf(MpzObject),
        tag_thunk => @sizeOf(ThunkObject),
        tag_task => @sizeOf(TaskObject),
        tag_ref => @sizeOf(RefObject),
        tag_external => @sizeOf(ExternalObject),
        else => panicInternal("unknown Lean object tag during size lookup"),
    };
}

// ---------------------------------------------------------------------------
// Tagged scalar & pointer conversions
// ---------------------------------------------------------------------------

pub fn isScalar(o: Obj) bool {
    return (@intFromEnum(o) & 1) == 1;
}

pub fn isScalarU8(o: Obj) u8 {
    return if (isScalar(o)) 1 else 0;
}

pub fn box(n: usize) Obj {
    return @enumFromInt((n << 1) | 1);
}

pub fn unbox(o: Obj) usize {
    return @intFromEnum(o) >> 1;
}

pub fn toPtr(o: Obj) *ObjectHeader {
    std.debug.assert(!isScalar(o));
    return @ptrFromInt(@intFromEnum(o));
}

pub fn fromPtr(p: *ObjectHeader) Obj {
    const addr = @intFromPtr(p);
    std.debug.assert((addr & 1) == 0);
    return @enumFromInt(addr);
}

pub fn ptrTag(o: Obj) u8 {
    return toPtr(o).tag;
}

pub fn objTag(o: Obj) usize {
    if (isScalar(o)) {
        return unbox(o);
    } else {
        return @as(usize, ptrTag(o));
    }
}

pub fn ptrOther(o: Obj) u8 {
    return toPtr(o).other;
}

pub fn ctorNumObjs(o: Obj) usize {
    return @as(usize, toPtr(o).other);
}

pub fn toCtor(o: Obj) *CtorObject {
    return @ptrCast(@alignCast(toPtr(o)));
}

pub fn toArray(o: Obj) *ArrayObject {
    std.debug.assert(ptrTag(o) == tag_array);
    return @ptrCast(@alignCast(toPtr(o)));
}

pub fn toSArray(o: Obj) *SArrayObject {
    std.debug.assert(ptrTag(o) == tag_sarray);
    return @ptrCast(@alignCast(toPtr(o)));
}

pub fn toStringObj(o: Obj) *StringObject {
    std.debug.assert(ptrTag(o) == tag_string);
    return @ptrCast(@alignCast(toPtr(o)));
}

pub fn toClosure(o: Obj) *ClosureObject {
    std.debug.assert(ptrTag(o) == tag_closure);
    return @ptrCast(@alignCast(toPtr(o)));
}

pub fn toMpz(o: Obj) *MpzObject {
    std.debug.assert(ptrTag(o) == tag_mpz);
    return @ptrCast(@alignCast(toPtr(o)));
}

pub fn toThunk(o: Obj) *ThunkObject {
    std.debug.assert(ptrTag(o) == tag_thunk);
    return @ptrCast(@alignCast(toPtr(o)));
}

pub fn toTask(o: Obj) *TaskObject {
    std.debug.assert(ptrTag(o) == tag_task);
    return @ptrCast(@alignCast(toPtr(o)));
}

pub fn toRef(o: Obj) *RefObject {
    std.debug.assert(ptrTag(o) == tag_ref);
    return @ptrCast(@alignCast(toPtr(o)));
}

pub fn toExternal(o: Obj) *ExternalObject {
    std.debug.assert(ptrTag(o) == tag_external);
    return @ptrCast(@alignCast(toPtr(o)));
}

// ---------------------------------------------------------------------------
// Constructor allocation & field accessors
// ---------------------------------------------------------------------------

pub fn allocCtor(tag: u8, num_objs: usize, scalar_sz: usize) Obj {
    std.debug.assert(tag <= max_ctor_tag);
    std.debug.assert(num_objs < max_ctor_fields);
    const objs_bytes = std.math.mul(usize, num_objs, @sizeOf(Obj)) catch panicOverflow();
    const body_bytes = std.math.add(usize, objs_bytes, scalar_sz) catch panicOverflow();
    const total = std.math.add(usize, @sizeOf(CtorObject), body_bytes) catch panicOverflow();
    if (total > std.math.maxInt(u16)) panicOverflow();
    const hdr = allocRaw(total);
    hdr.* = .{
        .rc = 1,
        .cs_sz = @intCast(total),
        .other = @intCast(num_objs),
        .tag = tag,
    };
    return fromPtr(hdr);
}

pub fn ctorGet(o: Obj, i: usize) Obj {
    std.debug.assert(i < ctorNumObjs(o));
    return toCtor(o).objsPtr()[i];
}

pub fn ctorSet(o: Obj, i: usize, v: Obj) void {
    std.debug.assert(i < ctorNumObjs(o));
    toCtor(o).objsPtr()[i] = v;
}

pub fn ctorSetTag(o: Obj, new_tag: u8) void {
    toPtr(o).tag = new_tag;
}

pub fn ctorGetUsize(o: Obj, i: usize) usize {
    return @intFromEnum(toCtor(o).objsPtr()[i]);
}

pub fn ctorSetUsize(o: Obj, i: usize, v: usize) void {
    toCtor(o).objsPtr()[i] = @enumFromInt(v);
}

pub fn ctorGetUint8(o: Obj, offset: usize) u8 {
    return toCtor(o).scalarBasePtr()[offset];
}

pub fn ctorSetUint8(o: Obj, offset: usize, v: u8) void {
    toCtor(o).scalarBasePtr()[offset] = v;
}

pub fn ctorGetUint16(o: Obj, offset: usize) u16 {
    const p: *align(1) const u16 = @ptrCast(toCtor(o).scalarBasePtr() + offset);
    return p.*;
}

pub fn ctorSetUint16(o: Obj, offset: usize, v: u16) void {
    const p: *align(1) u16 = @ptrCast(toCtor(o).scalarBasePtr() + offset);
    p.* = v;
}

pub fn ctorGetUint32(o: Obj, offset: usize) u32 {
    const p: *align(1) const u32 = @ptrCast(toCtor(o).scalarBasePtr() + offset);
    return p.*;
}

pub fn ctorSetUint32(o: Obj, offset: usize, v: u32) void {
    const p: *align(1) u32 = @ptrCast(toCtor(o).scalarBasePtr() + offset);
    p.* = v;
}

pub fn ctorGetUint64(o: Obj, offset: usize) u64 {
    const p: *align(1) const u64 = @ptrCast(toCtor(o).scalarBasePtr() + offset);
    return p.*;
}

pub fn ctorSetUint64(o: Obj, offset: usize, v: u64) void {
    const p: *align(1) u64 = @ptrCast(toCtor(o).scalarBasePtr() + offset);
    p.* = v;
}

pub fn ctorGetFloat(o: Obj, offset: usize) f64 {
    const p: *align(1) const f64 = @ptrCast(toCtor(o).scalarBasePtr() + offset);
    return p.*;
}

pub fn ctorSetFloat(o: Obj, offset: usize, v: f64) void {
    const p: *align(1) f64 = @ptrCast(toCtor(o).scalarBasePtr() + offset);
    p.* = v;
}

pub fn ctorGetFloat32(o: Obj, offset: usize) f32 {
    const p: *align(1) const f32 = @ptrCast(toCtor(o).scalarBasePtr() + offset);
    return p.*;
}

pub fn ctorSetFloat32(o: Obj, offset: usize, v: f32) void {
    const p: *align(1) f32 = @ptrCast(toCtor(o).scalarBasePtr() + offset);
    p.* = v;
}

// ---------------------------------------------------------------------------
// Scalar boxing / unboxing (32-bit wasm32 and 64-bit native compatible)
// ---------------------------------------------------------------------------

pub fn boxUint32(v: u32) Obj {
    if (@sizeOf(usize) == 4) {
        const r = allocCtor(0, 0, @sizeOf(u32));
        ctorSetUint32(r, 0, v);
        return r;
    } else {
        return box(@as(usize, v));
    }
}

pub fn unboxUint32(o: Obj) u32 {
    if (@sizeOf(usize) == 4) {
        return ctorGetUint32(o, 0);
    } else {
        return @truncate(unbox(o));
    }
}

pub fn boxUint64(v: u64) Obj {
    const r = allocCtor(0, 0, @sizeOf(u64));
    ctorSetUint64(r, 0, v);
    return r;
}

pub fn unboxUint64(o: Obj) u64 {
    return ctorGetUint64(o, 0);
}

pub fn boxUsize(v: usize) Obj {
    const r = allocCtor(0, 0, @sizeOf(usize));
    ctorSetUsize(r, 0, v);
    return r;
}

pub fn unboxUsize(o: Obj) usize {
    return ctorGetUsize(o, 0);
}

pub fn boxFloat(v: f64) Obj {
    const r = allocCtor(0, 0, @sizeOf(f64));
    ctorSetFloat(r, 0, v);
    return r;
}

pub fn unboxFloat(o: Obj) f64 {
    return ctorGetFloat(o, 0);
}

pub fn boxFloat32(v: f32) Obj {
    const r = allocCtor(0, 0, @sizeOf(f32));
    ctorSetFloat32(r, 0, v);
    return r;
}

pub fn unboxFloat32(o: Obj) f32 {
    return ctorGetFloat32(o, 0);
}
