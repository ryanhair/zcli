const std = @import("std");

/// Add a `docs` step that writes one Markdown page per command to `zig-out/docs`.
/// Works from `<app> --schema`, so it needs nothing from zcli itself.
pub fn add(b: *std.Build, exe: *std.Build.Step.Compile) void {
    const dep = b.dependencyFromBuildZig(@This(), .{});
    const schema = b.addRunArtifact(exe);
    schema.addArg("--schema");
    const generate = b.addRunArtifact(dep.artifact("zcli-docs"));
    generate.addFileArg(schema.captureStdOut(.{}));
    const pages = generate.addOutputDirectoryArg("docs");
    const install = b.addInstallDirectory(.{ .source_dir = pages, .install_dir = .prefix, .install_subdir = "docs" });
    b.step("docs", "Write command reference pages").dependOn(&install.step);
}

pub fn build(b: *std.Build) void {
    b.installArtifact(b.addExecutable(.{
        .name = "zcli-docs",
        .root_module = b.createModule(.{ .root_source_file = b.path("src/docs.zig"), .target = b.graph.host }),
    }));
}
