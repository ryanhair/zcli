const std = @import("std");
const zcli = @import("zcli");

pub const meta = .{
    .description = "Reference for building apps with this version of zcli",
    .examples = &.{ "guide", "guide input" },
    .args = .{ .topic = "Topic to show; omit for the list" },
};

pub const Args = struct { topic: ?Topic = null };
pub const Options = struct {};

const Topic = enum {
    structure,
    input,
    output,
    failures,
    prompts,
    ui,
    storage,
    http,
    secrets,
    plugins,
    release,
    testing,

    fn summary(self: Topic) []const u8 {
        return switch (self) {
            .structure => "files are commands",
            .input => "arguments, options, and where values come from",
            .output => "printing, --json, color, and tables",
            .failures => "error messages and exit codes",
            .prompts => "asking the user questions",
            .ui => "live regions and full-screen apps",
            .storage => "saving files, and where they belong",
            .http => "HTTP requests and running programs",
            .secrets => "storing credentials",
            .plugins => "shared state, global options, and hooks",
            .release => "publishing the app and letting it upgrade itself",
            .testing => "running commands in tests",
        };
    }

    fn text(self: Topic) []const u8 {
        return switch (self) {
            inline else => |topic| @embedFile("../guide/" ++ @tagName(topic) ++ ".md"),
        };
    }
};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !void {
    const w = ctx.stdout();
    if (args.topic) |topic| return w.writeAll(topic.text());
    try w.writeAll("Topics (zcli guide <topic>):\n\n");
    for (std.enums.values(Topic)) |topic| try w.print("  {s: <11}{s}\n", .{ @tagName(topic), topic.summary() });
}

test "every topic is listed and has text" {
    const list = try zcli.testing.run(@This(), .{});
    defer list.deinit();
    for (std.enums.values(Topic)) |topic| {
        try std.testing.expect(std.mem.indexOf(u8, list.stdout, topic.summary()) != null);
        const page = try zcli.testing.run(@This(), .{ .argv = &.{@tagName(topic)} });
        defer page.deinit();
        try std.testing.expect(std.mem.startsWith(u8, page.stdout, "# "));
    }
}
