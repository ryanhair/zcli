//! The shell side of completion calls back into the binary:
//! `myapp __complete <words...>`, the last word being the one under the cursor.
//! Output is `value<TAB>description` lines, or a lone `:file` / `:dir`.

const std = @import("std");
const schema = @import("schema.zig");
const parse = @import("parse.zig");
const Context = @import("Context.zig");

pub const entry = "__complete";

pub fn run(ctx: *Context, words: []const []const u8) !void {
    const partial = if (words.len == 0) "" else words[words.len - 1];
    const before = if (words.len == 0) words else words[0 .. words.len - 1];

    var command = ctx.app.find(&.{}) orelse &parse.root_group;
    var routing = true;
    var literal = false;
    var positionals: usize = 0;
    var pending: ?*const schema.Field = null;
    for (before) |word| {
        if (pending != null) {
            pending = null;
        } else if (!literal and std.mem.eql(u8, word, "--")) {
            literal = true;
        } else if (!literal and parse.isOption(word)) {
            if (std.mem.indexOfScalar(u8, word, '=') == null) pending = valueOption(ctx, command, word);
        } else if (routing and !literal and ctx.app.child(command.path, word) != null) {
            command = ctx.app.child(command.path, word).?;
        } else {
            routing = false;
            positionals += 1;
        }
    }
    ctx.command = command;
    if (pending) |field| return offerValues(ctx, field, partial, "");

    if (!literal and std.mem.startsWith(u8, partial, "-")) {
        if (std.mem.indexOfScalar(u8, partial, '=')) |eq| {
            if (valueOption(ctx, command, partial[0..eq])) |field| return offerValues(ctx, field, partial[eq + 1 ..], partial[0 .. eq + 1]);
            return;
        }
        for (command.options) |f| try offerFlag(ctx, f, partial);
        for (ctx.app.plugins) |p| for (p.options) |f| try offerFlag(ctx, f, partial);
        if (command.has_result) try offer(ctx, "--json", "Print the result as JSON", partial, "");
        if (command.run != null) try offer(ctx, "--explain", "Show where values come from", partial, "");
        return offer(ctx, "--help", "Show help", partial, "");
    }
    if (routing) {
        var it = ctx.app.iterate();
        while (it.next()) |c| {
            if (!c.hidden and schema.isChild(command.path, c.path)) try offer(ctx, c.name(), c.description, partial, "");
        }
    }
    if (command.args.len == 0) return;
    const last = &command.args[command.args.len - 1];
    if (positionals < command.args.len) {
        try offerValues(ctx, &command.args[positionals], partial, "");
    } else if (last.kind == .list) try offerValues(ctx, last, partial, "");
}

fn valueOption(ctx: *Context, command: *const schema.Command, word: []const u8) ?*const schema.Field {
    for (command.options) |*f| if (spells(f, word)) return f;
    for (ctx.app.plugins) |p| for (p.options) |*f| if (spells(f, word)) return f;
    return null;
}

fn spells(f: *const schema.Field, word: []const u8) bool {
    if (f.kind == .flag) return false;
    if (std.mem.startsWith(u8, word, "--")) return std.mem.eql(u8, f.long, word[2..]);
    return f.short != null and word.len == 2 and word[1] == f.short.?;
}

fn offerFlag(ctx: *Context, f: schema.Field, partial: []const u8) !void {
    const no = if (f.kind == .flag and f.default != null) "no-" else "";
    try offer(ctx, try std.fmt.allocPrint(ctx.allocator, "--{s}{s}", .{ no, f.long }), f.description, partial, "");
}

fn offerValues(ctx: *Context, f: *const schema.Field, partial: []const u8, prefix: []const u8) !void {
    for (f.choices) |c| try offer(ctx, c, "", partial, prefix);
    switch (f.complete) {
        .none => {},
        .file => try ctx.stdout().writeAll(":file\n"),
        .dir => try ctx.stdout().writeAll(":dir\n"),
        // A failing hook means no suggestions; an error has nowhere to go.
        .hook => |hook| for (hook(ctx, partial) catch &.{}) |c| try offer(ctx, c.value, c.description, partial, prefix),
    }
}

fn offer(ctx: *Context, text: []const u8, description: []const u8, partial: []const u8, prefix: []const u8) !void {
    if (!std.mem.startsWith(u8, text, partial)) return;
    const w = ctx.stdout();
    try w.print("{s}", .{prefix});
    try oneLine(w, text);
    if (description.len > 0) {
        try w.writeByte('\t');
        try oneLine(w, description);
    }
    try w.writeByte('\n');
}

fn oneLine(w: *std.Io.Writer, text: []const u8) !void {
    for (text) |c| try w.writeByte(if (std.ascii.isControl(c)) ' ' else c);
}
