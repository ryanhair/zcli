//! Help text, rendered from the command table.

const std = @import("std");
const theme = @import("theme");
const ui = @import("ui");
const schema = @import("schema.zig");
const parse = @import("parse.zig");
const Context = @import("Context.zig");

const Row = struct { term: []const u8, text: []const u8, notes: []const u8 = "" };

pub fn print(ctx: *Context, w: *std.Io.Writer, command: *const schema.Command) !void {
    const a = ctx.allocator;
    const root = command.path.len == 0;
    if (root) {
        try theme.styled(ctx.app.name).command().bold().render(w, &ctx.theme);
        try w.print(" {s}\n", .{ctx.app.version});
    }
    const description = if (root and ctx.app.description.len > 0) ctx.app.description else command.description;
    if (description.len > 0) try w.print("{s}\n", .{description});

    try heading(ctx, w, "Usage");
    const full = try fullName(ctx, command);
    const parent = parse.hasChildren(ctx.app, command);
    if (command.run != null) {
        try w.print("  {s}", .{full});
        for (command.options) |f| if (f.required) try w.print(" --{s} <{s}>", .{ f.long, f.long });
        for (command.args) |f| {
            const dots = if (f.kind == .list) "..." else "";
            if (f.required) try w.print(" <{s}>{s}", .{ f.long, dots }) else try w.print(" [{s}]{s}", .{ f.long, dots });
        }
        for (command.options) |f| if (!f.required) {
            try w.writeAll(" [options]");
            break;
        };
        try w.writeByte('\n');
    }
    if (parent or command.run == null) try w.print("  {s} <command>\n", .{full});

    var rows: std.ArrayList(Row) = .empty;
    var it = ctx.app.iterate();
    while (it.next()) |c| {
        if (c.hidden or !schema.isChild(command.path, c.path)) continue;
        try rows.append(a, .{ .term = c.name(), .text = c.description, .notes = if (c.aliases.len > 0) try std.fmt.allocPrint(a, "[alias: {s}]", .{try std.mem.join(a, ", ", c.aliases)}) else "" });
    }
    std.mem.sort(Row, rows.items, {}, struct {
        fn less(_: void, x: Row, y: Row) bool {
            return std.mem.lessThan(u8, x.term, y.term);
        }
    }.less);
    try section(ctx, w, "Commands", rows.items);

    rows.clearRetainingCapacity();
    for (command.args) |f| try rows.append(a, .{ .term = f.long, .text = f.description, .notes = try notes(a, f, command.options) });
    try section(ctx, w, "Arguments", rows.items);

    rows.clearRetainingCapacity();
    for (command.options) |f| try rows.append(a, try optionRow(a, f, command.options));
    if (command.has_result) try rows.append(a, .{ .term = "    --json", .text = "Print the result as JSON" });
    try section(ctx, w, "Options", rows.items);

    rows.clearRetainingCapacity();
    for (ctx.app.plugins) |p| for (p.options) |f| try rows.append(a, try optionRow(a, f, p.options));
    if (command.run != null) try rows.append(a, .{ .term = "    --explain", .text = "Show each value and where it came from, without running" });
    try rows.append(a, .{ .term = "-h, --help", .text = "Show this help" });
    if (root) {
        try rows.append(a, .{ .term = "-V, --version", .text = "Show the version" });
        try rows.append(a, .{ .term = "    --schema", .text = "Print every command as JSON, for tools" });
    }
    try section(ctx, w, "Global options", rows.items);

    if (command.examples.len > 0) {
        try heading(ctx, w, "Examples");
        for (command.examples) |example| try w.print("  {s} {s}\n", .{ ctx.app.name, example });
    }
    if (parent) try w.print("\nRun '{s} <command> --help' for details.\n", .{full});
}

fn optionRow(a: std.mem.Allocator, f: schema.Field, siblings: []const schema.Field) !Row {
    var term: std.Io.Writer.Allocating = .init(a);
    const w = &term.writer;
    if (f.short) |s| try w.print("-{c}, ", .{s}) else try w.writeAll("    ");
    const on_by_default = f.kind == .flag and f.default != null;
    try w.print("--{s}{s}", .{ if (on_by_default) "no-" else "", f.long });
    if (f.kind != .flag) try w.print(" <{s}>", .{f.long});
    return .{ .term = term.written(), .text = f.description, .notes = try notes(a, f, siblings) };
}

fn notes(a: std.mem.Allocator, f: schema.Field, siblings: []const schema.Field) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    if (f.required) try w.writeAll(" [required]");
    if (f.choices.len > 0) try w.print(" [{s}]", .{try std.mem.join(a, "|", f.choices)});
    if (f.kind == .list) {
        if (f.delimiter) |d| try w.print(" [repeatable, or separate with '{c}']", .{d}) else try w.writeAll(" [repeatable]");
    }
    if (f.default) |d| if (f.kind != .flag) try w.print(" [default: {s}]", .{if (f.secret) "hidden" else d});
    if (f.stdin) try w.writeAll(" ['-' reads stdin]");
    if (f.env) |e| try w.print(" [env: {s}]", .{e});
    for (f.requires) |needed| for (siblings) |s| {
        if (std.mem.eql(u8, s.name, needed)) try w.print(" [needs --{s}]", .{s.long});
    };
    return std.mem.trimStart(u8, out.written(), " ");
}

fn section(ctx: *Context, w: *std.Io.Writer, title: []const u8, rows: []const Row) !void {
    if (rows.len == 0) return;
    try heading(ctx, w, title);
    var column: usize = 0;
    for (rows) |r| if (r.term.len <= 28) {
        column = @max(column, r.term.len);
    };
    const total = if (ctx.stdio.captured) 80 else @min(ui.stdoutWidth() orelse 80, 100);
    const indent = column + 4;
    for (rows) |r| {
        try w.writeAll("  ");
        try theme.styled(r.term).flag().render(w, &ctx.theme);
        if (r.text.len == 0 and r.notes.len == 0) {
            try w.writeByte('\n');
            continue;
        }
        var at = r.term.len + 2;
        if (r.term.len > column) {
            try w.writeByte('\n');
            at = 0;
        }
        try w.splatByteAll(' ', indent - at);
        at = indent;
        var first = true;
        try words(ctx, w, r.text, indent, total, &at, &first, false);
        try words(ctx, w, r.notes, indent, total, &at, &first, true);
        try w.writeByte('\n');
    }
}

/// Word-wrap with a hanging indent.
fn words(ctx: *Context, w: *std.Io.Writer, text: []const u8, indent: usize, total: usize, at: *usize, first: *bool, dim: bool) !void {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    while (it.next()) |word| {
        const width = std.unicode.utf8CountCodepoints(word) catch word.len;
        if (!first.*) {
            if (at.* + 1 + width > total) {
                try w.writeByte('\n');
                try w.splatByteAll(' ', indent);
                at.* = indent;
            } else {
                try w.writeByte(' ');
                at.* += 1;
            }
        }
        first.* = false;
        if (dim) try theme.styled(word).dim().render(w, &ctx.theme) else try w.writeAll(word);
        at.* += width;
    }
}

fn heading(ctx: *Context, w: *std.Io.Writer, title: []const u8) !void {
    try w.writeByte('\n');
    try theme.styled(title).bold().render(w, &ctx.theme);
    try w.writeAll(":\n");
}

fn fullName(ctx: *Context, command: *const schema.Command) ![]const u8 {
    if (command.path.len == 0) return ctx.app.name;
    return std.fmt.allocPrint(ctx.allocator, "{s} {s}", .{ ctx.app.name, try std.mem.join(ctx.allocator, " ", command.path) });
}
