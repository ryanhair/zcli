const std = @import("std");
const build_utils = @import("src/build_utils.zig");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // vterm renders terminal output for assertions; http is only for an example.
    const http_dep = b.dependency("http", .{ .target = target, .optimize = optimize });
    const vterm_dep = b.dependency("vterm", .{ .target = target, .optimize = optimize });

    // The subprocess/snapshot testing tier (main.zig), std-only. The root package
    // re-exports this as `zcli_testing`.
    const testing_mod = b.addModule("testing", .{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Expose the PTY-based interactive harness (e2e.zig) as its own module.
    // It pulls in vterm (to render child output for frame assertions) but not
    // zcli/serde, so CLI projects can drive a real TTY in their e2e tests
    // without the rest of the testing tier. The root package re-exports this as
    // `zcli_testing_terminal`.
    const e2e_mod = b.addModule("e2e", .{
        .root_source_file = b.path("src/e2e.zig"),
        .target = target,
        .optimize = optimize,
    });
    e2e_mod.addImport("vterm", vterm_dep.module("vterm"));
    e2e_mod.addImport("zcli_testing", testing_mod);

    const test_step = b.step("test", "Run all tests");

    // Linux consumers may link libc even though neither module needs it, so the
    // same tests also run against that ABI.
    const compile_step = b.step("test-compile", "Compile subprocess and terminal tests without running");
    const libc_compile_step = b.step("test-libc-compile", "Compile libc-linked subprocess and terminal tests without running");
    const libc_step = b.step("test-libc", "Run subprocess and terminal tests with libc");
    for ([_][]const u8{ "src/main.zig", "src/e2e.zig" }) |root| for ([_]bool{ false, true }) |libc| {
        if (libc and target.result.os.tag != .linux and target.result.os.tag != .macos) continue;
        const tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(root),
            .target = target,
            .optimize = optimize,
            .link_libc = if (libc) true else null,
            .imports = &.{
                .{ .name = "vterm", .module = vterm_dep.module("vterm") },
                .{ .name = "zcli_testing", .module = testing_mod },
            },
        }) });
        const run = b.addRunArtifact(tests);
        test_step.dependOn(&run.step);
        (if (libc) libc_compile_step else compile_step).dependOn(&tests.step);
        if (libc) libc_step.dependOn(&run.step);
    };

    // Real-socket tests for the loopback HTTP fixture, in their own binary built
    // ReleaseSafe. Same two reasons as core's http_loopback_test.zig: isolated,
    // the round-trips run once instead of riding into every consumer's build of
    // this tier; and ReleaseSafe turns off `unexpected_error_tracing`, which in
    // Debug dumps a spurious stack trace on Windows when a loopback connect
    // loses a concurrent dial (std 0.16 fails to map STATUS_CONNECTION_REFUSED
    // in netConnectIpWindows). See the file header for the full story.
    const http_fixture_test_mod = b.addModule("test-http-fixture", .{
        .root_source_file = b.path("src/HttpFixture_test.zig"),
        .target = target,
        .optimize = .ReleaseSafe,
    });
    const http_fixture_tests = b.addTest(.{ .root_module = http_fixture_test_mod });
    test_step.dependOn(&b.addRunArtifact(http_fixture_tests).step);

    // ------------------------------------------------------------------------
    // Examples — runnable, commented sample tests, one per tier. `zig build
    // examples` compiles and runs them exactly the way a consumer would, so they
    // double as living documentation that can't silently rot. Each example is
    // its own test root importing only the tier it demonstrates, under the same
    // alias a real project uses (`zcli-testing` / `zcli_testing_terminal`).
    const examples_step = b.step("examples", "Run the example tests (one per tier)");

    // Integration/snapshot tier: `runSubprocess`, `expectSnapshot`. Std-only, so
    // the `zcli-testing` alias here points at the subprocess/snapshot module.
    const snapshot_example_mod = b.createModule(.{
        .root_source_file = b.path("examples/snapshot_example.zig"),
        .target = target,
        .optimize = optimize,
    });
    snapshot_example_mod.addImport("zcli-testing", testing_mod);
    const snapshot_example_tests = b.addTest(.{ .root_module = snapshot_example_mod });
    examples_step.dependOn(&b.addRunArtifact(snapshot_example_tests).step);

    // HTTP fixture: `HttpFixture` driven by a real `http` adapter, which is
    // what makes it an honest sample of the tier's intended use — so this one
    // example imports `http` alongside `zcli-testing`. Built ReleaseSafe for the
    // same Windows reason as the fixture's own tests above.
    const http_fixture_example_mod = b.createModule(.{
        .root_source_file = b.path("examples/http_fixture_example.zig"),
        .target = target,
        .optimize = .ReleaseSafe,
    });
    http_fixture_example_mod.addImport("zcli-testing", testing_mod);
    http_fixture_example_mod.addImport("http", http_dep.module("http"));
    const http_fixture_example_tests = b.addTest(.{ .root_module = http_fixture_example_mod });
    examples_step.dependOn(&b.addRunArtifact(http_fixture_example_tests).step);

    // E2E (PTY) tier: `InteractiveScript` + `runInteractive`. Std-only harness,
    // imported as `zcli_testing_terminal`.
    const e2e_example_mod = b.createModule(.{
        .root_source_file = b.path("examples/e2e_example.zig"),
        .target = target,
        .optimize = optimize,
    });
    e2e_example_mod.addImport("zcli_testing_terminal", e2e_mod);
    const e2e_example_tests = b.addTest(.{ .root_module = e2e_example_mod });
    examples_step.dependOn(&b.addRunArtifact(e2e_example_tests).step);

    // Fold the examples into `zig build test` too, so the samples are verified on
    // every test run and can't drift from the API they document.
    test_step.dependOn(examples_step);
}

// Re-export build utilities for use in other build.zig files
pub const setup = build_utils.setup;
