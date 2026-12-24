const std = @import("std");
const zcli = @import("zcli");
const store = @import("../../store.zig");
const themed = zcli.theme.styled;

pub const meta = .{
    .description = "Create a new sprint",
    .examples = &.{ "sprint create", "sprint create \"Sprint 1\"" },
    .args = .{ .name = "Sprint name (omit for interactive)" },
};

pub const Args = struct {
    name: ?[]const u8 = null,
};
pub const Options = struct {};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !void {
    const allocator = ctx.allocator;
    var data = try store.load(ctx);

    const name = if (args.name) |n| n else blk: {
        const p = ctx.prompts();
        break :blk p.text(.{
            .message = "Sprint name:",
            .default = try std.fmt.allocPrint(allocator, "Sprint {d}", .{data.sprints.len + 1}),
        }) catch |err| switch (err) {
            error.EndOfStream => return ctx.fail("sprint create requires an interactive terminal (stdin closed).", .{}),
            else => return err,
        };
    };

    var sprints = std.ArrayList([]const u8).empty;
    defer sprints.deinit(allocator);
    try sprints.appendSlice(allocator, data.sprints);
    try sprints.append(allocator, name);
    data.sprints = sprints.items;
    try store.save(ctx, data);

    try themed("✔").success().render(ctx.stdout(), &ctx.theme);
    try ctx.stdout().print(" Created sprint: {s}\n", .{name});
}
