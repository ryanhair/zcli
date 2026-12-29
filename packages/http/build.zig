const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.addModule("http", .{
        .root_source_file = b.path("src/http.zig"),
        .target = target,
        .optimize = optimize,
    });
    const step = b.step("test", "Run the tests");
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);

    // Real sockets. ReleaseSafe because a Windows debug build prints a stack
    // trace whenever a loopback connection is refused.
    const loopback = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/loopback_test.zig"),
        .target = target,
        .optimize = .ReleaseSafe,
    }) });
    step.dependOn(&b.addRunArtifact(loopback).step);
}
