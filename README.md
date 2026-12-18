# lean2zig — Lean 4.35.0 IR to Pure Zig 0.17.0 Compiler & Runtime (Tier 1)

**English** | [简体中文](README.zh-CN.md)

`lean2zig` reuses the official Lean 4.35.0 frontend (full syntax, elaborator, tactics, kernel proof checking, and proof erasure), walks the `Lean.IR` call graph to **automatically trace and collect transitive cross-module dependencies (including pure `Init`/`Std` functions and `@[extern] -> @[export]` bootstrap chains)**, and emits **zero-C/C++-dependency pure Zig 0.17.0 source code** paired with a pure Zig runtime targeting Windows, macOS, Linux, Android, iOS, and zero-import **`wasm32-freestanding`**.

---

## Repository Structure

| Path | Description |
| :--- | :--- |
| `Lean2Zig/Collect.lean` | Cross-module `.ir` indexer and reachable dependency collector (automatically resolves `@[extern] -> @[export]`) |
| `Lean2Zig/ExternMap.lean` | Mapping table from Lean 4.35.0 Tier-1 `@[extern]` primitives to `rt.*` |
| `Lean2Zig/EmitZig.lean` | `Lean.IR -> Zig 0.17.0` code generator (`labeled switch`, closures, lazy global constant initialization & reset, `@[export]` C ABI wrappers) |
| `Lean2Zig/Main.lean` | `lean2zig` CLI driver and standalone Zig project generator |
| `runtime/src/` | Pure Zig 0.17.0 runtime (`object.zig`, `rc.zig`, `closure.zig`, `nat_int.zig`, `string.zig`, `array.zig`, `scalar.zig`, `thunk_ref.zig`, `io_shim.zig`, `lean_rt.zig`) |
| `runtime/test/` | Runtime unit tests (`runtime_test.zig` & `runtime_coverage_test.zig`, `std.testing.allocator` zero-leak gate) |
| `tests/cases/` | 18 Lean 4 test cases covering core features (propositional logic / SAT prover `05`, regression suite `07`, C ABI library `08`, uncaught exceptions `09`, `Lean.Data.Json` `10`, reference cycles `11`, init failure `12`, deep recursion stack test `13`, `@[csimp]` million-step tail recursion `14`, multi-threaded shared state & concurrent I/O `15`, persistent Thunk/global holding MT objects `16`, exhaustive fixed-width scalars & Float/Float32 math `17`, ByteArray/FloatArray/arity 5–17 closures/Task/dbg_trace `18`) |
| `tests/run_diff_tests.ps1` | End-to-end verification gate (compatible with both Windows PowerShell 5.1 and pwsh 7: x64 + single-threaded + 32-bit x86 unit tests, Android API 24 & iOS cross-compilation, file-redirected stdout/stderr differential tests, zero-leak checks, multi-threaded / short-lived thread / concurrent stdout verification, and live WASM execution) |
| `tests/check_extern_coverage.ps1` | Self-check script auditing `Init` `@[extern]` mapping coverage (useful when upgrading Lean versions) |
| `tests/check_test_coverage.ps1` | Audits Zig runtime `pub fn` and `ExternMap.lean` exercise coverage (>= 99% gate) |

---

## Tier-1 Capabilities

* **Full Compile-Time Proof Power**: All type checking and theorem proving is performed by the official Lean 4.35.0 kernel; proofs (`Prop`) are erased before IR generation with zero runtime cost.
* **Object Model & Perceus RC**: Unified 32-bit (`wasm32` / `x86`) and 64-bit tagged pointers (`enum(usize)`), `inc`/`dec`/`isExclusive`/`reset`/`reuse` in-place mutation, iterative stack-safe deallocation, target-adaptive default allocators (desktop multi-threaded native: `std.heap.smp_allocator`; iOS family & Android: `std.heap.c_allocator`; single-threaded native `-fsingle-threaded`: lock-free general allocator; WASM: `wasm_allocator`), and persistent global tracking with full cleanup in `rt.deinit()`.
  * **Leak-Check Boundary**: Generated standalone executables (`main.zig`) use `rt.getAllocator()` so legitimate Lean `IO.Ref`/`ST.Ref` reference cycles or out-of-bounds `arrayGetBorrowed` calls do not panic on exit; strict zero-leak verification runs in `leak_test.zig` (`zig build test`, for cycle-free programs).
* **Closures & Control Flow**: `apply_1..16` / `applyM` (exact application, partial application PAP, over-application, and >16-argument boxed functions); zero-overhead `labeled switch` lowering for join points and tail recursion.
* **Data Types & Pure Primitives**:
  * Arbitrary-precision `Nat` / `Int` (unboxed small ints + `std.math.big.int.Managed`, including `pow`, `powmod`, `gcd`, `log2`, bitwise ops, truncated & Euclidean div/mod; `Nat` literals `>= 2^31` are hoisted to persistent constants for 32-bit/WASM safety);
  * Fixed-width unsigned/signed scalars (`UInt8/16/32/64`, `USize`, `Int8/16/32/64`, `ISize`, `Bool`, `Char`) and `Float` / `Float32` (canonical NaN `toBits`, zero-libc exact `%f` round-half-even formatter, and math library);
  * UTF-8 `String` (COW, strict char-boundary validation, `replace`/`compare`/`String.Slice`), `Array` / `ByteArray` / `FloatArray` (COW, OOB stderr panic logging), `Thunk`, `ST.Ref` (`runST`), `Name`, hashing, `Lean.Data.Json`, `Panic` (customizable via `setPanicHook`), UTF-8-validated CLI arguments for `main (args : List String)`, official-compatible `uncaught exception: <IO.Error.toString>` error formatting, LLVM triple `System.Platform.target`, and streaming `IO.FS.Stream` (compatible with file redirection).
* **Cross-Platform C ABI / WASM Exports**:
  * Lean `@[export foo]` compiles to `pub export fn foo(...) callconv(.c)`.
  * Library mode or modules containing `@[export]` automatically export `lean_rt_initialize` (idempotent, returns `u8`: `0` on success, `1` if an initializer throws `IO.Error`, without aborting the host), `lean_rt_finalize`, `lean_rt_alloc_bytes`, `lean_rt_free_bytes`, `lean_rt_mk_string` (accepts nullable pointer; length 0 returns empty string), `lean_rt_string_ptr`, `lean_rt_string_len`, `lean_rt_inc`, and `lean_rt_dec`.
  * **Multi-Library Linking Rules**:
    1. **Sharing a single `lean_rt` module within one Zig build**: pass both `--export-prefix <pfx>` and `--no-runtime-exports` for secondary modules to reuse the primary module's runtime helper symbols.
    2. **Separately compiled static libraries**: each static library embeds its own runtime global state and allocator; pass **only `--export-prefix <pfx>` (do NOT pass `--no-runtime-exports`)**, and never free an object across library boundaries (always use the owning library's `<pfx>lean_rt_dec`).
  * **Ownership & Lifetime Contract**: Object handles (`usize`) returned from exported C ABI functions are owned by the caller and must be released with `<pfx>lean_rt_dec`; incoming object parameters follow Lean's standard calling convention (consumed by the callee unless annotated `@&` borrowed on the Lean side). **All previously returned handles become invalid after calling `<pfx>lean_rt_finalize()`** (persistent objects are freed on runtime teardown).

### Host Integration & Constraints

* **Three-Layer Process-Shared Concurrency Model**:
  1. **Process-Shared Allocator & Immutable Constants**: `g_allocator`, all closed constants (`_closed_*`, big-int literal caches), and `g_persistent_objs` are **shared across the process**. Constants initialize strictly once via `rt.onceIsDone` (a single atomic `acquire` load — lock-free and zero-TLS on the fast path) and are marked persistent (`rc = 0`). Short-lived thread-pool workers never duplicate or leak constants on exit without calling `finalize`. If a host supplies a custom allocator via `rt.init(alloc)`, call it once at startup with a thread-safe allocator.
     * **Per-Target Default Allocators**: Desktop multi-threaded native uses `std.heap.smp_allocator` (uses internal per-thread TLS); single-threaded native uses a lock-free general allocator; **iOS family and Android use `std.heap.c_allocator`** (reusing thread-safe libSystem / Bionic malloc and avoiding `smp_allocator`'s Zig `emutls` overhead on Android API 24–28); WASM uses `std.heap.wasm_allocator`.
  2. **Process-Level `initialize` & Atomic-RC Shared `IO.Ref`**: `initModule()` / `lean_rt_initialize()` is thread-safe and executes once per process. Module-level persistent `IO.Ref` cells use sentinel-`0` atomic `take`/`put`/`get`/`swap`; heap objects stored into them are promoted via `markMultiThreaded` to **negative atomic refcounts (`rc < 0`)**. Concurrent `IO.Ref.modify` matches official Lean semantics with zero lost updates, and **replaced values are reclaimed immediately** instead of accumulating history (local `ST.Ref` inside `runST` and local objects stay on the non-atomic `rc > 0` fast path). Note: shared values directly captured by global constants, `initialize` results, or persistent `Thunk`s are atomically frozen and retained until `finalize` (even if the backing `IO.Ref` is later updated); this retention is bounded by the number of static globals and does not grow with `IO.Ref` mutations.
  3. **Local Objects, `finalize` Active-Call Guard, & I/O**: Non-persistent local objects use fast non-atomic Perceus RC; **never pass non-persistent local `Obj` handles across threads** (pass scalars, copied bytes, or JSON across thread boundaries). Call `rt.deinit()` / `<pfx>lean_rt_finalize()` once at shutdown after all worker threads have stopped; the runtime tracks active calls with `.seq_cst` synchronization and **panics loudly (`panicInternal`) if `finalize` is invoked while another thread is still executing Lean code** instead of causing silent UAF. After a clean `finalize` (0 active calls), `lean_rt_initialize()` may be called again. OS stdout/stderr use platform-native streaming writes (Windows `WriteFile` + `SetConsoleOutputCP(65001)` at entry, Linux/Android `SYS_write`, Darwin `std.c.write`) serialized by a lightweight lock without `std.Io.Threaded`; only test/WASM capture hooks (`captureStart`/`setStdoutHook`) use TLS.
* **Flutter / Dart Host Integration**:
  * **UI isolate**: Pinned to the main UI thread; safe to call all exported functions directly.
  * **Background isolates (`Isolate.run` / `Isolate.spawn`)**: Dart schedules background isolates on a thread pool and may migrate them across OS threads across `await` boundaries. Because allocator and constants are process-shared, **stateless synchronous FFI calls (scalars/bytes/JSON in and out, holding no Lean `Obj` handles across `await`) run safely in parallel with zero constant leaks**. If you need to hold native handles across `await` or maintain long-lived thread-local state, run a dedicated native worker thread.
* **Android Targets (API 24–28 vs API 29+)**:
  * Generated `generated.zig` contains zero `threadlocal` symbols (zero TLS on constant reads), and Android defaults to Bionic `c_allocator` (avoiding `smp_allocator`'s `emutls`); only the runtime's capture/output hooks use TLS.
  * Native ELF TLS on Android requires API 29+. If your `minSdk < 29` (e.g. Flutter's default API 24), specify the API level explicitly in the Zig target triple (e.g. `-Dtarget=aarch64-linux-android.24`), or raise `minSdk` to `29`.
* **Call Stack Depth & `@[csimp]` Best Practices**:
  * **Native Executables**: Generated `main.zig` executes `main` on a large-stack worker thread (1 GiB virtual reservation on 64-bit, 256 MiB on 32-bit; Windows uses `CreateThread` with `STACK_SIZE_PARAM_IS_A_RESERVATION` so virtual space is reserved without pre-committing physical RAM; single-threaded builds fall back to the main thread) and performs argument setup and `rt.deinit()` inside that thread, alongside a 100 MiB PE stack reserve — matching Lean 4.35's `lean_run_main`.
  * **WASM & Native Library Mode**: WASM stack depth is bounded by the host engine (e.g. ~10k–20k non-tail frames in V8), and native library calls use the host thread's stack (`main.zig` and `build.zig` `stack_size` do not apply in library mode). For deep non-tail recursion in library mode, invoke exported functions from a dedicated large-stack host thread.
  * **Recommended Pattern (`@[csimp]`)**: Follow standard Lean practice — keep a natural recursive spec for proofs, write a tail-recursive implementation, prove equivalence, and tag it `@[csimp]` (see `tests/cases/14_csimp_tailrec.lean`). Lean replaces calls with the tail-recursive version, which `lean2zig` compiles to a zero-stack-growth `labeled switch` loop (handles tens of millions of iterations even in Debug and WASM).
* **Module Initialization & Sticky Failure Retry**: `initModule() bool` (idempotent and wrapped in `rt.CallGuard`, automatically called by `leanMain` and `lean_rt_initialize`) eagerly runs all reachable `@[init]` / `initialize` blocks in dependency order. If any initializer throws `IO.Error`, it prints `uncaught exception: <IO.Error.toString>` and enters a **sticky failure state** (`g_module_init_state == 3`): subsequent `initModule()` / `lean_rt_initialize()` calls immediately return `false` / `1` **without re-running earlier side-effecting initializers**. To retry after failure, first call `lean_rt_finalize()` (`rt.deinit()`) to reset all runtime state. Pure closed constants (`_closed_*`) initialize lazily on demand and are freed by `rt.deinit()`.
  * Note: The `lean --run` interpreter skips `initialize` blocks in the current source file, whereas `lean2zig` matches compiled Lean (`lean -c` + `leanc`); test `initialize` semantics against compiled outputs.
* **Direct Zig Host Integration**: Zig hosts can import `lean_rt` and `generated` directly in `build.zig` and call `gen.initModule()` and `gen.l_<name>` with zero C ABI marshaling overhead. **Multi-threaded Zig hosts calling `gen.l_*` directly should wrap boundary calls with the RAII guard `const guard = rt.CallGuard.enter(); defer guard.leave();`** so `rt.deinit()`'s active-call guard covers direct Zig calls as well.
* **iOS-Family Targets (iOS / tvOS / visionOS / watchOS)**: Zig 0.17.0's `std.Io.Threaded` does not compile on these targets (`NullFile` has no `fd` field), and Zig's default safety panic handler pulls it in via `std.Options.debug_io`, breaking Debug / ReleaseSafe builds.
  * The runtime writes directly to fd 1/2 via `std.c.write` on Darwin/iOS targets and never references `std.Io.Threaded`.
  * `lean_rt` provides a root-file panic namespace `rt.panic`: on iOS-family targets it writes `panic: <msg>` to fd 2 and calls `abort()`; on all other targets it aliases Zig's default panic handler.
  * Generated `generated.zig` includes `pub const panic = rt.panic;` (effective in library and WASM builds where it is the root module). **If a Zig host imports `generated` from its own root file, add `pub const panic = rt.panic;` to the host root file as well** (and avoid `std.Io.Threaded` in host code on iOS).
* **Unsupported Tier-2 Primitives**: Multi-threaded `Task` schedulers, `libuv` async networking/filesystem I/O, and `OpenSSL` are intentionally excluded. By default, when the CLI encounters an unmapped or Tier-2 extern, it reports the reason and exits with code 2 without emitting any output project (when calling `emitZigModule` as a library with `allowStubExterns := false`, `@compileError` is emitted at those call sites).

---

## Requirements

* **Lean 4.35.0** (Lake 5.0.0)
* **Zig 0.17.0**
* Optional: Node.js (used by the test runner to execute compiled `.wasm` binaries)

---

## Quick Start

### 1. Build the `lean2zig` Compiler

```powershell
lake build
```

### 2. Compile Any Lean File into a Standalone Zig Project

```powershell
lake exe lean2zig tests\cases\05_certified_prover.lean `
  -o tests\out\05_certified_prover `
  --emit-project `
  --runtime-path ../../../runtime/src/lean_rt.zig
```

### 3. Build, Run, Zero-Leak Test, & Cross-Compile (32-bit / WASM)

```powershell
cd tests\out\05_certified_prover

# Native 64-bit build and run (supports passing CLI args after --)
zig build run

# Strict zero-leak test gate via std.testing.allocator
zig build test

# 32-bit x86 verification (matches wasm32 32-bit usize object model)
zig build -Dtarget=x86-windows

# Cross-compile to zero-import wasm32-freestanding binary
zig build -Dtarget=wasm32-freestanding -Doptimize=ReleaseSmall
```

### 4. Run the Full Differential Test Gate & Extern Coverage Audit

```powershell
# Run full gate (x64 + x86 32-bit + file-redirected stdout/stderr + zero-leak + live WASM execution)
.\tests\run_diff_tests.ps1

# Audit Lean Init standard library @[extern] mapping coverage
.\tests\check_extern_coverage.ps1

# Audit Zig runtime pub fn & ExternMap test coverage (>= 99% gate)
.\tests\check_test_coverage.ps1
```
