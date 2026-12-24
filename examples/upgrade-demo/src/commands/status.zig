const std = @import("std");
const zcli = @import("zcli");

pub const meta = .{
    .description = "Print the running version",
    .examples = &.{"status"},
};

pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
    try ctx.stdout().print("{s} {s} — run `upgrade-demo upgrade` to self-update\n", .{
        ctx.app.name,
        ctx.app.version,
    });
}
