const std = @import("std");
const zcli = @import("zcli");

pub const meta = .{
    .description = "Create an account (demonstrates the password and multi_select prompts)",
    .examples = &.{"signup"},
};

pub const Args = struct {};
pub const Options = struct {};

const interests = [_][]const u8{ "Announcements", "Product updates", "Security bulletins", "Community events" };

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
    const allocator = ctx.allocator;
    const stdout = ctx.stdout();
    const p = ctx.prompts();

    const username = try p.text(.{
        .message = "Username:",
    });
    defer allocator.free(username);

    // Masked input: typed characters render as `*` and the value never
    // echoes to the terminal.
    const password = try p.password(.{
        .message = "Password:",
    });
    defer allocator.free(password);

    if (password.len < 8) {
        return ctx.fail("password must be at least 8 characters.", .{});
    }

    // Toggle-selection with space, confirm with enter; returns the chosen
    // indices into `choices`.
    const selected = try p.multiSelect(.{
        .message = "Subscribe to:",
        .choices = &interests,
        .defaults = &.{ true, false, true, false },
    });
    defer allocator.free(selected);

    try stdout.print("Account created for {s}.\n", .{username});
    if (selected.len == 0) {
        try stdout.writeAll("Subscribed to: nothing\n");
    } else {
        try stdout.writeAll("Subscribed to:\n");
        for (selected) |idx| {
            try stdout.print("  - {s}\n", .{interests[idx]});
        }
    }
}
