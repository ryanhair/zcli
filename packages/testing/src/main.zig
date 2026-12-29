//! `zcli_testing`: run a program and check its output, exit status, and
//! snapshots, and `HttpFixture`, a scripted loopback HTTP server. The terminal
//! harness in `e2e.zig` is its own module, `zcli_testing_terminal`.
//!
//! ```zig
//! const testing = @import("zcli_testing");
//!
//! test "help" {
//!     const result = try testing.runSubprocess(allocator, std.testing.io, "./myapp", &.{"--help"}, .{});
//!     try testing.expectExitCode(result, 0);
//!     try testing.expectContains(result.stdout, "Usage:");
//! }
//! ```

const std = @import("std");

// ============================================================================
// Integration Testing — subprocess-based CLI testing
// ============================================================================

pub const integration = @import("runner.zig");

// ============================================================================
// Assertions — shared assertion helpers for all tiers
// ============================================================================

pub const assertions = @import("assertions.zig");

// ============================================================================
// Snapshot Testing — golden file comparisons
// ============================================================================

const snapshot = @import("snapshot.zig");
pub const expectSnapshot = snapshot.expectSnapshot;
pub const SnapshotOptions = snapshot.SnapshotOptions;
pub const maskDynamicContent = snapshot.maskDynamicContent;
pub const stripAnsi = snapshot.stripAnsi;
pub const expectSnapshotWithData = snapshot.expectSnapshotWithData;

// ============================================================================
// HTTP Fixture — scripted loopback server for adapter/client integration tests
// ============================================================================

pub const HttpFixture = @import("HttpFixture.zig");

// ============================================================================
// Build Utilities
// ============================================================================

pub const build_utils = @import("build_utils.zig");

// ============================================================================
// Convenience re-exports (most commonly used)
// ============================================================================

pub const Result = integration.Result;
pub const Termination = integration.Termination;
pub const RunOptions = integration.RunOptions;
pub const runSubprocess = integration.runSubprocess;

pub const expectExitCode = assertions.expectExitCode;
pub const expectExitCodeNot = assertions.expectExitCodeNot;
pub const expectContains = assertions.expectContains;
pub const expectNotContains = assertions.expectNotContains;
pub const expectEqualStrings = assertions.expectEqualStrings;
pub const expectValidJson = assertions.expectValidJson;
pub const expectStdoutEmpty = assertions.expectStdoutEmpty;
pub const expectStderrEmpty = assertions.expectStderrEmpty;

// Test references to ensure all tests are discovered
test {
    std.testing.refAllDecls(@This());
}
