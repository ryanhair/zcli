const std = @import("std");
const zcli = @import("zcli");

pub const meta = .{
    .description = "Print a greeting",
    .examples = &.{
        "hello",
        "hello Ada",
        "--greet hello Ada", // the external plugin's global flag
    },
    .args = .{ .name = "Who to greet (default: world)" },
};

pub const Args = struct {
    name: ?[]const u8 = null,
};

pub const Options = struct {};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !void {
    try ctx.stdout().print("Hello, {s}!\n", .{args.name orelse "world"});
    try ctx.stdout().flush();
}
