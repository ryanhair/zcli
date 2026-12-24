//! Text to typed value. The only parsing code instantiated per type.

const std = @import("std");

/// The type a single supplied token converts to: `?T` and `[]const T` unwrap.
pub fn Element(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .optional => |o| Element(o.child),
        .pointer => |p| if (p.size == .slice and p.child != u8) p.child else T,
        else => T,
    };
}

pub fn isList(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .optional => |o| isList(o.child),
        .pointer => |p| p.size == .slice and p.child != u8,
        else => false,
    };
}

pub fn parse(comptime T: type, text: []const u8) !T {
    if (comptime isCustom(T)) return T.parse(text);
    return switch (@typeInfo(T)) {
        .bool => parseBool(text) orelse error.InvalidValue,
        .int => std.fmt.parseInt(T, text, 10),
        .float => std.fmt.parseFloat(T, text),
        .@"enum" => |info| {
            inline for (info.fields) |field| {
                if (std.mem.eql(u8, text, comptime dashed(field.name)) or std.mem.eql(u8, text, field.name))
                    return @field(T, field.name);
            }
            return error.InvalidValue;
        },
        else => text,
    };
}

pub fn parseBool(text: []const u8) ?bool {
    for ([_][]const u8{ "true", "1", "yes", "on" }) |t| if (std.ascii.eqlIgnoreCase(text, t)) return true;
    for ([_][]const u8{ "false", "0", "no", "off" }) |t| if (std.ascii.eqlIgnoreCase(text, t)) return false;
    return null;
}

pub fn isCustom(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct", .@"union", .@"enum" => @hasDecl(T, "parse"),
        else => false,
    };
}

/// Why `T` can't be a field type, or null when it can.
pub fn unsupported(comptime T: type) ?[]const u8 {
    if (isCustom(T)) return null;
    return switch (@typeInfo(T)) {
        .bool, .int, .float, .@"enum" => null,
        .pointer => if (T == []const u8) null else "use []const u8 for text or []const T for a list",
        .@"struct", .@"union" => "custom types need `pub fn parse(text: []const u8) !@This()`",
        else => "supported types: bool, integers, floats, enums, []const u8, and types with a parse function",
    };
}

/// A phrase that follows "expected".
pub fn expected(comptime T: type) []const u8 {
    if (isCustom(T)) return if (@hasDecl(T, "hint")) "a value like " ++ T.hint else "a valid " ++ shortName(T);
    return switch (@typeInfo(T)) {
        .bool => "true or false",
        .int => |i| if (i.bits <= 16)
            std.fmt.comptimePrint("a whole number from {d} to {d}", .{ std.math.minInt(T), std.math.maxInt(T) })
        else if (i.signedness == .unsigned) "a whole number, 0 or greater" else "a whole number",
        .float => "a number",
        .@"enum" => blk: {
            var text: []const u8 = "one of ";
            for (choices(T), 0..) |choice, i| text = text ++ (if (i > 0) ", " else "") ++ choice;
            break :blk text;
        },
        else => "text",
    };
}

pub fn choices(comptime T: type) []const []const u8 {
    if (isCustom(T) or @typeInfo(T) != .@"enum") return &.{};
    var names: []const []const u8 = &.{};
    for (@typeInfo(T).@"enum".fields) |field| names = names ++ .{dashed(field.name)};
    return names;
}

/// `in_progress` is typed as `in-progress` on the command line.
pub fn dashed(comptime name: []const u8) []const u8 {
    var out: [name.len]u8 = undefined;
    for (name, 0..) |c, i| out[i] = if (c == '_') '-' else c;
    const frozen = out;
    return &frozen;
}

/// A field default as the user would type it, or null when showing it would
/// say nothing (false, null, empty).
pub fn renderDefault(comptime T: type, comptime value: T) ?[]const u8 {
    switch (@typeInfo(T)) {
        .optional => |o| return if (value) |v| renderDefault(o.child, v) else null,
        .bool => return if (value) "true" else null,
        .int, .float => return std.fmt.comptimePrint("{d}", .{value}),
        .@"enum" => return dashed(@tagName(value)),
        .pointer => {
            if (T == []const u8) return if (value.len == 0) null else value;
            var text: []const u8 = "";
            for (value, 0..) |item, i| text = text ++ (if (i > 0) "," else "") ++ (renderDefault(@TypeOf(item), item) orelse "");
            return if (text.len == 0) null else text;
        },
        else => return if (@hasDecl(T, "format")) std.fmt.comptimePrint("{f}", .{value}) else null,
    }
}

fn shortName(comptime T: type) []const u8 {
    const full = @typeName(T);
    const dot = std.mem.lastIndexOfScalar(u8, full, '.') orelse return full;
    return full[dot + 1 ..];
}

test parse {
    const Status = enum { todo, in_progress };
    try std.testing.expectEqual(@as(u8, 7), try parse(u8, "7"));
    try std.testing.expectError(error.Overflow, parse(u8, "300"));
    try std.testing.expectEqual(Status.in_progress, try parse(Status, "in-progress"));
    try std.testing.expectEqual(Status.in_progress, try parse(Status, "in_progress"));
    try std.testing.expectEqual(true, try parse(bool, "yes"));
    try std.testing.expectError(error.InvalidValue, parse(bool, "maybe"));
}

test expected {
    try std.testing.expectEqualStrings("a whole number from 0 to 255", comptime expected(u8));
    try std.testing.expectEqualStrings("one of todo, in-progress", comptime expected(enum { todo, in_progress }));
}
