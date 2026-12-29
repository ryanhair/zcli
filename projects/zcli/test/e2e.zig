//! Runs the built `zcli` the way a user would, against real folders, `zig`, and
//! `git`.

const std = @import("std");
const options = @import("build_options");
const testing = std.testing;
const io = testing.io;

const Sandbox = struct {
    arena: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,

    fn init() Sandbox {
        return .{ .arena = .init(testing.allocator), .tmp = testing.tmpDir(.{}) };
    }
    fn deinit(self: *Sandbox) void {
        self.tmp.cleanup();
        self.arena.deinit();
    }

    /// Run in `sub_dir`; its stdout, once it has exited with `status`.
    fn run(self: *Sandbox, sub_dir: []const u8, status: u8, argv: []const []const u8) ![]const u8 {
        var dir = try self.tmp.dir.openDir(io, sub_dir, .{});
        defer dir.close(io);
        const result = try std.process.run(self.arena.allocator(), io, .{ .argv = argv, .cwd = .{ .dir = dir } });
        if (result.term != .exited or result.term.exited != status) {
            std.debug.print("{s} {s}: {any}\n{s}{s}\n", .{ argv[0], argv[1], result.term, result.stdout, result.stderr });
            return error.UnexpectedStatus;
        }
        return result.stdout;
    }

    fn read(self: *Sandbox, path: []const u8) ![]const u8 {
        return self.tmp.dir.readFileAlloc(io, path, self.arena.allocator(), .limited(1 << 20));
    }
};

const zcli = options.zcli_exe;
const zig = options.zig_exe;

test "a new app builds, passes its tests, and picks up added commands" {
    var s: Sandbox = .init();
    defer s.deinit();
    _ = try s.run(".", 0, &.{ zcli, "init", "my-app", "--zcli", options.zcli_root });
    _ = try s.run("my-app", 0, &.{ zcli, "add", "command", "users", "create", "-d", "Create a \"user\"" });
    _ = try s.run("my-app", 1, &.{ zcli, "add", "command", "users", "create" }); // never overwrites
    _ = try s.run("my-app", 1, &.{ zcli, "add", "command", "users" }); // already a group
    _ = try s.run("my-app", 1, &.{ zcli, "add", "command", "hello", "again" }); // already a command
    _ = try s.run("my-app", 0, &.{ zig, "build", "test" });
    try testing.expectEqualStrings("Hello, World!!!\n", try s.run("my-app", 0, &.{ zig, "build", "run", "--", "hello", "World", "--loud" }));
    const help = try s.run("my-app", 0, &.{ zig, "build", "run", "--", "users", "--help" });
    try testing.expect(std.mem.indexOf(u8, help, "Create a \"user\"") != null);
    _ = try s.run("my-app", 0, &.{ zig, "fmt", "--check", "." });
}

test "release bumps, commits, tags, and pushes" {
    var s: Sandbox = .init();
    defer s.deinit();
    _ = try s.run(".", 0, &.{ "git", "init", "--quiet", "--bare", "remote.git" });
    _ = try s.run(".", 0, &.{ zcli, "init", "my-app", "--zcli", options.zcli_root });
    for ([_][]const []const u8{
        &.{ "git", "init", "--quiet", "--initial-branch=main" },
        &.{ "git", "config", "user.name", "Test" },
        &.{ "git", "config", "user.email", "test@example.com" },
        &.{ "git", "config", "commit.gpgsign", "false" },
        &.{ "git", "config", "tag.gpgsign", "false" },
        &.{ "git", "remote", "add", "origin", "../remote.git" },
        &.{ "git", "add", "." },
        &.{ "git", "commit", "--quiet", "--message", "Start" },
    }) |argv| _ = try s.run("my-app", 0, argv);

    // The first release publishes the version already in build.zig.zon.
    _ = try s.run("my-app", 0, &.{ zcli, "release", "patch", "--no-tests", "-m", "First" });
    const manifest = try s.read("my-app/build.zig.zon");
    try testing.expect(std.mem.indexOf(u8, manifest, ".version = \"0.1.0\"") != null);

    const plan = try s.run("my-app", 0, &.{ zcli, "release", "minor", "--dry-run" });
    try testing.expect(std.mem.indexOf(u8, plan, "my-app-v0.2.0") != null);
    try testing.expectEqualStrings(manifest, try s.read("my-app/build.zig.zon"));

    _ = try s.run("my-app", 0, &.{ zcli, "release", "minor", "--no-tests", "-m", "Second" });
    try testing.expectEqualStrings("my-app-v0.1.0\nmy-app-v0.2.0\n", try s.run("remote.git", 0, &.{ "git", "tag", "--list" }));
    try testing.expectEqualStrings("Bump version to 0.2.0\n", try s.run("remote.git", 0, &.{ "git", "log", "-1", "--format=%s", "main" }));
    try testing.expectEqualStrings("Second\n", try s.run("remote.git", 0, &.{ "git", "for-each-ref", "--format=%(contents:subject)", "refs/tags/my-app-v0.2.0" }));

    // Published versions are never replaced, and stray edits stop a release.
    _ = try s.run("my-app", 1, &.{ zcli, "release", "0.2.0", "--no-tests", "-m", "Again" });
    try s.tmp.dir.writeFile(io, .{ .sub_path = "my-app/stray", .data = "" });
    _ = try s.run("my-app", 1, &.{ zcli, "release", "patch", "--no-tests", "-m", "Dirty" });
}

test "dev rebuilds when a file changes" {
    var s: Sandbox = .init();
    defer s.deinit();
    _ = try s.run(".", 0, &.{ zcli, "init", "app", "--zcli", options.zcli_root });
    var dir = try s.tmp.dir.openDir(io, "app", .{});
    defer dir.close(io);
    const log = try s.tmp.dir.createFile(io, "dev.log", .{});
    defer log.close(io);
    var child = try std.process.spawn(io, .{
        .argv = &.{ zcli, "dev" },
        .cwd = .{ .dir = dir },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .{ .file = log },
    });
    defer child.kill(io);
    try waitFor(&s, "build succeeded", 1);
    try s.tmp.dir.writeFile(io, .{ .sub_path = "app/src/broken.zig", .data = "test { oops }" });
    try waitFor(&s, "change detected", 1);
}

/// Wait until dev.log contains `text` at least `count` times.
fn waitFor(s: *Sandbox, text: []const u8, count: usize) !void {
    for (0..1200) |_| {
        if (std.mem.count(u8, try s.read("dev.log"), text) >= count) return;
        try io.sleep(.fromMilliseconds(100), .awake);
    }
    std.debug.print("dev never printed \"{s}\":\n{s}\n", .{ text, try s.read("dev.log") });
    return error.TimedOut;
}

test "workflow files are written once, and only inside a project" {
    var s: Sandbox = .init();
    defer s.deinit();
    _ = try s.run(".", 1, &.{ zcli, "gh", "add", "workflow", "ci" });
    _ = try s.run(".", 0, &.{ zcli, "init", "app", "--zcli", options.zcli_root });
    _ = try s.run("app", 0, &.{ zcli, "gh", "add", "workflow", "ci" });
    _ = try s.run("app", 0, &.{ zcli, "gh", "add", "workflow", "release" });
    _ = try s.run("app", 1, &.{ zcli, "gh", "add", "workflow", "ci" });
}
