const std = @import("std");
const zcli = @import("zcli");

pub const meta = .{
    .description = "Sync tasks with remote server",
    .examples = &.{"sync"},
};

pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
    const io = ctx.io;
    var spinner = try ctx.progress().spinner(.{ .style = .dots });
    spinner.start("Connecting to server...");

    io.sleep(.{ .nanoseconds = 500 * std.time.ns_per_ms }, .awake) catch {};
    spinner.setMessage("Uploading changes...");
    io.sleep(.{ .nanoseconds = 400 * std.time.ns_per_ms }, .awake) catch {};
    spinner.setMessage("Downloading updates...");
    io.sleep(.{ .nanoseconds = 600 * std.time.ns_per_ms }, .awake) catch {};

    spinner.succeed("Synced successfully");
}
