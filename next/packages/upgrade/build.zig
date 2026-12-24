const std = @import("std");

/// Exposes the "plugin" module; `zcli.app` gives it the app's zcli import.
///
/// Downloading, verifying, and swapping the binary is the existing, tested
/// code, built in place. All it needs from the framework is the HTTP client;
/// its tests also use Paths.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const http = b.dependency("zcli_http", .{}).module("http");
    const paths = b.dependency("zcli_paths", .{}).module("paths");
    const shim = b.createModule(.{ .root_source_file = b.path("src/http_only.zig") });
    shim.addImport("http", http);
    shim.addImport("paths", paths);

    const plugin = b.addModule("plugin", .{
        .root_source_file = b.path("src/upgrade.zig"),
        .target = target,
        .optimize = optimize,
    });
    plugin.addImport("http", http);
    plugin.addImport("paths", paths);
    plugin.addImport("pipeline", existing(b, "plugins/zcli_github_upgrade/plugin.zig", shim, target, optimize));

    const test_step = b.step("test", "Run the download, verify, and install tests");
    for ([_][]const u8{ "plugin_github_upgrade_test.zig", "plugin_github_upgrade_integration_test.zig" }) |file| {
        // ReleaseSafe, as in packages/core: Windows debug builds are noisy here.
        const module = existing(b, file, shim, target, .ReleaseSafe);
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);
    }
}

fn existing(b: *std.Build, file: []const u8, shim: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = .{ .cwd_relative = b.pathFromRoot(b.fmt("../../../packages/core/src/{s}", .{file})) },
        .target = target,
        .optimize = optimize,
    });
    module.addImport("zcli", shim);
    return module;
}
