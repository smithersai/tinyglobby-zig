# tinyglobby-zig

Find regular files under an open POSIX directory. The first target is the
[Smithers workspace package selector](https://github.com/smithersai/smithers/tree/11433a279ac00036d6075d413d601dbd5b0f287b/packages/repo-targets/scripts).
It needs the files-only behavior of tinyglobby 0.2.17 with directory expansion
disabled. The library uses [fdir](https://github.com/smithersai/fdir-zig)
for traversal and [picomatch](https://github.com/smithersai/picomatch-zig)
for matching. It has no JavaScript runtime dependency.

## Run the example

Use Git and Zig 0.17.1 on Linux with the ICU headers and libraries installed.
On Ubuntu, install `libicu-dev`. The first build downloads the pinned
archives in [build.zig.zon](build.zig.zon) and their dependencies.

```sh
git clone https://github.com/smithersai/tinyglobby-zig.git
cd tinyglobby-zig
zig build test
zig build example
```

The [example](examples/main.zig) prints `packages/core/package.json` on
standard error. Its tree also contains a docs package and a manifest under `other/`.
Only the core manifest survives both patterns.

## Select a manifest in a new project

Create an empty sibling directory called `selector` next to `tinyglobby-zig`.
In that directory, run `zig init`. In the generated `build.zig.zon`,
add this entry inside `.dependencies`.

```zig
.tinyglobby = .{ .path = "../tinyglobby-zig" },
```

In `build.zig`, immediately after the statement that creates `exe`, insert
the following two lines.

```zig
const dep = b.dependency("tinyglobby", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("tinyglobby", dep.module("tinyglobby"));
```

Replace `src/main.zig` with the following program.

```zig
const std = @import("std");
const tiny = @import("tinyglobby");

pub fn main(init: std.process.Init) !void {
    const root = try std.Io.Dir.cwd().openDir(init.io, "../tinyglobby-zig/examples/workspace", .{});
    defer root.close(init.io);
    var matches = try tiny.glob(init.gpa, init.io, root, &.{"packages/core/package.json"}, .{});
    defer matches.deinit();
    for (matches.items) |path| std.debug.print("{s}\n", .{path});
}
```

Run `zig build run`. The program writes `packages/core/package.json` to
standard error. Change `core` to `docs` in the pattern and run it again.
Expect `packages/docs/package.json`. Restore the original pattern. Remove
only the disposable `selector` directory when finished.

## Combine results with Glob

In the library checkout, run the independent consumer test.

```sh
(cd test/consumer && zig build test --summary all)
```

Expect one passing test. [This consumer](test/consumer/test.zig) passes
both results to a function accepting `glob.Paths`. A compiler diagnostic
that prints `expected type 'root.Paths', found 'root.Paths'` can mean the
two packages use different fdir modules. Check both package manifests.
[Glob at 6173057](https://github.com/smithersai/glob-zig/commit/6173057bdfd690197dc2cbd0604ce3547b69270d)
and this revision use the same
[fdir at 45d9761](https://github.com/smithersai/fdir-zig/commit/45d9761b9816f882865950e5aebdd11f92c09769).
Use the same target and optimization settings for both. Glob is a test
dependency only. The library keeps its original two dependencies.

## Ownership and exclusions

Pass a borrowed directory handle, allocator and I/O interface. The caller
owns the returned slices and can close the directory immediately after
the call. Call `deinit` once on the result.

```zig
const tiny = @import("tinyglobby");
var paths = try tiny.glob(allocator, io, root, &.{
    "packages/*/package.json",
    "!packages/docs/package.json",
}, .{ .ignore = &.{ "**/node_modules/**", "**/bower_components/**" } });
defer paths.deinit();
for (paths.items) |name| std.debug.print("{s}\n", .{name});
```

## Selection rules

- Results use relative UTF-8 paths with `/` separators. One traversal
  avoids duplicates when inclusions overlap. Results sort by path bytes.
- Use positive patterns to select files. A leading `!` excludes a file
  or an entire subtree regardless of argument order. Escape a literal
  leading bang as `\\!` in a Zig string. A negative extglob such as
  `!(docs)` is a pattern. Use positive patterns in `ignore`.
- Empty and exclusion-only selections return no files without walking.
  Globs skip leading dots by default. Set `.dot = true` or name the
  hidden component explicitly.
- Absolute paths, parent components, NUL bytes and invalid UTF-8 in
  active patterns return `error.InvalidPattern`. Pattern compilation,
  allocation, I/O and traversal errors propagate without partial results.

## Boundaries

The walker never follows symlinks. An encountered link returns
`error.SymlinkEncountered` unless you choose `.skip_symlinks = true`.
The latter omits the link and its target through that path. npm follows
links by default, so compare link-dependent workspaces before switching.

The two dependency ignores shown above together prune those directories
before opening them. Other matches are evaluated after the walk, including
exclusions on ancestor paths. A scan may visit unrelated directories and
encounter their errors. Default limits are 1,000,000 visited entries and
64 MiB of candidate path bytes before selection. Adjust `max_entries` and
`max_path_bytes` for larger trees. Neither budget measures total memory.

Directory expansion, streaming, Windows paths, arbitrary JavaScript
glob syntax and upstream traversal order are outside this interface.
The [picomatch compatibility notes](https://github.com/smithersai/picomatch-zig#compatibility-and-limits)
describe extglob, Unicode and brace expansion limits.

### Reject incomplete brace lists

Set `.strict_brace_limits = .{}` for build inputs that require every
alternative. The limits apply separately to each inclusion, exclusion
and active ignore pattern before traversal. With `a.ts`, `b.ts` and
`c.ts` present, `*.ts` plus `!{a,b}.ts` selects only `c.ts` with
`.strict_brace_limits = .{ .max_results = 2 }`. Reducing that limit
to one returns `error.ExpansionLimit`. A byte overrun has the same
result. Depth and work overruns return `error.DepthLimit` and
`error.WorkLimit`. The default `null` retains bounded partial lists.

## Compatibility tests and upgrades

Run `./test/check.sh` with Bash, Node.js 24, curl, tar and OpenSSL. The
script verifies npm archive digests before loading tinyglobby 0.2.17,
fdir 6.5.0 and picomatch 4.0.7. It compares 132 selections on the same
83 files, including all 13 workspace selectors, both dot modes, overlapping
patterns, exclusions and Unicode names. Native tests also exercise links,
allocation failures, ownership and traversal budgets.

The new matcher uses ASCII for named classes. For example, `[[:alpha:]].ts`
drops `é.ts`. The short pattern `*.*` now skips `a.`. Compare these
names on upgrade even if you leave `strict_brace_limits` unset.
Remove that field before restoring the previous pin.

For reproducible use, pin a tested Git revision and its Zig package hash.
Before upgrading, compare the sorted manifest paths against your previous
build on each supported filesystem. Keep the old pin for rollback.
This library writes no persistent state. If you roll back to the earlier
fdir revision, keep the scanners' result types separate. Pass the borrowed
`items` slices to common code and release each result through its owner.

[MIT license](LICENSE)
