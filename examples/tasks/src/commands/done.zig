const std = @import("std");
const zcli = @import("zcli");
const store = @import("../store.zig");

pub const meta = .{
    .description = "Mark a task as complete",
    .examples = &.{"done 1"},
    .args = .{ .id = .{ .description = "Task ID", .complete = store.completeId } },
};

pub const Args = struct { id: u32 };
pub const Options = struct {};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !store.Task {
    const data = try store.load(ctx);
    const task = try store.require(ctx, data, args.id);
    task.status = .done;
    try store.save(ctx, data);
    return task.*;
}

pub fn render(task: store.Task, ctx: *zcli.Context) !void {
    try zcli.theme.styled("✔").success().render(ctx.stdout(), &ctx.theme);
    try ctx.stdout().print(" Task #{d} marked as done: {s}\n", .{ task.id, task.title });
}
