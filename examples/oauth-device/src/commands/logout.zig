const std = @import("std");
const zcli = @import("zcli");
const secrets = @import("zcli_secrets");

pub const meta = .{
    .description = "Forget the stored GitHub token",
    .examples = &.{"logout"},
};

pub const uses = .{secrets};
pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
    // `delete` is a no-op (success) if nothing is stored, so `logout` is always
    // safe to run.
    try ctx.plugin(secrets).delete("token");
    try ctx.stdout().print("Removed your stored GitHub token.\n", .{});
}
