//! Synchronous workspace globs for regular files below an open POSIX directory.
const std = @import("std");
const fdir = @import("fdir");
const pico = @import("picomatch");
const Allocator = std.mem.Allocator;
const Text = []const u8;

pub const ExpansionLimits = pico.ExpansionLimits;

pub const Options = struct {
    /// Bound each compiled selector, including negations and ignores.
    strict_brace_limits: ?ExpansionLimits = null,
    ignore: []const Text = &.{},
    dot: bool = false,
    /// Links are never followed. By default an encountered link fails the scan.
    skip_symlinks: bool = false,
    max_entries: usize = 1_000_000,
    /// Limits the sum of file path lengths before pattern matching.
    max_path_bytes: usize = 64 * 1024 * 1024,
};

const Rule = struct {
    matcher: pico.Matcher,
    negative: bool,
};

const Rules = struct {
    list: std.ArrayList(Rule) = .empty,
    positive: bool = false,
    // Borrowed from patterns. All inclusions must agree before we can
    // reject a candidate by name without running the matchers.
    shared_leaf: ?Text = null,
    simple: bool = true,

    fn deinit(self: *Rules, a: Allocator) void {
        for (self.list.items) |*r| r.matcher.deinit();
        self.list.deinit(a);
    }

    fn parse(self: *Rules, a: Allocator, patterns: []const Text, ignore: bool, options: Options) !void {
        for (patterns) |raw| {
            if (raw.len == 0) continue;
            const negative = isExclusion(raw);
            if (negative and (ignore or isExclusion(raw[1..]))) continue;
            const pattern = try relative(if (negative) raw[1..] else raw);
            if (pattern.len == 0 or std.mem.eql(u8, pattern, ".")) continue;
            try self.list.ensureUnusedCapacity(a, 1);
            self.list.appendAssumeCapacity(.{
                .matcher = try pico.Matcher.init(a, pattern, .{
                    .dot = options.dot,
                    .nonegate = true,
                    .strict_brace_limits = options.strict_brace_limits,
                }),
                .negative = negative or ignore,
            });
            self.simple = self.simple and simpleSelector(pattern);
            if (!negative and !ignore) {
                const leaf = literalLeaf(pattern);
                if (!self.positive) {
                    self.shared_leaf = leaf;
                } else if (self.shared_leaf) |expected| {
                    if (leaf == null or !std.mem.eql(u8, leaf.?, expected)) self.shared_leaf = null;
                }
                self.positive = true;
            }
        }
    }

    fn keep(self: *const Rules, a: Allocator, path: Text) !bool {
        // Complex or exceptionally deep selectors can exhaust a matcher
        // work budget even for the wrong leaf. Keep their normal error path.
        if (self.simple and path.len <= 4096) {
            if (self.shared_leaf) |leaf| {
                if (!std.mem.eql(u8, leaf, std.fs.path.basenamePosix(path))) {
                    if (!std.unicode.utf8ValidateSlice(path)) return error.InvalidUtf8;
                    return false;
                }
            }
        }
        var accepted = false;
        for (self.list.items) |*rule| {
            if (!rule.negative) {
                if (!accepted) accepted = try rule.matcher.matches(a, path);
                continue;
            }
            // A rejected directory removes every file below it, even if a
            // later inclusion would select a descendant.
            if (try rule.matcher.matches(a, path)) return false;
            var pos: usize = 0;
            while (std.mem.findScalarPos(u8, path, pos, '/')) |end| {
                if (try rule.matcher.matches(a, path[0..end])) return false;
                pos = end + 1;
            }
        }
        return accepted;
    }
};

fn literalLeaf(pattern: Text) ?Text {
    const leaf = std.fs.path.basenamePosix(pattern);
    if (leaf.len == 0) return null;
    for (leaf) |ch| switch (ch) {
        '0'...'9', 'A'...'Z', 'a'...'z', '.', '_', '-' => {},
        else => return null,
    };
    return leaf;
}

// At most 64 components and one alternative on a path of at most 4096
// bytes keep the match matrix below 64 * 4098 cells. Only whole-component
// stars are allowed, so there are no nested expressions to expand.
fn simpleSelector(pattern: Text) bool {
    if (std.mem.countScalar(u8, pattern, '/') >= 64) return false;
    var parts = std.mem.splitScalar(u8, pattern, '/');
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "*") or std.mem.eql(u8, part, "**")) continue;
        if (literalLeaf(part) == null) return false;
    }
    return true;
}

fn isExclusion(pattern: Text) bool {
    return pattern.len > 0 and pattern[0] == '!' and (pattern.len == 1 or pattern[1] != '(');
}

fn relative(raw: Text) !Text {
    if (!std.unicode.utf8ValidateSlice(raw) or std.mem.findScalar(u8, raw, 0) != null) return error.InvalidPattern;
    var pattern = raw;
    while (std.mem.startsWith(u8, pattern, "./")) pattern = pattern[2..];
    if (std.mem.startsWith(u8, pattern, "/")) return error.InvalidPattern;
    pattern = std.mem.trimEnd(u8, pattern, "/");
    var parts = std.mem.splitScalar(u8, pattern, '/');
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "..")) return error.InvalidPattern;
    }
    return pattern;
}

fn before(_: void, lhs: Text, rhs: Text) bool {
    return std.mem.lessThan(u8, lhs, rhs);
}

fn pruneDependencies(name: Text, _: Text) bool {
    return std.mem.eql(u8, name, "node_modules") or std.mem.eql(u8, name, "bower_components");
}

fn contains(patterns: []const Text, wanted: Text) bool {
    for (patterns) |p| if (std.mem.eql(u8, p, wanted)) return true;
    return false;
}

pub const Paths = fdir.Paths;

/// Return owned, byte-sorted relative file names. Call deinit once on the
/// result. Patterns are borrowed only during the call. No directory expansion.
pub fn glob(allocator: Allocator, io: std.Io, root: std.Io.Dir, patterns: []const Text, options: Options) !Paths {
    var rules: Rules = .{};
    defer rules.deinit(allocator);
    try rules.parse(allocator, patterns, false, options);
    if (!rules.positive) return .{ .allocator = allocator, .items = &.{} };
    try rules.parse(allocator, options.ignore, true, options);
    const skip_dependencies = contains(options.ignore, "**/node_modules/**") and
        contains(options.ignore, "**/bower_components/**");
    var candidates = try fdir.crawl(allocator, io, root, .{
        .max_entries = options.max_entries,
        .max_result_bytes = options.max_path_bytes,
        .symlinks = if (options.skip_symlinks) .skip else .reject,
        .exclude = if (skip_dependencies) pruneDependencies else null,
    });
    defer candidates.deinit();
    var files: std.ArrayList(Text) = .empty;
    errdefer {
        for (files.items) |path| allocator.free(path);
        files.deinit(allocator);
    }
    // Even when the caller uses an arena, reuse matcher scratch between paths.
    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    for (candidates.items) |path| {
        _ = scratch.reset(.retain_capacity);
        if (!try rules.keep(scratch.allocator(), path)) continue;
        try files.ensureUnusedCapacity(allocator, 1);
        files.appendAssumeCapacity(try allocator.dupe(u8, path));
    }
    std.mem.sort(Text, files.items, {}, before);
    return .{ .allocator = allocator, .items = try files.toOwnedSlice(allocator) };
}

const t = std.testing;

fn expectPaths(root: std.Io.Dir, patterns: []const Text, opts: Options, expected: []const Text) !void {
    var result = try glob(t.allocator, t.io, root, patterns, opts);
    defer result.deinit();
    try t.expectEqualDeep(expected, result.items);
}

test "overlapping globs, whole subtree exclusions and explicit dot paths" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    for ([_]Text{ "packages/core", "packages/docs", "packages/.build", "packages/docs/example" }) |dir| {
        try tmp.dir.createDirPath(t.io, dir);
        const d = try tmp.dir.openDir(t.io, dir, .{});
        defer d.close(t.io);
        try d.writeFile(t.io, .{ .sub_path = "package.json", .data = "{}" });
    }
    const patterns = &[_]Text{ "!packages/docs", "./packages/*/package.json", "packages/**/package.json" };
    try expectPaths(tmp.dir, patterns, .{}, &.{"packages/core/package.json"});
    try expectPaths(tmp.dir, patterns, .{ .dot = true }, &.{ "packages/.build/package.json", "packages/core/package.json" });
    try expectPaths(tmp.dir, &.{"packages/.build/*"}, .{}, &.{"packages/.build/package.json"});
}

test "negative-only patterns do no work and invalid roots fail before walking" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "README.md", .data = "" });
    try expectPaths(tmp.dir, &.{ "", "!docs" }, .{ .max_entries = 0 }, &.{});
    try expectPaths(tmp.dir, &.{ "README.md", "!README.md", "*" }, .{}, &.{});
    for ([_]Text{ "../*", "!pkg/../*", "/etc", ".//absolute", "a\x00b", "\xff" }) |pattern| {
        try t.expectError(error.InvalidPattern, glob(t.allocator, t.io, tmp.dir, &.{pattern}, .{}));
    }
    try t.expectError(error.EntryLimitExceeded, glob(t.allocator, t.io, tmp.dir, &.{"*"}, .{ .max_entries = 0 }));
    try t.expectError(error.ResultLimitExceeded, glob(t.allocator, t.io, tmp.dir, &.{"*"}, .{ .max_path_bytes = 1 }));
}

test "named classes and short extension globs compare complete file lists" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    for ([_]Text{ "a.ts", "é.ts", "a.", "a.." }) |name| try tmp.dir.writeFile(t.io, .{ .sub_path = name, .data = "" });
    try expectPaths(tmp.dir, &.{"[[:alpha:]].ts"}, .{}, &.{"a.ts"});
    try expectPaths(tmp.dir, &.{"*.*"}, .{}, &.{ "a..", "a.ts", "é.ts" });
    try expectPaths(tmp.dir, &.{ "*.ts", "![[:alpha:]].ts" }, .{}, &.{"é.ts"});
}

test "strict limits apply to each selector before traversal" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    for ([_]Text{ "a.ts", "b.ts", "c.ts" }) |name| try tmp.dir.writeFile(t.io, .{ .sub_path = name, .data = "" });
    const short: Options = .{ .strict_brace_limits = .{ .max_results = 1 }, .max_entries = 0 };
    try t.expectError(error.ExpansionLimit, glob(t.allocator, t.io, tmp.dir, &.{"{a,b}.ts"}, short));
    try t.expectError(error.ExpansionLimit, glob(t.allocator, t.io, tmp.dir, &.{ "*.ts", "!{a,b}.ts" }, short));
    var ignored = short;
    ignored.ignore = &.{"{a,b}.ts"};
    try t.expectError(error.ExpansionLimit, glob(t.allocator, t.io, tmp.dir, &.{"*.ts"}, ignored));
    const exact: Options = .{ .strict_brace_limits = .{ .max_results = 2 } };
    try expectPaths(tmp.dir, &.{ "{a,b}.ts", "{b,c}.ts", "!{a,c}.ts" }, exact, &.{"b.ts"});
    try expectPaths(tmp.dir, &.{"*.ts"}, .{ .ignore = ignored.ignore, .strict_brace_limits = exact.strict_brace_limits }, &.{"c.ts"});
}

test "paths outlive directory handles and patterns" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "src.zig", .data = "" });
    var pattern = "*.zig".*;
    const dir = try tmp.dir.openDir(t.io, ".", .{});
    var paths = glob(t.allocator, t.io, dir, &.{&pattern}, .{}) catch |err| {
        dir.close(t.io);
        return err;
    };
    defer paths.deinit();
    dir.close(t.io);
    @memset(&pattern, 'x');
    try t.expectEqualStrings("src.zig", paths.items[0]);
}

test "paired dependency ignores prune before opening directories containing links" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(t.io, "apps/node_modules");
    try tmp.dir.symLink(t.io, "..", "apps/node_modules/back", .{});
    try tmp.dir.writeFile(t.io, .{ .sub_path = "apps/app.zig", .data = "" });
    const pattern = &[_]Text{"**/*"};
    try t.expectError(error.SymlinkEncountered, glob(t.allocator, t.io, tmp.dir, pattern, .{}));
    try expectPaths(tmp.dir, pattern, .{ .skip_symlinks = true }, &.{"apps/app.zig"});
    try expectPaths(tmp.dir, pattern, .{
        .ignore = &.{ "**/node_modules/**", "**/bower_components/**" },
    }, &.{"apps/app.zig"});
}

fn scanWithAllocator(a: Allocator, dir: std.Io.Dir) !void {
    var paths = try glob(a, t.io, dir, &.{ "*.zig", "!x.zig" }, .{});
    defer paths.deinit();
    try t.expectEqualDeep(@as([]const Text, &.{ "a.zig", "b.zig" }), paths.items);
}

test "compilation, traversal and copying names unwind on allocation failure" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    for ([_]Text{ "b.zig", "a.zig", "x.zig" }) |name| {
        try tmp.dir.writeFile(t.io, .{ .sub_path = name, .data = "" });
    }
    try t.checkAllAllocationFailures(t.allocator, scanWithAllocator, .{tmp.dir});
}

test "only a common literal leaf can rule out a file before matching" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    for ([_]Text{ "manifest.json", "a.txt", "b.txt", "notes" }) |name| {
        try tmp.dir.writeFile(t.io, .{ .sub_path = name, .data = "" });
    }
    try expectPaths(tmp.dir, &.{ "manifest.json", "**/manifest.json", "!notes" }, .{}, &.{"manifest.json"});
    try expectPaths(tmp.dir, &.{ "manifest.json", "notes", "manifest.json" }, .{}, &.{ "manifest.json", "notes" });
    try expectPaths(tmp.dir, &.{ "manifest.json", "*.txt" }, .{}, &.{ "a.txt", "b.txt", "manifest.json" });
    try expectPaths(tmp.dir, &.{ "{a,b}.txt", "manifest.json" }, .{}, &.{ "a.txt", "b.txt", "manifest.json" });
    try expectPaths(tmp.dir, &.{ "[ab].txt", "manifest.json" }, .{}, &.{ "a.txt", "b.txt", "manifest.json" });
    try t.expectEqualStrings("v1-alpha_x.json", literalLeaf("**/v1-alpha_x.json").?);
    try t.expect(literalLeaf("**/a?.txt") == null);
    try t.expect(literalLeaf("**/a\\.txt") == null);
}

test "a literal filter still rejects invalid path encodings" {
    var rules: Rules = .{};
    defer rules.deinit(t.allocator);
    try rules.parse(t.allocator, &.{"**/package.json"}, false, .{});
    try t.expectError(error.InvalidUtf8, rules.keep(t.allocator, "a/\xff"));
}

test "only short literal and star selectors use the fast path" {
    try t.expect(simpleSelector("apps/*/package.json"));
    try t.expect(simpleSelector("**/node_modules/**"));
    var deep: [129]u8 = undefined;
    for (&deep, 0..) |*ch, i| ch.* = if (i % 2 == 0) 'p' else '/';
    try t.expect(simpleSelector(deep[0..127]));
    try t.expect(!simpleSelector(&deep));
    try t.expect(!simpleSelector("{apps,packages}/package.json"));
    var rules: Rules = .{};
    defer rules.deinit(t.allocator);
    try rules.parse(t.allocator, &.{"**/package.json"}, false, .{});
    try t.expect(rules.simple);
    try rules.parse(t.allocator, &.{"!(skip)/**"}, true, .{});
    try t.expect(!rules.simple);
}
