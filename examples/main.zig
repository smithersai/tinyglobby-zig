const std = @import("std");
const tiny = @import("tinyglobby");

pub fn main(init: std.process.Init) !void {
    const root = try std.Io.Dir.cwd().openDir(init.io, "examples/workspace", .{});
    defer root.close(init.io);
    var result = try tiny.glob(init.gpa, init.io, root, &.{
        "packages/*/package.json",
        "!packages/docs/package.json",
    }, .{});
    defer result.deinit();
    for (result.items) |name| std.debug.print("{s}\n", .{name});
}
