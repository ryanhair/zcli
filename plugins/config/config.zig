//! Fills options from a JSON file. Commands nest by path:
//!
//!     { "add": { "priority": "high" }, "sprint": { "create": { "days": 14 } } }
//!
//! The file is `--config <path>`, else `.<app>.config.json` in the current
//! directory, else `<app>/config.json` in the user's config directory. A file
//! found in the current directory may come from someone else's repository, so
//! using it prints a note; mark options that must not be set this way with
//! `.no_config = true`.

const std = @import("std");
const zcli = @import("zcli");
const Config = @This();

pub const meta = .{
    .name = "config",
    .options = .{ .config = .{ .description = "Read options from this JSON file", .complete = .file } },
};
pub const Options = struct { config: ?[]const u8 = null };

root: std.json.Value = .null,
/// The file in use, or null.
path: ?[]const u8 = null,
/// Found in the current directory rather than chosen by the user.
discovered: bool = false,
noted: bool = false,

pub fn init(options: Options, ctx: *zcli.Context) !Config {
    if (options.config) |path| {
        const text = read(ctx, path) catch |err| return ctx.failWith(.{ .code = "bad_config" }, "cannot read config file {s}: {s}", .{ path, @errorName(err) });
        return parse(ctx, path, text, false);
    }
    const local = try std.fmt.allocPrint(ctx.allocator, ".{s}.config.json", .{ctx.app.name});
    if (try readOptional(ctx, local)) |text| return parse(ctx, local, text, true);
    const user = try userPath(ctx) orelse return .{};
    if (try readOptional(ctx, user)) |text| return parse(ctx, user, text, false);
    return .{};
}

pub fn resolve(self: *Config, ctx: *zcli.Context, command: *const zcli.Command, field: *const zcli.Field) !?zcli.Resolved {
    var at = self.root;
    for (command.path) |part| at = get(at, part) orelse return null;
    const found = get(at, field.long) orelse get(at, field.name) orelse return null;
    const values: []const []const u8 = switch (found) {
        .null => return null,
        .array => |items| blk: {
            if (field.kind != .list) break :blk &.{"(list)"};
            const out = try ctx.allocator.alloc([]const u8, items.items.len);
            for (items.items, out) |item, *text| text.* = try scalar(ctx, item);
            break :blk out;
        },
        else => try ctx.allocator.dupe([]const u8, &.{try scalar(ctx, found)}),
    };
    if (values.len == 0) return null;
    if (self.discovered and !self.noted and !ctx.json) {
        self.noted = true;
        try ctx.stderr().print("note: using options from {s}\n", .{self.path.?});
    }
    return .{ .values = values, .origin = self.path.? };
}

fn parse(ctx: *zcli.Context, path: []const u8, text: []const u8, discovered: bool) !Config {
    const root = std.json.parseFromSliceLeaky(std.json.Value, ctx.allocator, text, .{}) catch
        return ctx.failWith(.{ .code = "bad_config" }, "config file {s} is not valid JSON", .{path});
    return .{ .root = root, .path = path, .discovered = discovered };
}

fn read(ctx: *zcli.Context, path: []const u8) ![]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.allocator, .limited(1 << 20));
}

fn readOptional(ctx: *zcli.Context, path: []const u8) !?[]const u8 {
    return read(ctx, path) catch |err| switch (err) {
        error.FileNotFound, error.NotDir => null,
        else => return ctx.failWith(.{ .code = "bad_config" }, "cannot read config file {s}: {s}", .{ path, @errorName(err) }),
    };
}

fn userPath(ctx: *zcli.Context) !?[]const u8 {
    const join = std.fs.path.join;
    const a = ctx.allocator;
    if (ctx.environ.get("XDG_CONFIG_HOME") orelse ctx.environ.get("APPDATA")) |dir| {
        if (std.fs.path.isAbsolute(dir)) return try join(a, &.{ dir, ctx.app.name, "config.json" });
    }
    const home = ctx.environ.get("HOME") orelse return null;
    return try join(a, &.{ home, ".config", ctx.app.name, "config.json" });
}

fn get(v: std.json.Value, key: []const u8) ?std.json.Value {
    return if (v == .object) v.object.get(key) else null;
}

fn scalar(ctx: *zcli.Context, v: std.json.Value) ![]const u8 {
    return switch (v) {
        .string, .number_string => |s| s,
        .bool => |b| if (b) "true" else "false",
        .integer => |n| std.fmt.allocPrint(ctx.allocator, "{d}", .{n}),
        .float => |n| std.fmt.allocPrint(ctx.allocator, "{d}", .{n}),
        // Not text any option accepts, so it is reported as an invalid value.
        else => "(object)",
    };
}
