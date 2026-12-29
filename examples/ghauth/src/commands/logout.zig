const zcli = @import("zcli");
const secrets = @import("zcli_secrets");

pub const meta = .{ .description = "Forget the stored GitHub token", .examples = &.{"logout"} };
pub const uses = .{secrets};
pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
    try ctx.plugin(secrets).delete("token");
    try ctx.stdout().writeAll("Removed your stored GitHub token.\n");
}
