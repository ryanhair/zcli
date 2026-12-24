//! One entry point for testing commands: argv in, streams and status out,
//! through the same lifecycle the real binary uses. Terminal behavior — raw
//! keys, cursor movement — needs a PTY test instead.

const std = @import("std");
const schema = @import("schema.zig");
const define = @import("define.zig");
const run_module = @import("run.zig");
const Stdio = @import("Stdio.zig");

pub const RunOptions = struct {
    argv: []const []const u8 = &.{},
    stdin: []const u8 = "",
    /// The complete environment; nothing leaks in from the test process.
    env: []const struct { []const u8, []const u8 } = &.{},
};

pub const Result = struct {
    stdout: []const u8,
    stderr: []const u8,
    status: u8,

    pub fn deinit(self: Result) void {
        std.testing.allocator.free(self.stdout);
        std.testing.allocator.free(self.stderr);
    }
};

/// `target` is a `*const zcli.App`, or a command file's own type (`@This()`),
/// which runs as a one-command app with the plugins it lists in `uses`.
pub fn run(comptime target: anytype, options: RunOptions) !Result {
    const app: *const schema.App = if (@TypeOf(target) == type) &comptime blk: {
        const c = define.command("", target);
        break :blk schema.App{ .name = "app", .commands = &.{c}, .plugins = c.uses };
    } else target;

    const gpa = std.testing.allocator;
    var environ: std.process.Environ.Map = .init(gpa);
    defer environ.deinit();
    for (options.env) |pair| try environ.put(pair[0], pair[1]);

    var stdout: std.Io.Writer.Allocating = .init(gpa);
    defer stdout.deinit();
    var stderr: std.Io.Writer.Allocating = .init(gpa);
    defer stderr.deinit();
    var stdin: std.Io.Reader = .fixed(options.stdin);
    var stdio: Stdio = undefined;
    stdio.initCaptured(&stdout.writer, &stderr.writer, &stdin);

    const status = run_module.invoke(app, .{ .gpa = gpa, .io = std.testing.io, .environ = &environ, .argv = options.argv, .stdio = &stdio });
    const out = try stdout.toOwnedSlice();
    errdefer gpa.free(out);
    return .{ .stdout = out, .stderr = try stderr.toOwnedSlice(), .status = status };
}
