const std = @import("std");
const zcli = @import("zcli");
const store = @import("../store.zig");
const themed = zcli.theme.styled;

pub const meta = .{
    .description = "Search tasks by title",
    .examples = &.{"search"},
};

pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
    const allocator = ctx.allocator;
    const data = try store.load(ctx);

    if (data.tasks.len == 0) {
        try ctx.stdout().writeAll("No tasks to search.\n");
        return;
    }

    // Build choices from task titles
    var titles = std.ArrayList([]const u8).empty;
    defer titles.deinit(allocator);
    for (data.tasks) |task| {
        const label = try std.fmt.allocPrint(allocator, "#{d} {s}", .{ task.id, task.title });
        try titles.append(allocator, label);
    }
    defer for (titles.items) |t| allocator.free(t);

    const p = ctx.prompts();

    const idx = try p.select(.{
        .message = "Search tasks:",
        .choices = titles.items,
        .search = true,
    });

    const task = data.tasks[idx];
    const w = ctx.stdout();
    const theme = &ctx.theme;
    var head_buf: [32]u8 = undefined;
    const head = try std.fmt.bufPrint(&head_buf, "Task #{d}", .{task.id});
    try w.writeAll("\n  ");
    try themed(head).bold().render(w, theme);
    try w.print(" — {s}\n  Status: ", .{task.title});
    try task.status.themed(task.status.label()).render(w, theme);
    try w.writeAll("  Priority: ");
    try task.priority.themed(task.priority.label()).render(w, theme);
    try w.writeAll("\n\n");
}
