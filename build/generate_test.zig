const std = @import("std");
const generate = @import("generate.zig");
const testing = std.testing;

const options: generate.Options = .{ .name = "demo", .version = "1.0.0", .description = "a \"quoted\" one", .external_commands = false, .plugins = &.{} };

fn render(files: []const []const u8, problem: *generate.Problem, a: std.mem.Allocator) ![]u8 {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    for (files) |file| {
        if (std.fs.path.dirname(file)) |dir| try tmp.dir.createDirPath(testing.io, dir);
        try tmp.dir.writeFile(testing.io, .{ .sub_path = file, .data = "" });
    }
    return generate.render(a, testing.io, tmp.dir, options, problem);
}

test "commands, groups, helpers, and local plugins" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var problem: generate.Problem = undefined;
    const text = try render(&.{ "commands/add.zig", "commands/_util.zig", "commands/sprint/list.zig", "commands/db/index.zig", "plugins/auth.zig", "store.zig" }, &problem, arena.allocator());
    for ([_][]const u8{
        "zcli.command(\"add\", @import(\"commands/add.zig\"))",
        "zcli.group(\"sprint\")",
        "zcli.command(\"sprint list\", @import(\"commands/sprint/list.zig\"))",
        "zcli.command(\"db\", @import(\"commands/db/index.zig\"))",
        "zcli.plugin(@import(\"plugins/auth.zig\"))",
        "_ = @import(\"store.zig\")",
        "_ = @import(\"commands/_util.zig\")",
        "a \\\"quoted\\\" one",
    }) |want| {
        if (std.mem.indexOf(u8, text, want) == null) {
            std.debug.print("missing: {s}\n{s}\n", .{ want, text });
            return error.TestUnexpectedResult;
        }
    }
    try testing.expect(std.mem.indexOf(u8, text, "zcli.command(\"_util") == null);
}

test "bad layouts name the file" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var problem: generate.Problem = undefined;
    try testing.expectError(error.InvalidProject, render(&.{"commands/2fast.zig"}, &problem, arena.allocator()));
    try testing.expectEqualStrings("commands/2fast.zig", problem.path);
    try testing.expectError(error.InvalidProject, render(&.{ "commands/db.zig", "commands/db/list.zig" }, &problem, arena.allocator()));
    try testing.expectEqualStrings("commands/db.zig", problem.path);
    try testing.expectError(error.InvalidProject, render(&.{"store.zig"}, &problem, arena.allocator()));
}
