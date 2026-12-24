const std = @import("std");
const zcli = @import("zcli");
const secrets = @import("zcli_secrets");
const store = @import("../store.zig");

pub const meta = .{
    .description = "Delete a stored secret",
    .examples = &.{"remove github-token"},
    .args = .{ .name = .{ .description = "Name the secret was stored under", .complete = store.completeName } },
    .options = .{ .yes = .{ .short = 'y', .description = "Delete without asking" } },
    .aliases = &.{"rm"},
};

pub const uses = .{secrets};
pub const Args = struct { name: []const u8 };
pub const Options = struct { yes: bool = false };

pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !void {
    const allocator = ctx.allocator;
    var loaded = try store.load(allocator, ctx.io);
    defer loaded.deinit();

    if (!store.contains(loaded.value.names, args.name)) {
        return ctx.fail("no secret stored under '{s}'.", .{args.name});
    }

    const p = ctx.prompts();
    const msg = try std.fmt.allocPrint(allocator, "Delete secret '{s}'?", .{args.name});
    const confirmed = options.yes or try p.confirm(.{ .message = msg, .default = false });

    if (!confirmed) {
        try ctx.stdout().writeAll("Cancelled.\n");
        return;
    }

    try ctx.plugin(secrets).delete(args.name);

    const updated_names = try store.withRemoved(allocator, loaded.value.names, args.name);
    try store.save(allocator, ctx.io, .{ .names = updated_names });

    try ctx.stdout().print("Deleted secret '{s}'.\n", .{args.name});
}
