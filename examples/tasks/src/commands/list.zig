const std = @import("std");
const zcli = @import("zcli");
const store = @import("../store.zig");
const themed = zcli.theme.styled;

pub const meta = .{
    .description = "List all tasks",
    .examples = &.{ "list", "list --status todo", "ls" },
    .options = .{
        .status = .{ .short = 's', .description = "Filter by status" },
        .all = .{ .short = 'a', .description = "Show all tasks including done" },
    },
    .aliases = &.{"ls"},
};

pub const Args = struct {};

pub const Options = struct {
    status: ?store.Status = null,
    all: bool = false,
};

const Listing = struct { project: []const u8, tasks: []const store.Task };

pub fn execute(_: Args, options: Options, ctx: *zcli.Context) !Listing {
    const data = try store.load(ctx);
    var tasks: std.ArrayList(store.Task) = .empty;
    for (data.tasks) |task| {
        const wanted = if (options.status) |status| task.status == status else options.all or task.status != .done;
        if (wanted) try tasks.append(ctx.allocator, task);
    }
    return .{ .project = data.name, .tasks = tasks.items };
}

pub fn render(listing: Listing, ctx: *zcli.Context) !void {
    const w = ctx.stdout();
    if (listing.tasks.len == 0) return w.writeAll("No matching tasks. Run 'tasks add' to create one.\n");
    try w.writeAll("\n  ");
    try themed(listing.project).bold().render(w, &ctx.theme);
    try w.writeAll("\n\n");
    const rows = try ctx.allocator.alloc([]const []const u8, listing.tasks.len);
    for (listing.tasks, rows) |task, *row| row.* = try ctx.allocator.dupe([]const u8, &.{
        try std.fmt.allocPrint(ctx.allocator, "{d}", .{task.id}),
        task.status.label(),
        task.priority.label(),
        task.title,
    });
    try ctx.table().print(&.{
        .{ .header = "ID", .min_width = 2 },
        .{ .header = "Status", .min_width = 6 },
        .{ .header = "Priority", .min_width = 8 },
        .{ .header = "Title", .min_width = 8, .shrink_priority = 1 },
    }, rows);
    try w.writeByte('\n');
}

test "an empty project explains what to do" {
    const result = try zcli.testing.run(@This(), .{ .argv = &.{ "--status", "in-progress" } });
    defer result.deinit();
    try std.testing.expectEqual(0, result.status);
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "tasks add") != null);
}

test "a bad status lists the choices" {
    const result = try zcli.testing.run(@This(), .{ .argv = &.{ "--status", "dne" } });
    defer result.deinit();
    try std.testing.expectEqual(2, result.status);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "Did you mean 'done'?") != null);
}
