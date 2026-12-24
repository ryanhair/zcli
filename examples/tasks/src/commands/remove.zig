const std = @import("std");
const zcli = @import("zcli");
const store = @import("../store.zig");
const themed = zcli.theme.styled;

pub const meta = .{
    .description = "Remove a task",
    .examples = &.{ "remove 1", "rm 3" },
    .args = .{ .id = .{ .description = "Task ID", .complete = store.completeId } },
    .options = .{ .yes = .{ .short = 'y', .description = "Remove without asking" } },
    .aliases = &.{"rm"},
};

pub const Args = struct { id: u32 };
pub const Options = struct { yes: bool = false };

pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !void {
    var data = try store.load(ctx);
    const task = try store.require(ctx, data, args.id);

    if (!options.yes) {
        const message = try std.fmt.allocPrint(ctx.allocator, "Remove task #{d}: {s}?", .{ task.id, task.title });
        if (!try ctx.prompts().confirm(.{ .message = message, .default = false }))
            return ctx.stdout().writeAll("Cancelled.\n");
    }

    var remaining: std.ArrayList(store.Task) = .empty;
    for (data.tasks) |t| {
        if (t.id != args.id) try remaining.append(ctx.allocator, t);
    }
    data.tasks = remaining.items;
    try store.save(ctx, data);

    try themed("✖").err().render(ctx.stdout(), &ctx.theme);
    try ctx.stdout().print(" Removed task #{d}\n", .{args.id});
}
