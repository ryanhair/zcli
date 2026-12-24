const std = @import("std");

/// Exposes the "plugin" module; `zcli.app` gives it the app's zcli import.
pub fn build(b: *std.Build) void {
    _ = b.addModule("plugin", .{
        .root_source_file = b.path("src/config.zig"),
        .target = b.standardTargetOptions(.{}),
        .optimize = b.standardOptimizeOption(.{}),
    });
}
