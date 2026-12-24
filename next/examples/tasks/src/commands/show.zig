const zcli = @import("zcli");
const store = @import("../store.zig");
const themed = zcli.theme.styled;

pub const meta = .{
    .description = "Show task details",
    .examples = &.{"show 1"},
    .args = .{ .id = .{ .description = "Task ID", .complete = store.completeId } },
};

pub const Args = struct { id: u32 };
pub const Options = struct {};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !store.Task {
    return (try store.require(ctx, try store.load(ctx), args.id)).*;
}

pub fn render(task: store.Task, ctx: *zcli.Context) !void {
    const w = ctx.stdout();
    try w.print("\n  Task #{d}\n\n  Title:    {s}\n  Status:   ", .{ task.id, task.title });
    try task.status.themed(task.status.label()).render(w, &ctx.theme);
    try w.writeAll("\n  Priority: ");
    try task.priority.themed(task.priority.label()).render(w, &ctx.theme);
    try w.writeByte('\n');
    if (task.points) |points| try w.print("  Points:   {d}\n", .{points});
    if (task.description.len > 0) try w.print("\n  {s}\n", .{task.description});
    try w.writeByte('\n');
}
