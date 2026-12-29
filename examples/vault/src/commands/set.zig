const std = @import("std");
const zcli = @import("zcli");
const secrets = @import("zcli_secrets");
const store = @import("../store.zig");

pub const meta = .{
    .description = "Store a secret under a name (value is read from a hidden prompt)",
    .examples = &.{"set github-token"},
    .args = .{ .name = "Name to store the secret under" },
};

pub const uses = .{secrets};
pub const Args = struct { name: []const u8 };
pub const Options = struct {};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !void {
    const allocator = ctx.allocator;
    var loaded = try store.load(allocator, ctx.io);
    defer loaded.deinit();

    const p = ctx.prompts();

    if (store.contains(loaded.value.names, args.name)) {
        const msg = try std.fmt.allocPrint(allocator, "'{s}' already exists. Overwrite?", .{args.name});
        const overwrite = try p.confirm(.{ .message = msg, .default = false });
        if (!overwrite) {
            try ctx.stdout().writeAll("Cancelled.\n");
            return;
        }
    }

    // Masked input: the value never echoes to the terminal or lands in shell
    // history the way an `--value` flag would.
    const value = try p.password(.{
        .message = "Secret value:",
    });
    defer allocator.free(value);

    if (value.len == 0) {
        return ctx.fail("secret value cannot be empty.", .{});
    }

    // The keychain/Secret Service backend stores only the opaque bytes; the
    // name index (JSON, plaintext) tracks nothing sensitive — just which names
    // exist, so `list`/`get`/`remove` have something to enumerate and complete.
    try ctx.plugin(secrets).set(args.name, value);

    const updated_names = try store.withAdded(allocator, loaded.value.names, args.name);
    try store.save(allocator, ctx.io, .{ .names = updated_names });

    try ctx.stdout().print("Saved secret '{s}'.\n", .{args.name});
}
