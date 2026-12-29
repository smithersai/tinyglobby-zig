const std = @import("std");
const glob = @import("glob");
const tiny = @import("tinyglobby");
const t = std.testing;

fn check(paths: glob.Paths) !void {
    try t.expectEqual(1, paths.items.len);
    try t.expectEqualStrings("packages/core/package.json", paths.items[0]);
}

test "one consumer can own the results of either scanner" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(t.io, "packages/core");
    try tmp.dir.writeFile(t.io, .{ .sub_path = "packages/core/package.json", .data = "{}" });
    const patterns: []const []const u8 = &.{"packages/*/package.json"};
    var first = try glob.glob(t.allocator, t.io, tmp.dir, patterns, .{});
    defer first.deinit();
    var second = try tiny.glob(t.allocator, t.io, tmp.dir, patterns, .{});
    defer second.deinit();
    try check(first);
    try check(second);
}
