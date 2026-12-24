//! `myapp foo` running `myapp-foo` from PATH, as git does. Opt-in per app.

const std = @import("std");
const builtin = @import("builtin");
const Context = @import("Context.zig");

/// The child's exit status, or null when no such program exists.
pub fn run(ctx: *Context, name: []const u8, args: []const []const u8) !?u8 {
    for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return null;
    const program = try std.fmt.allocPrint(ctx.allocator, "{s}-{s}{s}", .{ ctx.app.name, name, if (builtin.os.tag == .windows) ".exe" else "" });
    const path = try find(ctx, program) orelse return null;
    const argv = try std.mem.concat(ctx.allocator, []const u8, &.{ &.{path}, args });
    try ctx.stdout().flush();
    var child = try std.process.spawn(ctx.io, .{ .argv = argv, .environ_map = ctx.environ });
    return switch (try child.wait(ctx.io)) {
        .exited => |status| status,
        .signal => |signal| @truncate(128 + @as(u32, @intCast(@intFromEnum(signal)))),
        else => 1,
    };
}

/// Absolute PATH entries only: a relative one would let the current directory
/// decide what runs.
fn find(ctx: *Context, program: []const u8) !?[]const u8 {
    var dirs = std.mem.splitScalar(u8, ctx.environ.get("PATH") orelse "", std.fs.path.delimiter);
    while (dirs.next()) |dir| {
        if (!std.fs.path.isAbsolute(dir)) continue;
        const path = try std.fs.path.join(ctx.allocator, &.{ dir, program });
        std.Io.Dir.cwd().access(ctx.io, path, .{ .execute = true }) catch continue;
        return path;
    }
    return null;
}
