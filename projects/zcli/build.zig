const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    const app = zcli.app(b, .{
        .name = "zcli",
        .description = "Create and work on zcli apps",
        .plugins = &.{.completions},
        .external_commands = true,
    });
    const target = app.exe.root_module.resolved_target.?;
    const optimize = app.exe.root_module.optimize.?;

    // File watching, for `zcli dev`.
    const nightwatch = b.dependency("nightwatch", .{ .target = target, .optimize = optimize }).module("nightwatch");
    app.exe.root_module.addImport("nightwatch", nightwatch);

    const test_step = &b.top_level_steps.get("test").?.step;
    if (target.result.os.tag == .linux) {
        const probe = b.addExecutable(.{ .name = "test-nightwatch-linux-libc", .root_module = b.createModule(.{
            .root_source_file = b.path("test/nightwatch_linux_libc.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "nightwatch", .module = nightwatch }},
        }) });
        test_step.dependOn(&b.addRunArtifact(probe).step);
    }

    const paths = b.addOptions();
    paths.addOption([]const u8, "zcli_exe", b.getInstallPath(.bin, app.exe.out_filename));
    paths.addOption([]const u8, "zig_exe", b.graph.zig_exe);
    paths.addOption([]const u8, "zcli_root", b.path("../..").getPath(b));
    // Both run the installed binary. `budget` measures it, so build it the way
    // releases do: -Doptimize=ReleaseSafe -Dstrip=true.
    inline for (.{
        .{ "e2e", "Create an app with the built zcli, then build and test it" },
        .{ "budget", "Check the built binary's size and startup time" },
    }) |step| {
        const module = b.createModule(.{
            .root_source_file = b.path("test/" ++ step[0] ++ ".zig"),
            .target = target,
            .optimize = optimize,
        });
        module.addOptions("build_options", paths);
        const run = b.addRunArtifact(b.addTest(.{ .root_module = module }));
        run.has_side_effects = true;
        run.step.dependOn(b.getInstallStep());
        b.step(step[0], step[1]).dependOn(&run.step);
    }
}
