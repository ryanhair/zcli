const std = @import("std");

pub fn build(b: *std.Build) void {
    // Exposing a module named "plugin" is all a plugin package has to do.
    _ = b.addModule("plugin", .{
        .root_source_file = b.path("plugin.zig"),
        .target = b.standardTargetOptions(.{}),
        .optimize = b.standardOptimizeOption(.{}),
    });
}
