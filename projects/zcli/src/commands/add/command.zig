const std = @import("std");
const zcli = @import("zcli");
const project = @import("../../project.zig");

pub const meta = .{
    .description = "Create a command file",
    .examples = &.{ "add command deploy", "add command users create --description 'Create a user'" },
    .args = .{ .path = .{ .description = "Command path, one word per level", .validate = checkPath } },
    .options = .{ .description = .{ .short = 'd', .description = "One-line description for --help" } },
};

pub const Args = struct { path: []const []const u8 };
pub const Options = struct { description: []const u8 = "TODO: describe this command" };

const Created = struct { file: []const u8 };

const template =
    \\const zcli = @import("zcli");
    \\
    \\pub const meta = .{{
    \\    .description = "{f}",
    \\}};
    \\
    \\pub const Args = struct {{}};
    \\pub const Options = struct {{}};
    \\
    \\pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {{
    \\    try ctx.stdout().writeAll("Not written yet\n");
    \\}}
    \\
;

pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !Created {
    if (args.path.len == 0) return ctx.failWith(.{ .code = "usage", .status = 2 }, "name the command, like `zcli add command users create`", .{});
    try project.require(ctx);
    const a = ctx.allocator;
    const cwd = std.Io.Dir.cwd();
    const stem = try std.fmt.allocPrint(a, "src/commands/{s}", .{try std.mem.join(a, "/", args.path)});
    const file = try std.fmt.allocPrint(a, "{s}.zig", .{stem});
    if (cwd.access(ctx.io, stem, .{})) |_|
        return ctx.failWith(.{ .code = "exists" }, "{s}/ is a group; give it its own behavior in {s}/index.zig", .{ stem, stem })
    else |_| {}
    // A command that gains subcommands becomes its directory's index.zig.
    for (1..args.path.len) |n| {
        const parent = try std.fmt.allocPrint(a, "src/commands/{s}", .{try std.mem.join(a, "/", args.path[0..n])});
        const parent_file = try std.fmt.allocPrint(a, "{s}.zig", .{parent});
        if (cwd.access(ctx.io, parent_file, .{})) |_|
            return ctx.failWith(.{ .code = "exists" }, "{s} is a command; move it to {s}/index.zig first", .{ parent_file, parent })
        else |_| {}
    }
    try cwd.createDirPath(ctx.io, std.fs.path.dirname(file).?);
    const text = try std.fmt.allocPrint(a, template, .{std.zig.fmtString(options.description)});
    cwd.writeFile(ctx.io, .{ .sub_path = file, .data = text, .flags = .{ .exclusive = true } }) catch |err| return switch (err) {
        error.PathAlreadyExists => ctx.failWith(.{ .code = "exists" }, "{s} already exists", .{file}),
        else => err,
    };
    return .{ .file = file };
}

pub fn render(created: Created, ctx: *zcli.Context) !void {
    try ctx.stdout().print("Created {s}\n", .{created.file});
}

/// The build's own rule for command file names.
fn checkPath(path: []const []const u8) ?[]const u8 {
    for (path) |name| {
        if (name.len == 0 or !std.ascii.isAlphabetic(name[0])) return "each word must start with a letter";
        for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return "use only letters, digits, '-', and '_'";
        if (std.mem.eql(u8, name, "index")) return "'index' names a group's own command file";
    }
    return null;
}

test checkPath {
    try std.testing.expect(checkPath(&.{ "users", "create" }) == null);
    try std.testing.expect(checkPath(&.{ "users", "../x" }) != null);
    try std.testing.expect(checkPath(&.{"index"}) != null);
}
