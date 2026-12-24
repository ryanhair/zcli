const std = @import("std");
const zcli = @import("zcli");

pub const meta = .{
    .description = "Create a new app",
    .examples = &.{"init myapp"},
    .args = .{ .name = .{ .description = "App name, also the directory created", .validate = checkName } },
    .options = .{
        .zcli = .{ .description = "Use a local copy of zcli instead of downloading this version", .env = "ZCLI_PATH", .complete = .dir },
    },
};

pub const Args = struct { name: []const u8 };
pub const Options = struct { zcli: ?[]const u8 = null };

const Created = struct { directory: []const u8, files: []const []const u8 };

const gitignore =
    \\.zig-cache/
    \\zig-out/
    \\zig-pkg/
    \\*.gen.zig
    \\
;

const agents_md =
    \\# Working on this app
    \\
    \\Built with zcli. Each file in `src/commands/` is a command, and its path is the
    \\command's path. Nothing else registers it.
    \\
    \\- `zcli guide` lists reference topics that match this version of zcli.
    \\- `zcli add command <path>` creates a command file.
    \\- `zig build test` runs every test under `src/`.
    \\- `zig build run -- --schema` prints the whole command tree as JSON.
    \\
;

const build_zig =
    \\const std = @import("std");
    \\const zcli = @import("zcli");
    \\
    \\pub fn build(b: *std.Build) void {{
    \\    _ = zcli.app(b, .{{ .name = "{s}", .plugins = &.{{.completions}} }});
    \\}}
    \\
;

const build_zon =
    \\.{{
    \\    .name = .{s},
    \\    .version = "0.1.0",
    \\    .fingerprint = 0x{x},
    \\    .minimum_zig_version = "0.16.0",
    \\    .dependencies = .{{{s}}},
    \\    .paths = .{{ "build.zig", "build.zig.zon", "src" }},
    \\}}
    \\
;

const hello_zig =
    \\const std = @import("std");
    \\const zcli = @import("zcli");
    \\
    \\pub const meta = .{
    \\    .description = "Say hello",
    \\    .examples = &.{"hello World --loud"},
    \\    .args = .{ .name = "Who to greet" },
    \\    .options = .{ .loud = .{ .short = 'l', .description = "Shout it" } },
    \\};
    \\
    \\pub const Args = struct { name: []const u8 };
    \\pub const Options = struct { loud: bool = false };
    \\
    \\pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !void {
    \\    try ctx.stdout().print("Hello, {s}{s}\n", .{ args.name, if (options.loud) "!!!" else "." });
    \\}
    \\
    \\test "greets by name" {
    \\    const result = try zcli.testing.run(@This(), .{ .argv = &.{"World"} });
    \\    defer result.deinit();
    \\    try std.testing.expectEqualStrings("Hello, World.\n", result.stdout);
    \\}
    \\
;

pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !Created {
    const a = ctx.allocator;
    const cwd = std.Io.Dir.cwd();
    const local = if (options.zcli) |path| cwd.realPathFileAlloc(ctx.io, path, a) catch
        return ctx.failWith(.{ .code = "no_zcli" }, "no zcli package at {s}", .{path}) else null;
    cwd.createDir(ctx.io, args.name, .default_dir) catch |err| return switch (err) {
        error.PathAlreadyExists => ctx.failWith(.{ .code = "exists" }, "'{s}' already exists", .{args.name}),
        else => err,
    };
    var dir = try cwd.openDir(ctx.io, args.name, .{});
    defer dir.close(ctx.io);
    try dir.createDirPath(ctx.io, "src/commands");

    // Zig wants dependency paths relative to the new directory. Without a
    // local copy, `zig fetch` fills this in below, with the hash.
    const dependency = if (local) |to| blk: {
        const from = try dir.realPathFileAlloc(ctx.io, ".", a);
        const path = try std.fs.path.relative(a, from, null, from, to);
        break :blk try std.fmt.allocPrint(a, " .zcli = .{{ .path = \"{f}\" }} ", .{std.zig.fmtString(path)});
    } else "";
    const ident = try std.mem.replaceOwned(u8, a, args.name, "-", "_");
    // Zig requires the high half to be the name's checksum and the low half to
    // be random.
    var id: [4]u8 = undefined;
    ctx.io.random(&id);
    const fingerprint = @as(u64, std.hash.Crc32.hash(ident)) << 32 | (std.mem.readInt(u32, &id, .little) | 1);
    const files = [_]struct { []const u8, []const u8 }{
        .{ "build.zig", try std.fmt.allocPrint(a, build_zig, .{args.name}) },
        .{ "build.zig.zon", try std.fmt.allocPrint(a, build_zon, .{ ident, fingerprint, dependency }) },
        .{ "src/commands/hello.zig", hello_zig },
        .{ ".gitignore", gitignore },
        .{ "AGENTS.md", agents_md },
    };
    const names = try a.alloc([]const u8, files.len);
    for (files, names) |file, *name| {
        try dir.writeFile(ctx.io, .{ .sub_path = file[0], .data = file[1] });
        name.* = file[0];
    }
    if (local == null) try fetch(ctx, args.name, dir);
    return .{ .directory = args.name, .files = names };
}

/// Pin the zcli release this binary came from.
fn fetch(ctx: *zcli.Context, name: []const u8, dir: std.Io.Dir) !void {
    const url = try std.fmt.allocPrint(ctx.allocator, "https://github.com/ryanhair/zcli/archive/refs/tags/v{s}.tar.gz", .{ctx.app.version});
    var spinner = try ctx.progress().spinner(.{});
    defer spinner.deinit();
    spinner.start(try std.fmt.allocPrint(ctx.allocator, "Downloading zcli {s}", .{ctx.app.version}));
    var runner = ctx.process();
    const result = runner.run(.{ .search_path = "zig" }, .{ .args = &.{ "fetch", "--save=zcli", url }, .cwd = .{ .dir = dir } }) catch |err|
        return ctx.failWith(.{ .code = "fetch_failed" }, "created {s}/ but cannot run zig ({s}); then run this inside it:\n  zig fetch --save=zcli {s}", .{ name, @errorName(err), url });
    if (!result.ok()) return ctx.failWith(.{ .code = "fetch_failed" }, "created {s}/ but could not download zcli:\n{s}\nTry again inside it with:\n  zig fetch --save=zcli {s}", .{ name, result.stderr.trimmed(), url });
}

pub fn render(created: Created, ctx: *zcli.Context) !void {
    const w = ctx.stdout();
    try w.print("Created {s}/\n", .{created.directory});
    for (created.files) |file| try w.print("  {s}\n", .{file});
    try w.print("\nNext:\n  cd {s}\n  zig build run -- hello World\n", .{created.directory});
}

fn checkName(name: []const u8) ?[]const u8 {
    if (name.len > 32) return "must be at most 32 characters";
    if (name.len == 0 or !std.ascii.isAlphabetic(name[0])) return "must start with a letter";
    for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return "use only letters, digits, '-', and '_'";
    return null;
}

test checkName {
    try std.testing.expect(checkName("my-app") == null);
    try std.testing.expect(checkName("../evil") != null);
    try std.testing.expect(checkName("2fast") != null);
}
