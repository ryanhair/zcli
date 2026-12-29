const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.addModule("process", .{
        .root_source_file = b.path("src/process.zig"),
        .target = target,
        .optimize = optimize,
    });
    const step = b.step("test", "Run the tests");
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);

    // The integration tests need a real child process.
    const fixture = b.addExecutable(.{ .name = "process-fixture", .root_module = b.createModule(.{
        .root_source_file = b.path("src/fixture.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    const paths = b.addOptions();
    paths.addOptionPath("exe_path", fixture.getEmittedBin());
    const integration = b.createModule(.{
        .root_source_file = b.path("src/integration_test.zig"),
        .target = target,
        .optimize = optimize,
    });
    integration.addOptions("fixture", paths);
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = integration })).step);
}
