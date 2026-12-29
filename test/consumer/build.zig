const std = @import("std");

pub fn build(b: *std.Build) void {
    const opts = .{ .target = b.standardTargetOptions(.{}), .optimize = b.standardOptimizeOption(.{}) };
    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test.zig"),
        .target = opts.target,
        .optimize = opts.optimize,
    }) });
    inline for (.{ "glob", "tinyglobby" }) |name| {
        tests.root_module.addImport(name, b.dependency(name, opts).module(name));
    }
    b.step("test", "Pass both results to the same caller").dependOn(&b.addRunArtifact(tests).step);
}
