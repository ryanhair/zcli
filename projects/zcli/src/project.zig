//! What `zcli` needs to know about the app in the current directory.

const std = @import("std");
const zcli = @import("zcli");

pub const Error = error{CommandFailed} || std.mem.Allocator.Error;

pub fn require(ctx: *zcli.Context) Error!void {
    std.Io.Dir.cwd().access(ctx.io, "src/commands", .{}) catch
        return ctx.failWith(.{ .code = "no_project" }, "no src/commands here; run this in your project's root directory", .{});
}

/// The app's name, from the `zcli.app` call in build.zig. Releases are tagged
/// with it, and the upgrade plugin looks for those tags.
pub fn appName(ctx: *zcli.Context) Error![]const u8 {
    try require(ctx);
    const text = std.Io.Dir.cwd().readFileAllocOptions(ctx.io, "build.zig", ctx.allocator, .limited(1 << 20), .of(u8), 0) catch |err|
        return ctx.fail("cannot read build.zig: {s}", .{@errorName(err)});
    return try findName(ctx.allocator, text) orelse
        ctx.fail("no `.name = \"...\"` in the `zcli.app` call in build.zig", .{});
}

fn findName(a: std.mem.Allocator, source: [:0]const u8) !?[]const u8 {
    var tokens: std.zig.Tokenizer = .init(source);
    // Looking for `zcli . app (`, then `. name = "..."`.
    const call = [_][]const u8{ "zcli", ".", "app", "(" };
    const field = [_][]const u8{ ".", "name", "=" };
    var matched: usize = 0;
    var in_call = false;
    while (true) {
        const token = tokens.next();
        if (token.tag == .eof) return null;
        const text = source[token.loc.start..token.loc.end];
        const wanted: []const []const u8 = if (in_call) &field else &call;
        if (in_call and matched == field.len) {
            if (token.tag == .string_literal) return std.zig.string_literal.parseAlloc(a, text) catch |err| switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                error.InvalidLiteral => null,
            };
            matched = 0;
        }
        matched = if (std.mem.eql(u8, text, wanted[matched])) matched + 1 else @intFromBool(std.mem.eql(u8, text, wanted[0]));
        if (!in_call and matched == call.len) {
            in_call = true;
            matched = 0;
        }
    }
}

test findName {
    const a = std.testing.allocator;
    const name = (try findName(a,
        \\// zcli.app(b, .{ .name = "comment" })
        \\const other = .{ .name = "other" };
        \\const app = zcli.app(b, .{ .description = "x", .name = "my-app" });
    )).?;
    defer a.free(name);
    try std.testing.expectEqualStrings("my-app", name);
    try std.testing.expectEqual(null, try findName(a, "const x = 1;"));
}
