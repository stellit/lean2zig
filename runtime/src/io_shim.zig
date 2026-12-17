const builtin = @import("builtin");
const obj = @import("object.zig");
const rc = @import("rc.zig");
const closure = @import("closure.zig");
const string = @import("string.zig");
const array = @import("array.zig");
const thunk_ref = @import("thunk_ref.zig");

const Obj = obj.Obj;

// ---------------------------------------------------------------------------
// Minimal Tier-1 IO shim (deterministic, zero C/C++ deps, wasm32-safe)
// ---------------------------------------------------------------------------

fn streamFlushBoxed(world: Obj) Obj {
    rc.dec(world);
    return thunk_ref.ioResultMkOk(obj.box(0));
}

fn streamReadBoxed(n: Obj, world: Obj) Obj {
    rc.dec(n);
    rc.dec(world);
    return thunk_ref.ioResultMkOk(array.mkEmptyByteArray(obj.box(0)));
}

fn streamWriteStdoutBoxed(ba: Obj, world: Obj) Obj {
    const sarr = obj.toSArray(ba);
    obj.writeStdout(sarr.dataPtr()[0..sarr.size]);
    rc.dec(ba);
    rc.dec(world);
    return thunk_ref.ioResultMkOk(obj.box(0));
}

fn streamWriteStderrBoxed(ba: Obj, world: Obj) Obj {
    const sarr = obj.toSArray(ba);
    obj.writeStderr(sarr.dataPtr()[0..sarr.size]);
    rc.dec(ba);
    rc.dec(world);
    return thunk_ref.ioResultMkOk(obj.box(0));
}

fn streamGetLineBoxed(world: Obj) Obj {
    rc.dec(world);
    return thunk_ref.ioResultMkOk(string.mkStringUnchecked("", 0));
}

fn streamPutStrStdoutBoxed(s: Obj, world: Obj) Obj {
    obj.writeStdout(string.stringBytes(s));
    rc.dec(s);
    rc.dec(world);
    return thunk_ref.ioResultMkOk(obj.box(0));
}

fn streamPutStrStderrBoxed(s: Obj, world: Obj) Obj {
    obj.writeStderr(string.stringBytes(s));
    rc.dec(s);
    rc.dec(world);
    return thunk_ref.ioResultMkOk(obj.box(0));
}

fn streamIsTtyBoxed(world: Obj) Obj {
    rc.dec(world);
    return thunk_ref.ioResultMkOk(obj.box(0));
}

fn streamWriteStdinErrorBoxed(ba: Obj, world: Obj) Obj {
    rc.dec(ba);
    rc.dec(world);
    return ioUnsupported("cannot write to stdin");
}

fn streamPutStrStdinErrorBoxed(s: Obj, world: Obj) Obj {
    rc.dec(s);
    rc.dec(world);
    return ioUnsupported("cannot write to stdin");
}

fn makeStream(is_stderr: bool) Obj {
    // Lean `IO.FS.Stream` (tag 0, 6 closure fields):
    // 0: flush, 1: read, 2: write, 3: getLine, 4: putStr, 5: isTty
    const st = obj.allocCtor(0, 6, 0);
    obj.ctorSet(st, 0, closure.allocClosure(@ptrCast(&streamFlushBoxed), 1, 0));
    obj.ctorSet(st, 1, closure.allocClosure(@ptrCast(&streamReadBoxed), 2, 0));
    obj.ctorSet(st, 2, closure.allocClosure(if (is_stderr) @ptrCast(&streamWriteStderrBoxed) else @ptrCast(&streamWriteStdoutBoxed), 2, 0));
    obj.ctorSet(st, 3, closure.allocClosure(@ptrCast(&streamGetLineBoxed), 1, 0));
    obj.ctorSet(st, 4, closure.allocClosure(if (is_stderr) @ptrCast(&streamPutStrStderrBoxed) else @ptrCast(&streamPutStrStdoutBoxed), 2, 0));
    obj.ctorSet(st, 5, closure.allocClosure(@ptrCast(&streamIsTtyBoxed), 1, 0));
    return st;
}

fn makeStdinStream() Obj {
    const st = obj.allocCtor(0, 6, 0);
    obj.ctorSet(st, 0, closure.allocClosure(@ptrCast(&streamFlushBoxed), 1, 0));
    obj.ctorSet(st, 1, closure.allocClosure(@ptrCast(&streamReadBoxed), 2, 0));
    obj.ctorSet(st, 2, closure.allocClosure(@ptrCast(&streamWriteStdinErrorBoxed), 2, 0));
    obj.ctorSet(st, 3, closure.allocClosure(@ptrCast(&streamGetLineBoxed), 1, 0));
    obj.ctorSet(st, 4, closure.allocClosure(@ptrCast(&streamPutStrStdinErrorBoxed), 2, 0));
    obj.ctorSet(st, 5, closure.allocClosure(@ptrCast(&streamIsTtyBoxed), 1, 0));
    return st;
}

pub fn getStdout() Obj {
    return makeStream(false);
}

pub fn getStderr() Obj {
    return makeStream(true);
}

pub fn getStdin() Obj {
    return makeStdinStream();
}

pub fn systemPlatformNbits(_: Obj) Obj {
    return obj.box(@bitSizeOf(usize));
}

/// `IO.print` / `IO.Prim.putStr` -> writes string to stdout hook (or OS stdout on native).
pub fn ioPrimPutStr(s_obj: Obj) Obj {
    obj.writeStdout(string.stringBytes(s_obj));
    return thunk_ref.ioResultMkOk(obj.box(0));
}

pub fn ioPrimHandlePutStr(handle: Obj, s_obj: Obj) Obj {
    const tag = if (obj.isScalar(handle)) obj.unbox(handle) else 1;
    if (tag == 2) {
        obj.writeStderr(string.stringBytes(s_obj));
    } else {
        obj.writeStdout(string.stringBytes(s_obj));
    }
    return thunk_ref.ioResultMkOk(obj.box(0));
}

pub fn ioPrimHandleFlush(_: Obj) Obj {
    return thunk_ref.ioResultMkOk(obj.box(0));
}

pub fn ioInitializing() u8 {
    return if (obj.g_initializing) 1 else 0;
}

pub fn ioMarkEndInitialization() void {
    obj.g_initializing = false;
}

pub fn mkIoUserError(str_obj: Obj) Obj {
    // IO.Error.userError (tag 18 in Init.System.IOError) wraps a String.
    const err = obj.allocCtor(18, 1, 0);
    obj.ctorSet(err, 0, str_obj);
    return err;
}

pub fn ioResultShowError(r: Obj) void {
    if (!thunk_ref.ioResultIsError(r)) return;
    const err = thunk_ref.ioResultGetError(r);
    obj.writeStderr("uncaught exception");
    if (!obj.isScalar(err) and obj.ctorNumObjs(err) >= 1) {
        const first = obj.ctorGet(err, 0);
        if (!obj.isScalar(first) and obj.ptrTag(first) == obj.tag_string) {
            obj.writeStderr(": ");
            obj.writeStderr(string.stringBytes(first));
        }
    }
    obj.writeStderr("\n");
}

pub fn ioPrimGetStdout() Obj {
    return thunk_ref.ioResultMkOk(getStdout());
}

pub fn ioPrimGetStderr() Obj {
    return thunk_ref.ioResultMkOk(getStderr());
}

// Platform queries
pub fn systemPlatformWindows(_: Obj) u8 {
    return if (builtin.target.os.tag == .windows) 1 else 0;
}
pub fn systemPlatformOsx(_: Obj) u8 {
    return if (builtin.target.os.tag == .macos) 1 else 0;
}
pub fn systemPlatformLinux(_: Obj) u8 {
    return if (builtin.target.os.tag == .linux) 1 else 0;
}
pub fn systemPlatformEmscripten(_: Obj) u8 {
    return if (builtin.target.os.tag == .emscripten) 1 else 0;
}
pub fn systemPlatformTarget(_: Obj) Obj {
    const t = comptime blk: {
        const arch = switch (builtin.target.cpu.arch) {
            .x86 => "i686",
            .x86_64 => "x86_64",
            .aarch64 => "aarch64",
            .wasm32 => "wasm32",
            else => @tagName(builtin.target.cpu.arch),
        };
        break :blk switch (builtin.target.os.tag) {
            .windows => switch (builtin.target.abi) {
                .msvc => arch ++ "-pc-windows-msvc",
                else => arch ++ "-w64-windows-gnu",
            },
            .macos => arch ++ "-apple-darwin",
            .ios => arch ++ "-apple-ios",
            .linux => switch (builtin.target.abi) {
                .android, .androideabi => arch ++ "-unknown-linux-android",
                .musl, .musleabi, .musleabihf => arch ++ "-unknown-linux-musl",
                else => arch ++ "-unknown-linux-gnu",
            },
            .freestanding => arch ++ "-unknown-unknown",
            .emscripten => arch ++ "-unknown-emscripten",
            .wasi => arch ++ "-unknown-wasi",
            else => arch ++ "-unknown-" ++ @tagName(builtin.target.os.tag),
        };
    };
    return string.mkStringUnchecked(t, t.len);
}
pub fn internalGetHardwareConcurrency(_: Obj) u32 {
    return 1;
}

pub fn ioUnsupported(name: []const u8) Obj {
    return thunk_ref.ioResultMkError(mkIoUserError(string.mkString(name)));
}

pub fn ioPrimUnsupported1(name: []const u8, a1: Obj) Obj {
    rc.dec(a1);
    return ioUnsupported(name);
}
