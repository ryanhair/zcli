//! The greeting text itself, kept apart from the command that prints it. Every
//! file under src/ is a test root, so the tests below run with the rest.

const std = @import("std");

pub fn render(allocator: std.mem.Allocator, name: []const u8, loud: bool) ![]const u8 {
    if (!loud) return std.fmt.allocPrint(allocator, "Hello, {s}!", .{name});
    const shouted = try std.ascii.allocUpperString(allocator, name);
    defer allocator.free(shouted);
    return std.fmt.allocPrint(allocator, "HELLO, {s}!", .{shouted});
}

test "render greets by name" {
    const text = try render(std.testing.allocator, "world", false);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("Hello, world!", text);
}

test "render shouts when loud" {
    const text = try render(std.testing.allocator, "world", true);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("HELLO, WORLD!", text);
}
