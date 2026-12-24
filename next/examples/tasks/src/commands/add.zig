const std = @import("std");
const zcli = @import("zcli");
const store = @import("../store.zig");

pub const meta = .{
    .description = "Add a new task",
    .examples = &.{
        "add \"Fix login bug\"",
        "add \"Deploy v2\" --priority high --points 5",
        "add",
    },
    .args = .{ .title = "Task title (omit for interactive mode)" },
    .options = .{
        .priority = .{ .short = 'p', .description = "Task priority" },
        .points = .{ .description = "Story points" },
    },
};

pub const Args = struct {
    title: ?[]const u8 = null,
};

pub const Options = struct {
    priority: store.Priority = .medium,
    points: ?u32 = null,
};

pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !store.Task {
    var data = try store.load(ctx);
    var task: store.Task = .{
        .id = data.next_id,
        .title = args.title orelse "",
        .priority = options.priority,
        .points = options.points,
    };
    if (args.title == null) {
        const p = ctx.prompts();
        task.title = try p.text(.{ .message = "Task title:" });
        task.priority = @enumFromInt(try p.select(.{ .message = "Priority:", .choices = std.meta.fieldNames(store.Priority) }));
        task.points = @intCast(try p.number(.{ .message = "Story points:", .default = 1, .min = 0, .max = 100 }));
    }

    data.tasks = try std.mem.concat(ctx.allocator, store.Task, &.{ data.tasks, &.{task} });
    data.next_id += 1;
    try store.save(ctx, data);
    return task;
}

pub fn render(task: store.Task, ctx: *zcli.Context) !void {
    try zcli.theme.styled("✔").success().render(ctx.stdout(), &ctx.theme);
    try ctx.stdout().print(" Added task #{d}: {s}\n", .{ task.id, task.title });
}
