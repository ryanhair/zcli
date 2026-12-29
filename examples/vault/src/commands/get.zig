const std = @import("std");
const zcli = @import("zcli");
const secrets = @import("zcli_secrets");
const store = @import("../store.zig");

pub const meta = .{
    .description = "Print a stored secret's value",
    .examples = &.{"get github-token"},
    .args = .{ .name = .{ .description = "Name the secret was stored under", .complete = store.completeName } },
};

pub const uses = .{secrets};
pub const Args = struct { name: []const u8 };
pub const Options = struct {};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !void {
    // `get` returns a scoped `Secret`: `deinit` wipes the plaintext instead of
    // leaving it legible in the per-command arena's reclaimed pages.
    var value = (try ctx.plugin(secrets).get(args.name)) orelse {
        return ctx.fail("no secret stored under '{s}'. Run `vault set {s}` first.", .{ args.name, args.name });
    };
    defer value.deinit();

    try ctx.stdout().print("{s}\n", .{value.bytes});
}
