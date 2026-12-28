const std = @import("std");
const tiny = @import("tinyglobby");
const t = std.testing;
const Paths = []const []const u8;

const Case = struct {
    patterns: Paths,
    ignore: Paths,
    dot: bool,
    files: Paths,
};

test "files selected by npm tinyglobby" {
    const reference = @embedFile("vectors.json");
    const cases = try std.json.parseFromSlice([]const Case, t.allocator, reference, .{});
    defer cases.deinit();
    const dir = try std.Io.Dir.cwd().openDir(t.io, ".zig-cache/tiny-fixtures", .{});
    defer dir.close(t.io);
    var differences: usize = 0;
    for (cases.value) |case| {
        var files = try tiny.glob(t.allocator, t.io, dir, case.patterns, .{ .ignore = case.ignore, .dot = case.dot });
        defer files.deinit();
        t.expectEqualDeep(case.files, files.items) catch {
            std.debug.print("patterns={f} ignore={f} dot={}\n", .{ std.json.fmt(case.patterns, .{}), std.json.fmt(case.ignore, .{}), case.dot });
            differences += 1;
        };
    }
    try t.expect(cases.value.len >= 100);
    try t.expectEqual(0, differences);
}
