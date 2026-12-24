const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.addModule("paths", .{
        .root_source_file = b.path("src/Paths.zig"),
        .target = target,
        .optimize = optimize,
    });
    const step = b.step("test", "Run the tests");
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);
}
