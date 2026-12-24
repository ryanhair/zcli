const std = @import("std");
const zcli = @import("zcli");
const store = @import("../../store.zig");
const themed = zcli.theme.styled;

pub const meta = .{
    .description = "List all sprints",
    .examples = &.{"sprint list"},
};

pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
    const loaded = try store.load(ctx);

    if (loaded.sprints.len == 0) {
        try ctx.stdout().writeAll("No sprints yet. Run 'tasks sprint create' to create one.\n");
        return;
    }

    try ctx.stdout().writeAll("\n  ");
    try themed("Sprints").bold().render(ctx.stdout(), &ctx.theme);
    try ctx.stdout().writeAll("\n\n");
    for (loaded.sprints, 1..) |sprint, i| {
        try ctx.stdout().print("  {d}. {s}\n", .{ i, sprint });
    }
    try ctx.stdout().writeAll("\n");
}
