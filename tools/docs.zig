//! `zcli-docs <schema.json> <out-dir>`: Markdown from `<app> --schema`.

const std = @import("std");

const Field = struct {
    name: []const u8,
    short: ?[]const u8 = null,
    description: []const u8,
    kind: enum { flag, value, list },
    required: bool,
    default: ?[]const u8 = null,
    choices: []const []const u8 = &.{},
    env: ?[]const u8 = null,
};
const Command = struct {
    path: []const []const u8,
    description: []const u8,
    aliases: []const []const u8,
    examples: []const []const u8,
    args: []const Field,
    options: []const Field,
};
const Schema = struct { name: []const u8, description: []const u8, commands: []const Command };

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const argv = try init.minimal.args.toSlice(a);
    const cwd = std.Io.Dir.cwd();
    const text = try cwd.readFileAlloc(init.io, argv[1], a, .limited(64 << 20));
    const schema = try std.json.parseFromSliceLeaky(Schema, a, text, .{ .ignore_unknown_fields = true });
    var out = try cwd.openDir(init.io, argv[2], .{});
    defer out.close(init.io);

    var index: std.Io.Writer.Allocating = .init(a);
    try index.writer.print("# {s}\n\n{s}\n\n", .{ schema.name, schema.description });
    for (schema.commands) |c| {
        if (c.path.len == 0) continue;
        const file = try std.fmt.allocPrint(a, "{s}.md", .{try std.mem.join(a, "-", c.path)});
        const title = try std.fmt.allocPrint(a, "{s} {s}", .{ schema.name, try std.mem.join(a, " ", c.path) });
        try index.writer.print("- [`{s}`]({s}): {s}\n", .{ title, file, c.description });
        try out.writeFile(init.io, .{ .sub_path = file, .data = try page(a, schema.name, title, c) });
    }
    try out.writeFile(init.io, .{ .sub_path = "README.md", .data = index.written() });
}

fn page(a: std.mem.Allocator, app: []const u8, title: []const u8, c: Command) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.print("# {s}\n\n{s}\n", .{ title, c.description });
    if (c.aliases.len > 0) try w.print("\nAlias: `{s}`\n", .{try std.mem.join(a, "`, `", c.aliases)});
    try table(w, "Arguments", c.args, "");
    try table(w, "Options", c.options, "--");
    if (c.examples.len > 0) {
        try w.writeAll("\n## Examples\n\n```\n");
        for (c.examples) |e| try w.print("{s} {s}\n", .{ app, e });
        try w.writeAll("```\n");
    }
    return out.written();
}

fn table(w: *std.Io.Writer, title: []const u8, fields: []const Field, prefix: []const u8) !void {
    if (fields.len == 0) return;
    try w.print("\n## {s}\n\n| Name | Description | Default | Environment |\n|---|---|---|---|\n", .{title});
    for (fields) |f| {
        try w.writeAll("| ");
        if (f.short) |s| try w.print("`-{s}`, ", .{s});
        try w.print("`{s}{s}` | ", .{ prefix, f.name });
        try cell(w, f.description);
        if (f.description.len > 0) try w.writeByte('.');
        if (f.required) try w.writeAll(" **Required.**");
        if (f.kind == .list) try w.writeAll(" Repeatable.");
        for (f.choices, 0..) |choice, i| {
            try w.writeAll(if (i == 0) " One of " else ", ");
            try w.print("`{s}`", .{choice});
        }
        try w.writeAll(" | ");
        try cell(w, f.default orelse "");
        try w.print(" | {s} |\n", .{f.env orelse ""});
    }
}

fn cell(w: *std.Io.Writer, text: []const u8) !void {
    for (text) |c| switch (c) {
        '|' => try w.writeAll("\\|"),
        '\n' => try w.writeByte(' '),
        '<' => try w.writeAll("&lt;"),
        else => try w.writeByte(c),
    };
}
