const std = @import("std");
const zcli = @import("zcli");
const store = @import("../store.zig");
const themed = zcli.theme.styled;

pub const meta = .{
    .description = "Import tasks from a JSON file",
    .examples = &.{"import tasks-backup.json"},
    .args = .{ .file = .{ .description = "JSON file to import", .complete = .file } },
};

pub const Args = struct { file: []const u8 };
pub const Options = struct {};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !void {
    const allocator = ctx.allocator;

    // Read import file
    const content = std.Io.Dir.cwd().readFileAlloc(ctx.io, args.file, allocator, .limited(1024 * 1024)) catch {
        return ctx.fail("Could not read file '{s}'", .{args.file});
    };

    const imported = std.json.parseFromSlice(struct { tasks: []store.Task }, allocator, content, .{
        .allocate = .alloc_always,
    }) catch {
        return ctx.fail("Invalid JSON in '{s}'", .{args.file});
    };
    defer imported.deinit();

    // Load existing data
    var data = try store.load(ctx);

    // Import with progress bar
    var bar = try ctx.progress().progressBar(.{
        .total = imported.value.tasks.len,
        .show_eta = true,
    });

    var tasks_list = std.ArrayList(store.Task).empty;
    defer tasks_list.deinit(allocator);
    try tasks_list.appendSlice(allocator, data.tasks);

    for (imported.value.tasks, 0..) |task, i| {
        var new_task = task;
        new_task.id = data.next_id;
        data.next_id += 1;
        try tasks_list.append(allocator, new_task);
        bar.update(i + 1, null);
        ctx.io.sleep(.{ .nanoseconds = 50 * std.time.ns_per_ms }, .awake) catch {}; // Simulate processing
    }
    bar.finish();

    data.tasks = tasks_list.items;
    try store.save(ctx, data);

    try themed("✔").success().render(ctx.stdout(), &ctx.theme);
    try ctx.stdout().print(" Imported {d} tasks from {s}\n", .{ imported.value.tasks.len, args.file });
}
