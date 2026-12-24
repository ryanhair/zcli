const std = @import("std");
const zcli = @import("zcli");

pub const meta = .{
    .description = "Create a new app",
    .examples = &.{"init myapp --zcli ../zcli/next"},
    .args = .{ .name = .{ .description = "App name, also the directory created", .validate = checkName } },
    .options = .{
        // The prototype is unreleased; a release would pin a URL and hash.
        .zcli = .{ .description = "Path to the zcli package", .env = "ZCLI_PATH", .complete = .dir },
    },
};

pub const Args = struct { name: []const u8 };
pub const Options = struct { zcli: []const u8 };

const Created = struct { directory: []const u8, files: []const []const u8 };

const gitignore =
    \\.zig-cache/
    \\zig-out/
    \\zig-pkg/
    \\*.gen.zig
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
    \\    .dependencies = .{{ .zcli = .{{ .path = "{f}" }} }},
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
    const to = cwd.realPathFileAlloc(ctx.io, options.zcli, a) catch
        return ctx.failWith(.{ .code = "no_zcli" }, "no zcli package at {s}", .{options.zcli});
    cwd.createDir(ctx.io, args.name, .default_dir) catch |err| return switch (err) {
        error.PathAlreadyExists => ctx.failWith(.{ .code = "exists" }, "'{s}' already exists", .{args.name}),
        else => err,
    };
    var dir = try cwd.openDir(ctx.io, args.name, .{});
    defer dir.close(ctx.io);
    try dir.createDirPath(ctx.io, "src/commands");

    // Zig wants dependency paths relative to the new directory.
    const from = try dir.realPathFileAlloc(ctx.io, ".", a);
    const zcli_path = try std.fs.path.relative(a, from, null, from, to);
    const ident = try std.mem.replaceOwned(u8, a, args.name, "-", "_");
    // Zig requires the high half to be the name's checksum and the low half to
    // be random.
    var id: [4]u8 = undefined;
    ctx.io.random(&id);
    const fingerprint = @as(u64, std.hash.Crc32.hash(ident)) << 32 | (std.mem.readInt(u32, &id, .little) | 1);
    const files = [_]struct { []const u8, []const u8 }{
        .{ "build.zig", try std.fmt.allocPrint(a, build_zig, .{args.name}) },
        .{ "build.zig.zon", try std.fmt.allocPrint(a, build_zon, .{ ident, fingerprint, std.zig.fmtString(zcli_path) }) },
        .{ "src/commands/hello.zig", hello_zig },
        .{ ".gitignore", gitignore },
    };
    const names = try a.alloc([]const u8, files.len);
    for (files, names) |file, *name| {
        try dir.writeFile(ctx.io, .{ .sub_path = file[0], .data = file[1] });
        name.* = file[0];
    }
    return .{ .directory = args.name, .files = names };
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
