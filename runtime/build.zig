const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const single_threaded = b.option(bool, "single-threaded", "Build single-threaded runtime") orelse null;

    const rt_mod = b.addModule("lean_rt", .{
        .root_source_file = b.path("src/lean_rt.zig"),
        .target = target,
        .optimize = optimize,
        .single_threaded = single_threaded,
    });

    const lib = if (target.result.cpu.arch == .wasm32)
        b.addExecutable(.{
            .name = "lean_rt",
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/wasm_smoke.zig"),
                .target = target,
                .optimize = optimize,
                .single_threaded = single_threaded,
            }),
        })
    else
        b.addLibrary(.{
            .name = "lean_rt",
            .root_module = rt_mod,
            .linkage = .static,
        });

    if (target.result.cpu.arch == .wasm32) {
        lib.root_module.addImport("lean_rt", rt_mod);
        lib.rdynamic = true;
        lib.entry = .disabled;
    }

    b.installArtifact(lib);

    const rt_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/runtime_test.zig"),
            .target = target,
            .optimize = optimize,
            .single_threaded = single_threaded,
        }),
    });
    rt_tests.root_module.addImport("lean_rt", rt_mod);

    const run_rt_tests = b.addRunArtifact(rt_tests);
    const test_step = b.step("test", "Run pure Zig Lean runtime tests");
    test_step.dependOn(&run_rt_tests.step);
}
