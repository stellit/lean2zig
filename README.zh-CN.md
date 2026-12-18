# lean2zig — Lean 4.35.0 IR 到纯 Zig 0.17.0 编译器与运行时（档位 1）

[English](README.md) | **简体中文**

`lean2zig` 复用官方 Lean 4.35.0 前端（完整语法、Elaborator、Tactic、Kernel 证明校验与证明擦除），沿 `Lean.IR` 调用图**自动追踪并收集跨模块可达依赖（含 `Init`/`Std` 纯函数与 `@[extern] → @[export]` 引导链）**，将其转译为**零 C/C++ 依赖的纯 Zig 0.17.0 源码**，配合纯 Zig Runtime 编译到 Windows / macOS / Linux / Android / iOS 及 **`wasm32-freestanding`**。

---

## 目录结构

| 目录 / 文件 | 说明 |
| :--- | :--- |
| `Lean2Zig/Collect.lean` | 跨模块 `.ir` 索引器与可达依赖收集器（自动解析 `@[extern] → @[export]`） |
| `Lean2Zig/ExternMap.lean` | Lean 4.35.0 Tier-1 `@[extern]` 原语到 `rt.*` 的映射表 |
| `Lean2Zig/EmitZig.lean` | `Lean.IR → Zig 0.17.0` 代码生成器（`labeled switch`、闭包、全局常量惰性初始化与重置、`@[export]` C ABI 导出） |
| `Lean2Zig/Main.lean` | `lean2zig` CLI 入口与独立 Zig 工程生成器 |
| `runtime/src/` | 纯 Zig 0.17.0 Runtime（`object.zig`、`rc.zig`、`closure.zig`、`nat_int.zig`、`string.zig`、`array.zig`、`scalar.zig`、`thunk_ref.zig`、`io_shim.zig`、`lean_rt.zig`） |
| `runtime/test/` | Runtime 单元测试（`runtime_test.zig` 与 `runtime_coverage_test.zig`，`std.testing.allocator` 零泄漏门禁） |
| `tests/cases/` | 18 个覆盖全特性的 Lean 4 测试用例（含命题逻辑/SAT 证明器 `05`、回归套件 `07`、C ABI 库 `08`、未捕获异常 `09`、`Lean.Data.Json` `10`、引用环 `11`、初始化失败 `12`、深递归栈测试 `13`、`@[csimp]` 百万级尾递归 `14`、多线程共享状态与并发输出 `15`、持久 Thunk/全局常量持有 MT 对象回收 `16`、全量定宽标量与 Float/Float32 数学库 `17`、ByteArray/FloatArray/5–17 参数闭包/Task/dbg_trace `18`） |
| `tests/run_diff_tests.ps1` | 全自动门禁脚本（兼容 Windows PowerShell 5.1 与 pwsh 7：x64 + 单线程 + 32 位 x86 单测 + Android API 24 & iOS 交叉编译 + 文件重定向 stdout/stderr 差分 + 零泄漏 + 多线程/短命线程/并发输出验证 + 全用例 WASM 实机比对） |
| `tests/check_extern_coverage.ps1` | `Init` 标准库 `@[extern]` 映射覆盖率自检脚本（用于 Lean 升级时扫描新增原语） |
| `tests/check_test_coverage.ps1` | Zig Runtime 函数与 `ExternMap` 测试覆盖率自检脚本（>= 99% 门禁） |

---

## 档位 1 支持能力

* **完整编译期证明能力**：由官方 Lean 4.35.0 内核执行全部类型检查与定理证明，证明项（`Prop`）在进入 IR 前已擦除，零运行期开销。
* **对象模型与 Perceus RC**：32 位（`wasm32` / `x86`）与 64 位统一的安全 Tagged Pointer（`enum(usize)`）、`inc`/`dec`/`isExclusive`/`reset`/`reuse` 原地复用、迭代防栈溢出释放；默认分配器自动适配目标（桌面多线程原生用 `std.heap.smp_allocator`，iOS 系列与 Android 用 `std.heap.c_allocator`，单线程原生 `-fsingle-threaded` 用非锁通用分配器，WASM 用 `wasm_allocator`）；持久全局对象注册与 `rt.deinit()` 全量回收。
  * **泄漏检测边界**：生成的独立可执行程序 `main.zig` 默认使用 `rt.getAllocator()`，不会因为 Lean 允许的 `IO.Ref`/`ST.Ref` 引用环或 `arrayGetBorrowed` 越界泄漏而在退出时 panic；严格的零泄漏门禁位于 `leak_test.zig`（`zig build test`，适用于不构造引用环的程序）。
* **闭包与控制流**：`apply_1..16` / `applyM`（完整支持精确调用、部分应用 PAP、过应用及 >16 参数装箱函数）；`labeled switch` 零开销映射 Join Points 与尾递归。
* **数据类型与纯计算原语**：
  * 任意精度 `Nat` / `Int`（小整数 unboxed + `std.math.big.int.Managed`，含 `pow`/`powmod`/`gcd`/`log2`/位运算/截断除模与欧几里得除模；>= 2^31 的 `Nat` 字面量自动提升为持久常量以兼容 32 位/WASM）；
  * 定宽无符号/有符号标量（`UInt8/16/32/64`、`USize`、`Int8/16/32/64`、`ISize`、`Bool`、`Char`）及 `Float` / `Float32`（NaN `toBits` 规范化 + 零 libc 精确 `%f` round-half-even 格式化 + 数学库）；
  * UTF-8 `String`（COW、严格字符边界检查、`replace`/`compare`/`String.Slice`）、`Array` / `ByteArray` / `FloatArray`（COW、越界 stderr panic 日志）、`Thunk`、`ST.Ref`（`runST`）、`Name`、Hash、`Lean.Data.Json`、`Panic`（支持自定义 `setPanicHook`）、经 UTF-8 校验的命令行参数 `main (args : List String)`、与官方一致的 `uncaught exception: <IO.Error.toString>` 异常输出、LLVM 三元组 `System.Platform.target` 与流式 `IO.FS.Stream`（兼容文件重定向）。
* **跨平台 C ABI / WASM 导出**：
  * Lean 侧 `@[export foo]` 自动生成 `pub export fn foo(...) callconv(.c)`；
  * 库模式或含 `@[export]` 的模块会自动导出 `lean_rt_initialize`（幂等，返回 `u8`：`0` 成功，`1` 表示初始化器抛出 `IO.Error`，不中止宿主进程）、`lean_rt_finalize`、`lean_rt_alloc_bytes`、`lean_rt_free_bytes`、`lean_rt_mk_string`（接受可空指针，长度为 0 返回空串）、`lean_rt_string_ptr`、`lean_rt_string_len`、`lean_rt_inc`、`lean_rt_dec`；
  * **多库链接规则**：
    1. **同一次 Zig 构建中共享同一份 `lean_rt` 模块**：次级模块可同时传 `--export-prefix <pfx>` 与 `--no-runtime-exports`，复用主模块导出的运行时辅助符号；
    2. **分别编译的多个独立静态库**：每个静态库各自内嵌独立的运行时全局状态与分配器，因此应**仅使用 `--export-prefix <pfx>`（不要传 `--no-runtime-exports`）**，且严禁跨库释放对象（必须用对应库的 `<pfx>lean_rt_dec` 释放）；
  * **所有权与生命周期约定**：C ABI 导出函数返回的对象句柄（`usize`）归宿主所有，宿主使用完毕后必须调用对应库的 `<pfx>lean_rt_dec` 释放；传入的对象参数遵循 Lean 标准调用约定（默认由被调函数消费，除非 Lean 侧标注 `@&` 借用）。**调用 `<pfx>lean_rt_finalize()` 后，宿主此前持有的全部对象句柄均失效**（持久对象已随运行时回收）。

### 宿主集成与约束说明

* **三层进程共享并发模型**：
  1. **进程级共享分配器与不可变常量**：`g_allocator`、所有闭项常量（`_closed_*`、大数字面量缓存）与 `g_persistent_objs` 均为**进程级共享**。常量通过 `rt.onceIsDone`（单次原子 `acquire` 读，热路径零锁、零 TLS）在进程内严格初始化一次并标记为持久对象（`rc = 0`），不会按线程重复构造，短命线程池线程退出时不调用 `finalize` 也不会泄漏常量；若宿主通过 `rt.init(alloc)` 传入自定义分配器，应在启动时调用一次并确保传入线程安全的分配器。
     * **各平台默认分配器**：桌面端多线程原生默认 `std.heap.smp_allocator`（其内部含每线程 TLS 索引）；单线程原生用无锁通用分配器；**iOS 系列与 Android 默认 `std.heap.c_allocator`**（直接复用 libSystem / Bionic 的线程安全原生 malloc，在 Android API 24–28 下彻底避开 `smp_allocator` 的 Zig `emutls` 分配开销）；WASM 默认 `std.heap.wasm_allocator`。
  2. **进程级 `initialize` 与原子 RC 共享 `IO.Ref`**：`initModule()` / `lean_rt_initialize()` 线程安全且在进程内仅执行一次；模块级持久 `IO.Ref` 使用基于哨兵 `0` 的原子 `take`/`put`/`get`/`swap`，存入其中的新堆对象会通过 `markMultiThreaded` 转为**负引用计数多线程对象（`rc < 0`，原子增减计数）**。因此多线程并发 `IO.Ref.modify` 与官方 Lean 语义一致、无丢失更新，且**旧版本在替换后立即释放**，不会堆积历史版本（局部 `runST` 内的 `ST.Ref` 与普通对象保持非原子 `rc > 0` 快路径）。注：若某个共享值被全局常量、`initialize` 结果或持久 `Thunk` 直接捕获/引用，它会被冻结并保留至 `finalize` 时统一释放（即使对应的 `IO.Ref` 之后更新为新值）；此类保留受代码中常量个数上限约束，不会随 `IO.Ref` 更新次数增长。
  3. **局部对象、`finalize` 安全守卫与 I/O**：普通非持久局部对象维持高性能非原子 Perceus RC，**禁止将非持久局部 `Obj` 句柄跨线程传递**（跨线程请传标量、拷贝字节或 JSON）。进程退出且所有工作线程停止后统一调用一次 `rt.deinit()` / `<pfx>lean_rt_finalize()`；Runtime 维护在途调用原子计数器，**若仍有其他线程正在执行导出函数时误调 `finalize`，会立刻报错（`panicInternal`）而非引发静默 UAF**。干净 `finalize`（在途调用为 0）后可再次调用 `lean_rt_initialize()` 重新初始化。OS 标准输出/错误使用平台原生流式写（Windows `WriteFile` + 入口 `SetConsoleOutputCP(65001)`、Linux/Android `SYS_write`、Darwin `std.c.write`）并加轻量输出锁防同行交错，不依赖 `std.Io.Threaded`；仅测试/WASM 输出捕获钩子（`captureStart`/`setStdoutHook`）为线程私有（TLS）。
* **Flutter / Dart 宿主集成注意**：
  * **UI isolate**：固定绑定在主 UI 线程，可直接安全调用所有导出函数。
  * **后台 isolate（`Isolate.run` / `Isolate.spawn`）**：Dart VM 会在线程池上调度后台 isolate，且在 `await` 前后可能迁移到不同的 OS 线程。由于常量与分配器已进程级共享，**无状态的单次同步 FFI 调用（标量/字节/JSON 进出，不在 `await` 前后持有任何 Lean `Obj` 句柄）可安全并发运行且无常量泄漏**；若业务需要跨 `await` 持有原生句柄或有长生命周期上下文，建议在原生层维护专用工作线程与 Dart 通信。
* **Android 目标（API 24–28 vs API 29+）**：
  * 生成的 `generated.zig` 不含任何 `threadlocal` 符号，常量读取零 TLS，且 Android 默认使用 Bionic `c_allocator`（避免 `smp_allocator` 的 `emutls`）；仅 Runtime 的输出/捕获钩子使用 TLS；
  * Android 原生 ELF TLS 需要 API 29+。若宿主 `minSdk < 29`（例如 Flutter 默认的 API 24），Zig 交叉编译目标请显式指定 API 版本（如 `-Dtarget=aarch64-linux-android.24`），或将 `minSdk` 提升至 `29`。
* **调用栈深度与 `@[csimp]` 最佳实践**：
  * **原生可执行程序**：生成的 `main.zig` 在大栈工作线程上运行 `main`（64 位预留 1 GiB、32 位预留 256 MiB；Windows 通过 `CreateThread` + `STACK_SIZE_PARAM_IS_A_RESERVATION` 仅预留虚拟地址空间而不预提交内存，单线程构建自动回退主线程），并在该工作线程内完成参数构造与 `rt.deinit()`，同时保留 100 MiB PE 栈预留，与 Lean 4.35 的 `lean_run_main` 行为一致。
  * **WASM 与原生库模式**：WASM 下调用栈深度受宿主引擎限制（如 V8 仅约 1–2 万层非尾递归），原生静态/动态库模式下受限于宿主调用线程的栈大小，`main.zig` 的大栈线程与 `build.zig` 中的 `stack_size` 均不会作用于库模式。若在原生库宿主中有深递归需求，可在宿主侧创建大栈专用线程来调用 Lean 导出函数。
  * **推荐写法（`@[csimp]`）**：对需要深层迭代的算法，建议采用 Lean 标准做法——保留自然递归规格函数用于形式化证明，另写尾递归实现并证明两者等价后标注 `@[csimp]`（参考 `tests/cases/14_csimp_tailrec.lean`）。Lean 编译器会自动将调用替换为尾递归版本，再由 `lean2zig` 编译为零栈增长的 `labeled switch` 循环（在 Debug 与 WASM 下均可轻松运行千万级迭代）。
* **模块初始化语义与失败重试**：`initModule() bool`（幂等且内置 `rt.CallGuard`，由 `leanMain` 和 `lean_rt_initialize` 自动调用）会立即按依赖顺序执行所有可达的 `@[init]` / `initialize` 初始化器。若任一初始化器抛出 `IO.Error`，会打印 `uncaught exception: <IO.Error.toString>` 并进入**失败粘滞态**（`g_module_init_state == 3`），后续重复调用 `initModule()` / `lean_rt_initialize()` 会直接返回 `false` / `1`，**绝不重复执行已经成功的部分副作用初始化器**；若宿主需要重试初始化，必须先调用 `lean_rt_finalize()`（即 `rt.deinit()`）清理并重置全部状态后再调用 `lean_rt_initialize()`。无副作用的闭项常量（`_closed_*`）保持按需惰性初始化并在 `rt.deinit()` 时统一回收。
  * 注：`lean --run` 解释器不执行当前源文件的 `initialize` 块，而 `lean2zig` 与官方编译版 Lean 行为一致；涉及 `initialize` 语义的测试应直接验证编译产物或与 `lean -c` + `leanc` 编译版对照。
* **Zig 宿主直接集成**：若宿主本身也是 Zig 工程，无需经由 C ABI，可直接在 `build.zig` 中导入 `lean_rt` 与 `generated` 模块并调用 `gen.initModule()` 与 `gen.l_<函数名>`，零封送开销。**多线程 Zig 宿主在边界处直接调用 `gen.l_*` 时，应使用 RAII 守卫 `const guard = rt.CallGuard.enter(); defer guard.leave();`**，使 `rt.deinit()` 的在途调用保护同样覆盖直接 Zig 调用。
* **iOS 系列目标（iOS / tvOS / visionOS / watchOS）**：Zig 0.17.0 标准库的 `std.Io.Threaded` 在这些目标上编译不过（`NullFile` 没有 `fd` 字段），而 Zig 默认的安全 panic 处理函数会经 `std.Options.debug_io` 引用它，所以任何 Debug / ReleaseSafe 构建都会失败。
  * Runtime 在这些目标上改用 `std.c.write` 直接写 fd 1/2，不再引用 `std.Io.Threaded`；
  * `lean_rt` 提供根文件用的 panic 命名空间 `rt.panic`：在 iOS 系列目标上把 `panic: <msg>` 写到 fd 2 后 `abort()`，在其他目标上与 Zig 默认选择完全相同；
  * 生成的 `generated.zig` 已自带 `pub const panic = rt.panic;`（库模式与 wasm 下它就是根文件）；**若由 Zig 宿主作根文件导入 `generated`，宿主根文件也要加这一行**（宿主自己的代码也不能在 iOS 上引用 `std.Io.Threaded`）。
* **不支持的档位 2 原语**：不包含多线程 `Task` 调度器、`libuv` 异步网络/文件 IO 与 `OpenSSL`；默认模式下 CLI 遇到未映射或已标记为档位 2 的原语会列出原因并直接以退出码 2 中止，不写出任何目标工程文件（若以库方式直接调用 `emitZigModule` 且 `allowStubExterns := false`，则会在对应调用点生成 `@compileError`）。

---

## 环境要求

* **Lean 4.35.0**（Lake 5.0.0）
* **Zig 0.17.0**
* 可选：Node.js（用于在测试脚本中实机执行生成的 `.wasm` 二进制）

---

## 快速开始

### 1. 构建 `lean2zig` 编译器

```powershell
lake build
```

### 2. 将任意 Lean 文件转译为独立 Zig 工程

```powershell
lake exe lean2zig tests\cases\05_certified_prover.lean `
  -o tests\out\05_certified_prover `
  --emit-project `
  --runtime-path ../../../runtime/src/lean_rt.zig
```

### 3. 编译、运行、零泄漏测试与跨平台（32 位 / WASM）构建

```powershell
cd tests\out\05_certified_prover

# 原生 64 位编译并运行（支持 -- 传递命令行参数）
zig build run

# 启用 std.testing.allocator 零内存泄漏门禁
zig build test

# 32 位 x86 目标验证（对齐 wasm32 32 位 usize 对象模型）
zig build -Dtarget=x86-windows

# 交叉编译为零依赖 wasm32-freestanding 二进制
zig build -Dtarget=wasm32-freestanding -Doptimize=ReleaseSmall
```

### 4. 运行全套自动化差分测试、门禁与原语覆盖检查

```powershell
# 运行全套门禁（x64 + x86 32 位 + 文件重定向 stdout/stderr + 零泄漏 + 全用例 WASM 实机执行）
.\tests\run_diff_tests.ps1

# 检查 Lean Init 标准库 @[extern] 映射覆盖情况
.\tests\check_extern_coverage.ps1

# 检查 Zig Runtime 函数与 ExternMap 测试覆盖率（>= 99% 门禁）
.\tests\check_test_coverage.ps1
```
