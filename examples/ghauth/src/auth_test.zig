//! The whole login flow, in process, against the in-memory store.

const std = @import("std");
const zcli = @import("zcli");
const secrets = @import("zcli_secrets");
const app = &@import("commands.gen.zig").app;
const testing = std.testing;

fn expectRun(options: zcli.testing.RunOptions, status: u8, want: []const u8) !void {
    const r = try zcli.testing.run(app, options);
    defer r.deinit();
    errdefer std.debug.print("stdout: {s}\nstderr: {s}\n", .{ r.stdout, r.stderr });
    try testing.expectEqual(status, r.status);
    try testing.expect(std.mem.indexOf(u8, if (status == 0) r.stdout else r.stderr, want) != null);
    try testing.expect(std.mem.indexOf(u8, r.stdout, "s3cret") == null and std.mem.indexOf(u8, r.stderr, "s3cret") == null);
}

fn stored() !?[]const u8 {
    return secrets.test_store.get(testing.allocator, testing.io, undefined, "ghauth", "token");
}

test "login stores the token and logout removes it" {
    defer secrets.test_store.clear();
    try expectRun(.{ .argv = &.{"login"} }, 1, "set GITHUB_TOKEN");
    try expectRun(.{ .argv = &.{"login"}, .env = &.{.{ "GITHUB_TOKEN", "s3cret" }} }, 0, "Saved");
    const token = (try stored()).?;
    defer testing.allocator.free(token);
    try testing.expectEqualStrings("s3cret", token);
    try expectRun(.{ .argv = &.{"logout"} }, 0, "Removed");
    try testing.expect(try stored() == null);
    try expectRun(.{ .argv = &.{"logout"} }, 0, "Removed");
    try expectRun(.{ .argv = &.{ "whoami", "--json" } }, 1, "\"code\": \"not_logged_in\"");
}

test "store failures reach the user as sentences" {
    defer secrets.test_store.clear();
    const env = .{.{ "GITHUB_TOKEN", "s3cret" }};
    secrets.test_store.fail_with = error.KeychainFailure;
    try expectRun(.{ .argv = &.{"login"}, .env = &env }, 1, "could not save the credential");
    secrets.test_store.fail_with = error.SecretTooLarge;
    try expectRun(.{ .argv = &.{"login"}, .env = &env }, 1, "too large");
    secrets.test_store.fail_with = error.ServiceUnavailable;
    try expectRun(.{ .argv = &.{"whoami"} }, 1, "no usable secure store");
}
