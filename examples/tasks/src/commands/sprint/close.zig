const std = @import("std");
const zcli = @import("zcli");
const store = @import("../../store.zig");
const themed = zcli.theme.styled;

pub const meta = .{
    .description = "Close a sprint",
    .examples = &.{"sprint close"},
};

pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
    const allocator = ctx.allocator;
    var data = try store.load(ctx);

    if (data.sprints.len == 0) {
        try ctx.stdout().writeAll("No sprints to close.\n");
        return;
    }

    const p = ctx.prompts();

    const idx = try p.select(.{
        .message = "Close which sprint?",
        .choices = data.sprints,
    });

    const name = data.sprints[idx];

    var remaining = std.ArrayList([]const u8).empty;
    defer remaining.deinit(allocator);
    for (data.sprints, 0..) |s, i| {
        if (i != idx) try remaining.append(allocator, s);
    }
    data.sprints = remaining.items;
    try store.save(ctx, data);

    try themed("✔").success().render(ctx.stdout(), &ctx.theme);
    try ctx.stdout().print(" Closed sprint: {s}\n", .{name});
}
