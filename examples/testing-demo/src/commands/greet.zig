const std = @import("std");
const zcli = @import("zcli");
const greeting = @import("../greeting.zig");

pub const meta = .{
    .description = "Print a greeting",
    .examples = &.{ "greet world", "greet world --loud" },
    .args = .{ .name = "Who to greet" },
    .options = .{
        .loud = .{ .description = "Shout the greeting" },
    },
};

pub const Args = struct { name: []const u8 };
pub const Options = struct { loud: bool = false };

pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !void {
    const text = try greeting.render(ctx.allocator, args.name, options.loud);
    try ctx.stdout().print("{s}\n", .{text});
}

// In process, through the same parsing and lifecycle as the real binary.
test "greets, loudly on request" {
    const plain = try zcli.testing.run(@This(), .{ .argv = &.{"world"} });
    defer plain.deinit();
    try std.testing.expectEqual(0, plain.status);
    try std.testing.expectEqualStrings("Hello, world!\n", plain.stdout);

    const loud = try zcli.testing.run(@This(), .{ .argv = &.{ "world", "--loud" } });
    defer loud.deinit();
    try std.testing.expectEqualStrings("HELLO, WORLD!\n", loud.stdout);
}
