const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    const app = zcli.app(b, .{
        .name = "notes",
        .description = "A tiny note keeper",
    });

    // Several processes appending to the log at once, through a real program.
    const log = b.createModule(.{
        .root_source_file = b.path("src/log.zig"),
        .target = app.exe.root_module.resolved_target,
        .optimize = app.exe.root_module.optimize,
    });
    const appender = b.addExecutable(.{ .name = "log-appender", .root_module = b.createModule(.{
        .root_source_file = b.path("test/log_appender.zig"),
        .target = app.exe.root_module.resolved_target,
        .optimize = app.exe.root_module.optimize,
        .imports = &.{.{ .name = "log", .module = log }},
    }) });
    const options = b.addOptions();
    options.addOptionPath("appender_exe", appender.getEmittedBin());
    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/log_multiprocess_test.zig"),
        .target = app.exe.root_module.resolved_target,
        .optimize = app.exe.root_module.optimize,
        .imports = &.{ .{ .name = "log", .module = log }, .{ .name = "log_test_options", .module = options.createModule() } },
    }) });
    const run = b.addRunArtifact(tests);
    run.has_side_effects = true; // It coordinates processes through real files.
    b.top_level_steps.get("test").?.step.dependOn(&run.step);
}
