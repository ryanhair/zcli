const std = @import("std");

/// Per-user config, cache, and data locations, as a package of its own. The source needs only std, so
/// the prototype builds the existing file in place; a real split would move it.
pub fn build(b: *std.Build) void {
    // No target: the module inherits it from whatever imports it.
    _ = b.addModule("paths", .{
        .root_source_file = .{ .cwd_relative = b.pathFromRoot("../../../packages/core/src/Paths.zig") },
    });
}
