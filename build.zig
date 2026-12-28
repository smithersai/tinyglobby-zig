const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const lib = b.addModule("tinyglobby", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "fdir", "picomatch" }) |name| {
        const package = b.dependency(name, .{ .target = target, .optimize = optimize });
        lib.addImport(name, package.module(name));
    }
    const tests = b.addTest(.{ .root_module = lib });
    const check = b.step("test", "Run unit tests and verify example output");
    check.dependOn(&b.addRunArtifact(tests).step);

    const example = b.addExecutable(.{
        .name = "select-workspace",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    example.root_module.addImport("tinyglobby", lib);
    const smoke = b.addRunArtifact(example);
    smoke.expectStdErrEqual("packages/core/package.json\n");
    check.dependOn(&smoke.step);
    b.step("example", "List workspace packages").dependOn(&b.addRunArtifact(example).step);

    const diff = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/differential.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    diff.root_module.addImport("tinyglobby", lib);
    b.step("differential", "Compare the generated filesystem corpus").dependOn(&b.addRunArtifact(diff).step);
}
