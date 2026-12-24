//! `@args.txt` in place of arguments: one per line, blank lines and `#`
//! comments skipped, surrounding whitespace trimmed.
//!
//! Apps opt in with `.response_files = true`. `@` starts ordinary values too
//! (`@scope/package`), and where arguments come from someone else this lets
//! them read files. Lines are never expanded again, and nothing after `--` is.

const std = @import("std");
const Context = @import("Context.zig");

const limit = 1 << 20;

pub fn expand(ctx: *Context, argv: []const []const u8) ![]const []const u8 {
    const a = ctx.allocator;
    var out: std.ArrayList([]const u8) = .empty;
    for (argv, 0..) |arg, i| {
        if (std.mem.eql(u8, arg, "--")) {
            try out.appendSlice(a, argv[i..]);
            break;
        }
        if (arg.len < 2 or arg[0] != '@') {
            try out.append(a, arg);
            continue;
        }
        const text = std.Io.Dir.cwd().readFileAlloc(ctx.io, arg[1..], a, .limited(limit)) catch |err| {
            const reason = switch (err) {
                error.StreamTooLong => "it is larger than 1 MiB",
                error.FileNotFound => "no such file",
                else => @errorName(err),
            };
            try ctx.addIssue(.{
                .kind = .invalid,
                .subject = arg,
                .message = try std.fmt.allocPrint(a, "Cannot read arguments from {s}: {s}", .{ arg[1..], reason }),
                .hint = "To pass a value starting with '@', put it after --",
            });
            continue;
        };
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t\r");
            if (line.len > 0 and line[0] != '#') try out.append(a, line);
        }
    }
    return out.items;
}
