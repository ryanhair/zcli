const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    const app = zcli.app(b, .{
        .name = "greeter",
        .description = "A minimal CLI whose tests cover both levels",
    });

    // The integration tests run the installed binary.
    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/integration_test.zig"),
        .target = app.exe.root_module.resolved_target,
        .optimize = app.exe.root_module.optimize,
        .imports = &.{.{ .name = "zcli_testing", .module = b.dependency("zcli", .{
            .target = app.exe.root_module.resolved_target.?,
            .optimize = app.exe.root_module.optimize.?,
        }).module("zcli_testing") }},
    }) });
    const run = b.addRunArtifact(tests);
    run.step.dependOn(b.getInstallStep());
    b.top_level_steps.get("test").?.step.dependOn(&run.step);
}
