const std = @import("std");

/// Exposes the "plugin" module; `zcli.app` gives it the app's zcli import.
///
/// The platform backends are the existing files, unmodified and built in
/// place. All they need from the framework is the process runner, so they get a
/// one-line stand-in for it rather than the framework itself.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const plugin = b.addModule("plugin", .{
        .root_source_file = b.path("src/secrets.zig"),
        .target = target,
        .optimize = optimize,
    });
    plugin.addImport("secret", existing(b, "Secret.zig", target, optimize));

    const test_step = b.step("test", "Run the backend tests that touch no real store");
    const native = switch (target.result.os.tag) {
        .macos => "keychain_macos.zig",
        .windows => "credential_manager_windows.zig",
        .linux => "linux.zig",
        else => return, // secrets.zig explains this with a compile error.
    };
    const backend = existing(b, native, target, optimize);
    // Linking is a property of the module, so apps inherit it by importing.
    switch (target.result.os.tag) {
        .macos => {
            backend.linkFramework("Security", .{});
            backend.linkFramework("CoreFoundation", .{});
        },
        .windows => backend.linkSystemLibrary("advapi32", .{}),
        else => {},
    }
    plugin.addImport("backend", backend);

    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = backend })).step);
    if (target.result.os.tag != .linux) {
        // The Linux dispatcher is portable code; test it on every host.
        const linux = existing(b, "linux.zig", target, optimize);
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = linux })).step);
    }
}

fn existing(b: *std.Build, file: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = .{ .cwd_relative = b.pathFromRoot(b.fmt("../../../packages/core/src/plugins/zcli_secrets/{s}", .{file})) },
        .target = target,
        .optimize = optimize,
    });
    const shim = b.createModule(.{ .root_source_file = b.path("src/process_only.zig") });
    shim.addImport("process", b.dependency("zcli_process", .{}).module("process"));
    module.addImport("zcli", shim);
    return module;
}
