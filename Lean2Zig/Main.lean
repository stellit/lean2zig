import Lean
import Lean2Zig.Collect
import Lean2Zig.EmitZig

open Lean

namespace Lean2Zig

structure CliOptions where
  inputFile : System.FilePath
  outDir : System.FilePath := "."
  entries : Array Name := #[]
  emitProject : Bool := false
  runtimePath : String := "../runtime/src/lean_rt.zig"
  allowStubExterns : Bool := false
  emitRuntimeExports : Bool := true
  exportPrefix : String := ""
  dumpIR : Bool := false

private def parseName (s : String) : Name :=
  (s.splitOn ".").foldl (init := Name.anonymous) fun acc part =>
    if part.isEmpty then acc else acc.str part

private def parseArgs (args : List String) : Except String CliOptions := do
  let rec go (rest : List String) (input? : Option System.FilePath) (outDir : System.FilePath)
      (entries : Array Name) (emitProject : Bool) (runtimePath : String)
      (allowStub : Bool) (emitRtExports : Bool) (expPrefix : String) (dumpIR : Bool) :
      Except String CliOptions :=
    match rest with
    | [] =>
      match input? with
      | some f => .ok {
          inputFile := f, outDir, entries, emitProject, runtimePath,
          allowStubExterns := allowStub, emitRuntimeExports := emitRtExports,
          exportPrefix := expPrefix, dumpIR
        }
      | none => .error "Usage: lean2zig <input.lean> [-o <out_dir>] [--entry <Name>]... [--emit-project] [--runtime-path <path>] [--allow-stub-externs] [--no-runtime-exports] [--export-prefix <prefix>] [--dump-ir]"
    | "-o" :: dir :: tail | "--out" :: dir :: tail =>
      go tail input? dir entries emitProject runtimePath allowStub emitRtExports expPrefix dumpIR
    | "--entry" :: name :: tail =>
      go tail input? outDir (entries.push (parseName name)) emitProject runtimePath allowStub emitRtExports expPrefix dumpIR
    | "--emit-project" :: tail =>
      go tail input? outDir entries true runtimePath allowStub emitRtExports expPrefix dumpIR
    | "--runtime-path" :: p :: tail =>
      go tail input? outDir entries emitProject p allowStub emitRtExports expPrefix dumpIR
    | "--allow-stub-externs" :: tail =>
      go tail input? outDir entries emitProject runtimePath true emitRtExports expPrefix dumpIR
    | "--no-runtime-exports" :: tail =>
      go tail input? outDir entries emitProject runtimePath allowStub false expPrefix dumpIR
    | "--export-prefix" :: pfx :: tail =>
      go tail input? outDir entries emitProject runtimePath allowStub emitRtExports pfx dumpIR
    | "--dump-ir" :: tail =>
      go tail input? outDir entries emitProject runtimePath allowStub emitRtExports expPrefix true
    | flag :: tail =>
      if flag.startsWith "-" then .error s!"Unknown flag: {flag}"
      else
        match input? with
        | none => go tail (some flag) outDir entries emitProject runtimePath allowStub emitRtExports expPrefix dumpIR
        | some _ => .error s!"Unexpected extra positional argument: {flag}"
  go args none "." #[] false "../runtime/src/lean_rt.zig" false true "" false

private def genBuildZig (runtimeRelPath : String) (hasMain : Bool) : String :=
  "const std = @import(\"std\");\n\n" ++
  "pub fn build(b: *std.Build) void {\n" ++
  "    const target = b.standardTargetOptions(.{});\n" ++
  "    const optimize = b.standardOptimizeOption(.{});\n\n" ++
  "    const rt_mod = b.addModule(\"lean_rt\", .{\n" ++
  s!"        .root_source_file = b.path(\"{runtimeRelPath}\"),\n" ++
  "        .target = target,\n" ++
  "        .optimize = optimize,\n" ++
  "    });\n\n" ++
  "    const gen_mod = b.addModule(\"generated\", .{\n" ++
  "        .root_source_file = b.path(\"generated.zig\"),\n" ++
  "        .target = target,\n" ++
  "        .optimize = optimize,\n" ++
  "    });\n" ++
  "    gen_mod.addImport(\"lean_rt\", rt_mod);\n\n" ++
  "    if (target.result.cpu.arch == .wasm32) {\n" ++
  "        const wasm = b.addExecutable(.{\n" ++
  "            .name = \"lean_app\",\n" ++
  "            .root_module = gen_mod,\n" ++
  "        });\n" ++
  "        wasm.rdynamic = true;\n" ++
  "        wasm.entry = .disabled;\n" ++
  "        b.installArtifact(wasm);\n" ++
  "    } else {\n" ++
  (if hasMain then
    "        const exe = b.addExecutable(.{\n" ++
    "            .name = \"lean_app\",\n" ++
    "            .root_module = b.createModule(.{\n" ++
    "                .root_source_file = b.path(\"main.zig\"),\n" ++
    "                .target = target,\n" ++
    "                .optimize = optimize,\n" ++
    "            }),\n" ++
    "        });\n" ++
    "        exe.root_module.addImport(\"lean_rt\", rt_mod);\n" ++
    "        exe.root_module.addImport(\"generated\", gen_mod);\n" ++
    "        exe.stack_size = 100 * 1024 * 1024;\n" ++
    "        b.installArtifact(exe);\n\n" ++
    "        const run_cmd = b.addRunArtifact(exe);\n" ++
    "        run_cmd.addPassthruArgs();\n" ++
    "        const run_step = b.step(\"run\", \"Run compiled Lean program\");\n" ++
    "        run_step.dependOn(&run_cmd.step);\n"
  else
    "        const lib = b.addLibrary(.{\n" ++
    "            .name = \"lean_app\",\n" ++
    "            .root_module = gen_mod,\n" ++
    "            .linkage = .static,\n" ++
    "        });\n" ++
    "        b.installArtifact(lib);\n") ++
  "    }\n\n" ++
  (if hasMain then
    "    const leak_test = b.addTest(.{\n" ++
    "        .root_module = b.createModule(.{\n" ++
    "            .root_source_file = b.path(\"leak_test.zig\"),\n" ++
    "            .target = target,\n" ++
    "            .optimize = optimize,\n" ++
    "        }),\n" ++
    "    });\n" ++
    "    leak_test.root_module.addImport(\"lean_rt\", rt_mod);\n" ++
    "    leak_test.root_module.addImport(\"generated\", gen_mod);\n" ++
    "    if (target.result.cpu.arch != .wasm32) {\n" ++
    "        leak_test.stack_size = 100 * 1024 * 1024;\n" ++
    "    }\n" ++
    "    const run_leak = b.addRunArtifact(leak_test);\n" ++
    "    const test_step = b.step(\"test\", \"Run GPA zero-leak verification test\");\n" ++
    "    test_step.dependOn(&run_leak.step);\n"
  else "") ++
  "}\n"

private def genMainZig (takesArgs : Bool) : String :=
  let sharedHeader :=
    "const std = @import(\"std\");\n" ++
    "const builtin = @import(\"builtin\");\n" ++
    "const rt = @import(\"lean_rt\");\n" ++
    "const gen = @import(\"generated\");\n\n" ++
    "// Match Lean 4.35 `lean_run_main`: run on a large-stack thread (1 GiB on 64-bit, 256 MiB on 32-bit).\n" ++
    "// On Windows, use `CreateThread` with `STACK_SIZE_PARAM_IS_A_RESERVATION` so virtual address space is\n" ++
    "// reserved on demand without pre-committing 1 GiB of Private Bytes.\n" ++
    "const lean_stack_size: usize = if (@sizeOf(usize) == 8) (1 << 30) else (256 << 20);\n\n"
  let ctxBlock :=
    if takesArgs then
      "const Ctx = struct { arg_items: []const []const u8, code: u8 = 1 };\n" ++
      "fn runLean(ctx: *Ctx) void {\n" ++
      "    // Construct Lean args and finalize runtime on the worker thread so all TLS state stays thread-local.\n" ++
      "    defer rt.deinit();\n" ++
      "    const lean_args = rt.mkStringList(ctx.arg_items);\n" ++
      "    ctx.code = gen.leanMainWithArgs(lean_args);\n" ++
      "}\n\n"
    else
      "const Ctx = struct { code: u8 = 1 };\n" ++
      "fn runLean(ctx: *Ctx) void {\n" ++
      "    defer rt.deinit();\n" ++
      "    ctx.code = gen.leanMain();\n" ++
      "}\n\n"
  let threadHelper :=
    "const WinThread = if (builtin.os.tag == .windows) struct {\n" ++
    "    extern \"kernel32\" fn CreateThread(\n" ++
    "        ?*anyopaque,\n" ++
    "        usize,\n" ++
    "        *const fn (?*anyopaque) callconv(.winapi) u32,\n" ++
    "        ?*anyopaque,\n" ++
    "        u32,\n" ++
    "        ?*u32,\n" ++
    "    ) callconv(.winapi) ?std.os.windows.HANDLE;\n" ++
    "    extern \"kernel32\" fn WaitForSingleObject(std.os.windows.HANDLE, u32) callconv(.winapi) u32;\n" ++
    "    extern \"kernel32\" fn CloseHandle(std.os.windows.HANDLE) callconv(.winapi) i32;\n" ++
    "    extern \"kernel32\" fn SetConsoleOutputCP(u32) callconv(.winapi) i32;\n" ++
    "    const STACK_SIZE_PARAM_IS_A_RESERVATION: u32 = 0x00010000;\n" ++
    "    fn entry(p: ?*anyopaque) callconv(.winapi) u32 {\n" ++
    "        runLean(@ptrCast(@alignCast(p)));\n" ++
    "        return 0;\n" ++
    "    }\n" ++
    "} else struct {};\n\n" ++
    "fn runOnBigStack(ctx: *Ctx) void {\n" ++
    "    if (builtin.single_threaded) {\n" ++
    "        runLean(ctx);\n" ++
    "        return;\n" ++
    "    }\n" ++
    "    if (builtin.os.tag == .windows) {\n" ++
    "        const h = WinThread.CreateThread(null, lean_stack_size, &WinThread.entry, ctx, WinThread.STACK_SIZE_PARAM_IS_A_RESERVATION, null) orelse {\n" ++
    "            runLean(ctx);\n" ++
    "            return;\n" ++
    "        };\n" ++
    "        _ = WinThread.WaitForSingleObject(h, 0xFFFFFFFF);\n" ++
    "        _ = WinThread.CloseHandle(h);\n" ++
    "    } else {\n" ++
    "        const t = std.Thread.spawn(.{ .stack_size = lean_stack_size }, runLean, .{ctx}) catch {\n" ++
    "            runLean(ctx);\n" ++
    "            return;\n" ++
    "        };\n" ++
    "        t.join();\n" ++
    "    }\n" ++
    "}\n\n"
  let mainFn :=
    if takesArgs then
      "pub fn main(init: std.process.Init.Minimal) u8 {\n" ++
      "    if (builtin.os.tag == .windows) {\n" ++
      "        _ = WinThread.SetConsoleOutputCP(65001);\n" ++
      "    }\n" ++
      "    const alloc = rt.getAllocator();\n" ++
      "    var arg_list: std.ArrayList([]const u8) = .empty;\n" ++
      "    defer arg_list.deinit(alloc);\n" ++
      "    var it = init.args.iterateAllocator(alloc) catch @panic(\"failed to read CLI args\");\n" ++
      "    defer it.deinit();\n" ++
      "    _ = it.skip(); // skip argv[0] to match Lean `main (args : List String)`\n" ++
      "    while (it.next()) |a| {\n" ++
      "        arg_list.append(alloc, a) catch @panic(\"oom\");\n" ++
      "    }\n" ++
      "    var ctx: Ctx = .{ .arg_items = arg_list.items };\n" ++
      "    runOnBigStack(&ctx);\n" ++
      "    return ctx.code;\n" ++
      "}\n"
    else
      "pub fn main() u8 {\n" ++
      "    if (builtin.os.tag == .windows) {\n" ++
      "        _ = WinThread.SetConsoleOutputCP(65001);\n" ++
      "    }\n" ++
      "    var ctx: Ctx = .{};\n" ++
      "    runOnBigStack(&ctx);\n" ++
      "    return ctx.code;\n" ++
      "}\n"
  sharedHeader ++ ctxBlock ++ threadHelper ++ mainFn

private def genLeakTestZig : String :=
  "const std = @import(\"std\");\n" ++
  "const rt = @import(\"lean_rt\");\n" ++
  "const gen = @import(\"generated\");\n\n" ++
  "fn discardOutput(_: []const u8) void {}\n\n" ++
  "test \"Lean program runs with zero memory leaks under std.testing.allocator\" {\n" ++
  "    rt.init(std.testing.allocator);\n" ++
  "    defer rt.deinit();\n" ++
  "    rt.setStdoutHook(&discardOutput);\n" ++
  "    rt.setStderrHook(&discardOutput);\n" ++
  "    const code = gen.leanMain();\n" ++
  "    try std.testing.expectEqual(@as(u8, 0), code);\n" ++
  "}\n"

def runCompiler (cli : CliOptions) : IO UInt32 := do
  unsafe Lean.enableInitializersExecution
  Lean.initSearchPath (← Lean.findSysroot)
  let input ← IO.FS.readFile cli.inputFile
  let modName := Name.mkSimple (cli.inputFile.fileStem.getD "Main")
  let env? ← Lean.Elab.runFrontend input {} cli.inputFile.toString modName
  let some env := env? | do
    IO.eprintln s!"lean2zig: Lean elaboration/type-checking failed for {cli.inputFile}"
    return 1

  let idx := buildIRIndex env
  let baseRoots :=
    if cli.entries.isEmpty then idx.localNames
    else cli.entries
  -- Collect reachable decls first, then check if `main` or ANY reachable decl (including indirect
  -- dependencies) is an IO initializer; if so, also collect `IO.Error.toString`.
  let prog0 := collectReachable env idx baseRoots
  let ioErrToStr? := idx.exportMap.get? "lean_io_error_to_string"
  let needsErrFormatting :=
    baseRoots.contains `main ||
    prog0.fdecls.any fun d =>
      let n := d.name
      isIOUnitInitFn env n || isIOUnitBuiltinInitFn env n ||
      (getBuiltinInitFnNameFor? env n <|> getInitFnNameFor? env n).isSome
  let prog :=
    match needsErrFormatting, ioErrToStr? with
    | true, some fn =>
      if prog0.allDecls.contains fn then prog0
      else collectReachable env idx (baseRoots.push fn)
    | _, _ => prog0
  if cli.dumpIR then
    IO.println s!"-- Collected {prog.fdecls.size} fdecls, {prog.externs.size} externs, {prog.missing.size} missing"
    for d in prog.fdecls do
      IO.println (toString (IR.formatDecl d))

  if !prog.missing.isEmpty then
    IO.eprintln s!"lean2zig warning: {prog.missing.size} missing IR decl(s): {prog.missing.toList}"

  let res := emitZigModule env prog baseRoots {
    allowStubExterns := cli.allowStubExterns
    emitMainWrapper := true
    emitRuntimeExports := cli.emitRuntimeExports
    exportPrefix := cli.exportPrefix
    ioErrorToStringFn? := if needsErrFormatting then ioErrToStr? else none
  }

  if !res.unmappedExterns.isEmpty then
    IO.eprintln s!"lean2zig: {res.unmappedExterns.size} unmapped extern(s):"
    for (declName, cName) in res.unmappedExterns do
      IO.eprintln s!"  - {declName} -> \"{cName}\""
    if !cli.allowStubExterns then
      IO.eprintln "lean2zig: aborting without writing output (pass --allow-stub-externs to emit stubs)"
      return 2

  IO.FS.createDirAll cli.outDir
  let genPath := cli.outDir / "generated.zig"
  IO.FS.writeFile genPath res.zigCode

  if cli.emitProject then
    IO.FS.writeFile (cli.outDir / "build.zig") (genBuildZig cli.runtimePath res.hasMain)
    if res.hasMain then
      IO.FS.writeFile (cli.outDir / "main.zig") (genMainZig res.mainTakesArgs)
      IO.FS.writeFile (cli.outDir / "leak_test.zig") genLeakTestZig

  IO.println s!"lean2zig: emitted {genPath} ({prog.fdecls.size} Lean funcs, {prog.externs.size} externs, {res.exportedSymbols.size} C exports)"
  return 0

end Lean2Zig

def main (args : List String) : IO UInt32 := do
  match Lean2Zig.parseArgs args with
  | .error msg =>
    IO.eprintln msg
    return 1
  | .ok cli =>
    Lean2Zig.runCompiler cli
