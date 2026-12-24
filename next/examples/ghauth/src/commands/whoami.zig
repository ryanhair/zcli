const std = @import("std");
const zcli = @import("zcli");
const secrets = @import("zcli_secrets");
const http = @import("http");

pub const meta = .{ .description = "Show the GitHub user the stored token belongs to", .examples = &.{"whoami"} };
pub const uses = .{secrets};
pub const Args = struct {};
pub const Options = struct {};

const User = struct { login: []const u8, name: ?[]const u8 = null };

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !User {
    var token = try ctx.plugin(secrets).get("token") orelse
        return ctx.failWith(.{ .code = "not_logged_in" }, "not logged in; run 'ghauth login' first", .{});
    defer token.deinit();

    // A second copy of the plaintext, so it needs its own wipe.
    const auth = try std.fmt.allocPrint(ctx.allocator, "Bearer {s}", .{token.bytes});
    defer std.crypto.secureZero(u8, auth);
    var client = http.Client.init(ctx.allocator, ctx.io, .{});
    defer client.deinit();
    var response = client.request(.GET, "https://api.github.com/user", .{ .headers = &.{
        .{ .name = "User-Agent", .value = "zcli-ghauth" },
        .{ .name = "Accept", .value = "application/vnd.github+json" },
        .{ .name = "Authorization", .value = auth },
    } }) catch |err| return ctx.failWith(.{ .code = "network" }, "request to GitHub failed: {s}", .{@errorName(err)});
    defer response.deinit();
    switch (response.status) {
        .ok => return (try response.json(User, ctx.allocator)).value,
        .unauthorized => return ctx.failWith(.{ .code = "token_rejected" }, "GitHub rejected your token; run 'ghauth login' with a valid one", .{}),
        else => |status| return ctx.failWith(.{ .code = "github" }, "GitHub returned {d}", .{@intFromEnum(status)}),
    }
}

pub fn render(user: User, ctx: *zcli.Context) !void {
    if (user.name) |name| try ctx.stdout().print("{s} (@{s})\n", .{ name, user.login }) else try ctx.stdout().print("@{s}\n", .{user.login});
}
