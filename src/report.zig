//! Everything the framework says about an invocation: problems, failures,
//! `--explain`, and `--schema`.

const std = @import("std");
const builtin = @import("builtin");
const theme = @import("theme");
const schema = @import("schema.zig");
const parse = @import("parse.zig");
const Context = @import("Context.zig");

/// Best effort throughout: a closed stderr must not replace the real failure.
pub fn issues(ctx: *Context) void {
    writeIssues(ctx) catch {};
}

fn writeIssues(ctx: *Context) !void {
    const w = ctx.stderr();
    if (ctx.json) {
        var j: std.json.Stringify = .{ .writer = w, .options = .{ .whitespace = .indent_2 } };
        try j.write(.{ .@"error" = .{ .code = "usage", .message = ctx.issues.items[0].message, .issues = ctx.issues.items } });
        try w.writeByte('\n');
        return;
    }
    for (ctx.issues.items) |issue| {
        try theme.styled(@as([]const u8, "Error:")).err().render(w, &ctx.stderr_theme);
        try w.writeByte(' ');
        try sanitized(w, issue.message);
        try w.writeByte('\n');
        if (issue.hint.len > 0) {
            try w.writeAll("       ");
            try sanitized(w, issue.hint);
            try w.writeByte('\n');
        }
    }
    try w.print("\nRun '{s}", .{ctx.app.name});
    for (ctx.command.path) |part| try w.print(" {s}", .{part});
    try w.writeAll(" --help' for usage.\n");
}

pub fn failure(ctx: *Context, err: anyerror, error_trace: ?*std.builtin.StackTrace) u8 {
    const recorded = ctx.failureFor(err);
    const f: Context.Failure = recorded orelse switch (err) {
        error.EndOfStream, error.NotInteractive => .{ .cause = err, .message = "this command asks questions, but there is no interactive input to read", .code = "not_interactive" },
        error.UserAborted, error.Interrupted => .{ .cause = err, .message = "Cancelled.", .code = "cancelled", .status = 130 },
        error.WriteFailed => .{ .cause = err, .message = "could not write output", .code = "write_failed" },
        else => .{ .cause = err, .message = @errorName(err), .code = "unexpected" },
    };
    if (recorded == null and error_trace != null and builtin.mode == .Debug) trace(ctx, err, error_trace);
    writeFailure(ctx, f) catch {};
    return f.status;
}

/// Unhandled errors show where they came from in debug builds.
pub fn trace(ctx: *Context, err: anyerror, error_trace: ?*std.builtin.StackTrace) void {
    switch (err) {
        error.EndOfStream, error.NotInteractive, error.UserAborted, error.Interrupted, error.WriteFailed => return,
        else => {},
    }
    if (ctx.stdio.captured) return;
    ctx.stdout().flush() catch {};
    if (error_trace) |t| std.debug.dumpErrorReturnTrace(t);
}

fn writeFailure(ctx: *Context, f: Context.Failure) !void {
    const w = ctx.stderr();
    if (ctx.json) {
        var j: std.json.Stringify = .{ .writer = w, .options = .{ .whitespace = .indent_2 } };
        try j.write(.{ .@"error" = .{ .code = f.code, .message = f.message } });
        return w.writeByte('\n');
    }
    if (f.status != 130) {
        try theme.styled(@as([]const u8, "Error:")).err().render(w, &ctx.stderr_theme);
        try w.writeByte(' ');
    }
    try sanitized(w, f.message);
    try w.writeByte('\n');
}

/// Drop control bytes: messages quote argv, which may carry escape sequences.
pub fn sanitized(w: *std.Io.Writer, text: []const u8) !void {
    for (text) |c| {
        if (c == '\n' or c == '\t' or !std.ascii.isControl(c)) try w.writeByte(c) else try w.writeByte('?');
    }
}

/// What the command would run with, and why.
pub fn explain(ctx: *Context, parsed: *const parse.Parsed) !void {
    const w = ctx.stdout();
    const a = ctx.allocator;
    const Row = struct { name: []const u8, value: []const u8, source: []const u8 };
    var rows: std.ArrayList(Row) = .empty;
    const groups = [_]struct { []const schema.Field, []const schema.Slot, []const u8 }{
        .{ parsed.command.args, parsed.args, "" },
        .{ parsed.command.options, parsed.options, "--" },
    };
    for (groups) |g| for (g[0], g[1]) |f, slot| {
        const shown = if (slot.values.len == 0)
            f.default orelse if (f.required) "(missing)" else if (f.kind == .flag) "false" else "(none)"
        else if (f.secret) "(hidden)" else if (f.kind != .list) slot.values[slot.values.len - 1] else try std.mem.join(a, ", ", slot.values);
        try rows.append(a, .{
            .name = try std.fmt.allocPrint(a, "{s}{s}", .{ g[2], f.long }),
            .value = shown,
            .source = switch (slot.source) {
                .argument => "command line",
                .stdin, .env, .config => slot.origin,
                .default, .unset => if (f.required) "required" else "default",
            },
        });
    };
    if (ctx.json) {
        var j: std.json.Stringify = .{ .writer = w, .options = .{ .whitespace = .indent_2 } };
        try j.write(.{ .command = parsed.command.path, .values = rows.items });
        return w.writeByte('\n');
    }
    if (rows.items.len == 0) return w.writeAll("This command takes no arguments or options.\n");
    var name_width: usize = 0;
    var value_width: usize = 0;
    for (rows.items) |r| {
        name_width = @max(name_width, r.name.len);
        value_width = @max(value_width, @min(r.value.len, 40));
    }
    for (rows.items) |r| {
        try w.writeAll(r.name);
        try w.splatByteAll(' ', name_width - r.name.len + 2);
        try sanitized(w, r.value);
        try w.splatByteAll(' ', value_width -| r.value.len + 2);
        try theme.styled(r.source).dim().render(w, &ctx.theme);
        try w.writeByte('\n');
    }
}

/// The command table as JSON, for docs generators, agents, and other tools.
pub fn schemaJson(app: *const schema.App, w: *std.Io.Writer) !void {
    var j: std.json.Stringify = .{ .writer = w, .options = .{ .whitespace = .indent_2 } };
    try j.beginObject();
    try member(&j, "schema_version", 1);
    try member(&j, "name", app.name);
    try member(&j, "version", app.version);
    try member(&j, "description", app.description);
    try j.objectField("global_options");
    try j.beginArray();
    for (app.plugins) |p| for (p.options) |f| try fieldJson(&j, f);
    try j.endArray();
    try j.objectField("commands");
    try j.beginArray();
    var it = app.iterate();
    while (it.next()) |c| {
        if (c.hidden) continue;
        try j.beginObject();
        try member(&j, "path", c.path);
        try member(&j, "description", c.description);
        try member(&j, "aliases", c.aliases);
        try member(&j, "examples", c.examples);
        try member(&j, "runnable", c.run != null);
        try member(&j, "json", c.has_result);
        for ([_]struct { []const u8, []const schema.Field }{ .{ "args", c.args }, .{ "options", c.options } }) |g| {
            try j.objectField(g[0]);
            try j.beginArray();
            for (g[1]) |f| try fieldJson(&j, f);
            try j.endArray();
        }
        try member(&j, "exclusive", c.exclusive);
        try j.endObject();
    }
    try j.endArray();
    try j.endObject();
    try w.writeByte('\n');
}

fn fieldJson(j: *std.json.Stringify, f: schema.Field) !void {
    try j.beginObject();
    try member(j, "name", f.long);
    if (f.short) |s| try member(j, "short", @as([]const u8, &.{s}));
    try member(j, "description", f.description);
    try member(j, "kind", f.kind);
    try member(j, "required", f.required);
    try member(j, "expected", f.expected);
    if (f.default) |d| try member(j, "default", if (f.secret) "(hidden)" else d);
    if (f.choices.len > 0) try member(j, "choices", f.choices);
    if (f.env) |e| try member(j, "env", e);
    if (f.delimiter) |d| try member(j, "delimiter", @as([]const u8, &.{d}));
    if (f.stdin) try member(j, "stdin", true);
    if (f.requires.len > 0) try member(j, "requires", f.requires);
    try j.endObject();
}

fn member(j: *std.json.Stringify, name: []const u8, v: anytype) !void {
    try j.objectField(name);
    try j.write(v);
}
