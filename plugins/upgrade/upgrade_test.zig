//! The upgrade command end to end: a local server stands in for GitHub, and a
//! temporary file for the installed binary.

const std = @import("std");
const builtin = @import("builtin");
const zcli = @import("zcli");
const upgrade = @import("upgrade.zig");
const testing = std.testing;
const Ed25519 = std.crypto.sign.Ed25519;
const io = testing.io;

const signed = testApp(.{ .repo = "me/demo", .verification = .{ .minisign = "RWR0ZXN0a2V5IepKbGPinFIKvvVQexMuxfmVR3auvr57kkIe6mkURtIs" }, .notify = true });
const unsigned = testApp(.{ .repo = "me/demo", .verification = .checksum_only });

fn testApp(comptime settings: upgrade.Settings) zcli.App {
    return .{
        .name = "demo",
        .version = "1.5.0",
        .commands = &.{ zcli.command("hello", Hello), zcli.command("broken", Broken) },
        .plugins = &.{zcli.plugin(upgrade.with(settings))},
    };
}
const Hello = struct {
    pub const Args = struct {};
    pub const Options = struct {};
    pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
        try ctx.stdout().writeAll("hello\n");
    }
};
const Broken = struct {
    pub const Args = struct {};
    pub const Options = struct {};
    pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
        return ctx.fail("broken", .{});
    }
};

const asset = "demo-" ++ @tagName(builtin.cpu.arch) ++ "-" ++ @tagName(builtin.os.tag) ++ if (builtin.os.tag == .windows) ".exe" else "";

/// A program small enough to serve. Any exit status counts as running.
fn newBinary(a: std.mem.Allocator) ![]const u8 {
    if (builtin.os.tag != .windows) return "#!/bin/sh\nexit 3\n";
    const root = try testing.environ.getAlloc(a, "SystemRoot");
    const path = try std.fs.path.join(a, &.{ root, "System32", "hostname.exe" });
    return std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1 << 20));
}
const old_binary = "the old binary";

/// A release server, and a folder holding the "installed" binary.
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    listener: std.Io.net.Server,
    serving: std.Io.Future(void),
    /// What the release holds.
    new_binary: []const u8,
    /// What the server sends.
    binary: []const u8,
    checksums: []const u8,
    signature: ?[]const u8,
    releases: []const u8 =
        \\[{"tag_name":"other-v9.0.0"},{"tag_name":"demo-v1.0.9"},{"tag_name":"demo-v3.0.0-rc1","prerelease":true},
        \\ {"tag_name":"demo-v../../evil"},{"tag_name":"demo-v2.0.0"},{"tag_name":"demo-v1.9.0"}]
    ,
    requests: u32 = 0,

    fn init(self: *Fixture, signed_tag: []const u8) !void {
        self.* = .{ .arena = .init(testing.allocator), .tmp = testing.tmpDir(.{}), .listener = undefined, .serving = undefined, .new_binary = undefined, .binary = undefined, .checksums = undefined, .signature = undefined };
        const a = self.arena.allocator();
        self.new_binary = try newBinary(a);
        self.binary = self.new_binary;
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(self.new_binary, &digest, .{});
        self.checksums = try std.fmt.allocPrint(a, "{s}  {s}\n", .{ &std.fmt.bytesToHex(digest, .lower), asset });
        self.signature = try sign(a, self.checksums, signed_tag);
        try self.tmp.dir.writeFile(io, .{ .sub_path = "demo", .data = old_binary });

        const address = try std.Io.net.IpAddress.parse("127.0.0.1", 0);
        self.listener = try address.listen(io, .{});
        upgrade.test_env.server = try std.fmt.allocPrint(a, "http://127.0.0.1:{d}", .{self.listener.socket.address.getPort()});
        upgrade.test_env.executable = try std.fs.path.join(a, &.{ try self.home(), "demo" });
        self.serving = try io.concurrent(serve, .{self});
    }
    fn deinit(self: *Fixture) void {
        self.serving.cancel(io);
        self.listener.deinit(io);
        upgrade.test_env.server = null;
        upgrade.test_env.executable = null;
        self.tmp.cleanup();
        self.arena.deinit();
    }
    fn home(self: *Fixture) ![]const u8 {
        return self.tmp.dir.realPathFileAlloc(io, ".", self.arena.allocator());
    }

    fn serve(self: *Fixture) void {
        while (true) {
            var stream = self.listener.accept(io) catch return;
            defer stream.close(io);
            self.requests += 1;
            var in: [4096]u8 = undefined;
            var out: [4096]u8 = undefined;
            var reader = stream.reader(io, &in);
            var writer = stream.writer(io, &out);
            var server: std.http.Server = .init(&reader.interface, &writer.interface);
            var request = server.receiveHead() catch continue;
            const path = request.head.target;
            const is = struct {
                fn is(p: []const u8, end: []const u8) bool {
                    return std.mem.endsWith(u8, p, end);
                }
            }.is;
            const body: ?[]const u8 = if (std.mem.startsWith(u8, path, "/repos/me/demo/releases"))
                self.releases
            else if (is(path, "/checksums.txt.minisig")) self.signature else if (is(path, "/checksums.txt")) self.checksums else if (is(path, "/" ++ asset)) self.binary else null;
            request.respond(body orelse "", .{ .status = if (body == null) .not_found else .ok, .keep_alive = false }) catch {};
        }
    }

    fn expect(self: *Fixture, comptime app: *const zcli.App, argv: []const []const u8, status: u8, want: []const u8, installed: []const u8) !void {
        const r = try zcli.testing.run(app, .{ .argv = argv });
        defer r.deinit();
        errdefer std.debug.print("status {d}\nstdout: {s}\nstderr: {s}\n", .{ r.status, r.stdout, r.stderr });
        try testing.expectEqual(status, r.status);
        try testing.expect(std.mem.indexOf(u8, if (status == 0) r.stdout else r.stderr, want) != null);
        try testing.expectEqualStrings(installed, try self.tmp.dir.readFileAlloc(io, "demo", self.arena.allocator(), .limited(1 << 20)));
        // Nothing is left behind, whatever happened.
        var dir = try self.tmp.dir.openDir(io, ".", .{ .iterate = true });
        defer dir.close(io);
        var it = dir.iterate();
        while (try it.next(io)) |entry| try testing.expect(!std.mem.startsWith(u8, entry.name, ".upgrade-") and !std.mem.endsWith(u8, entry.name, ".new"));
    }
};

/// What `minisign -S -t` writes, made with the key pinned above.
fn sign(a: std.mem.Allocator, data: []const u8, tag: []const u8) ![]const u8 {
    const pair = try Ed25519.KeyPair.generateDeterministic(@splat(7));
    var digest: [64]u8 = undefined;
    std.crypto.hash.blake2.Blake2b512.hash(data, &digest, .{});
    const signature = (try pair.sign(&digest, null)).toBytes();
    const comment = try std.fmt.allocPrint(a, "demo {s} signed release", .{tag});
    const global = (try pair.sign(try std.mem.concat(a, u8, &.{ &signature, comment }), null)).toBytes();
    const encoder = std.base64.standard.Encoder;
    var first: [100]u8 = undefined;
    var second: [88]u8 = undefined;
    return std.fmt.allocPrint(a, "untrusted comment: test\n{s}\ntrusted comment: {s}\n{s}\n", .{
        encoder.encode(&first, "EDtestkey!" ++ signature), comment, encoder.encode(&second, &global),
    });
}

test "installs the highest stable release" {
    var f: Fixture = undefined;
    try f.init("demo-v2.0.0");
    defer f.deinit();
    try f.expect(&signed, &.{ "upgrade", "--check" }, 0, "Would upgrade from 1.5.0 to 2.0.0.", old_binary);
    try f.expect(&signed, &.{ "upgrade", "--check", "--json" }, 0, "\"action\": \"upgrade\"", old_binary);
    try f.expect(&signed, &.{"upgrade"}, 0, "Upgraded from 1.5.0 to 2.0.0.", f.new_binary);
}

test "refuses whatever it cannot verify" {
    var f: Fixture = undefined;
    try f.init("demo-v2.0.0");
    defer f.deinit();
    const good = f.signature;
    f.signature = null;
    try f.expect(&signed, &.{ "upgrade", "--json" }, 1, "\"code\": \"unverified\"", old_binary);
    f.signature = good;
    f.binary = "tampered";
    try f.expect(&signed, &.{"upgrade"}, 1, "Checksum mismatch", old_binary);
    try f.expect(&unsigned, &.{"upgrade"}, 1, "Checksum mismatch", old_binary);
    f.binary = f.new_binary;
    f.checksums = try std.mem.concat(f.arena.allocator(), u8, &.{ f.checksums, "\n" });
    try f.expect(&signed, &.{"upgrade"}, 1, "signature verification failed", old_binary);
}

test "a signature for another version is refused" {
    var f: Fixture = undefined;
    try f.init("demo-v1.0.0");
    defer f.deinit();
    try f.expect(&signed, &.{"upgrade"}, 1, "does not match the version", old_binary);
}

test "a release list can never cause a downgrade, but a person can" {
    var f: Fixture = undefined;
    try f.init("demo-v1.0.0");
    defer f.deinit();
    f.releases = "[{\"tag_name\":\"demo-v1.0.0\"}]";
    try f.expect(&signed, &.{ "upgrade", "--force" }, 0, "Already up to date", old_binary);
    try f.expect(&signed, &.{ "upgrade", "../../evil" }, 2, "expected a version such as", old_binary);
    try f.expect(&signed, &.{ "upgrade", "1.0.0" }, 0, "Downgraded from 1.5.0 to 1.0.0.", f.new_binary);
}

test "a binary that cannot run is not installed" {
    var f: Fixture = undefined;
    try f.init("demo-v2.0.0");
    defer f.deinit();
    const a = f.arena.allocator();
    f.binary = "\x7fnot a program";
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(f.binary, &digest, .{});
    f.checksums = try std.fmt.allocPrint(a, "{s}  {s}\n", .{ &std.fmt.bytesToHex(digest, .lower), asset });
    f.signature = try sign(a, f.checksums, "demo-v2.0.0");
    try f.expect(&signed, &.{"upgrade"}, 1, "does not run on this system", old_binary);
}

test "unsigned upgrades always warn" {
    var f: Fixture = undefined;
    try f.init("demo-v2.0.0");
    defer f.deinit();
    const r = try zcli.testing.run(&unsigned, .{ .argv = &.{"upgrade"} });
    defer r.deinit();
    try testing.expectEqual(0, r.status);
    try testing.expect(std.mem.indexOf(u8, r.stderr, "warning: this app's releases are not signed") != null);
}

test "the update notice appears once a day and never changes the outcome" {
    var f: Fixture = undefined;
    try f.init("demo-v2.0.0");
    defer f.deinit();
    const home = try std.fs.path.join(f.arena.allocator(), &.{ try f.home(), "cache" });
    const env = .{ .{ "XDG_CACHE_HOME", home }, .{ "LOCALAPPDATA", home } };
    for ([_][]const u8{ "broken", "hello", "hello" }, [_]bool{ false, true, false }) |name, notice| {
        const r = try zcli.testing.run(&signed, .{ .argv = &.{name}, .env = &env });
        defer r.deinit();
        try testing.expectEqual(notice, std.mem.indexOf(u8, r.stderr, "demo 2.0.0 is available (you have 1.5.0)") != null);
    }
    try testing.expectEqual(1, f.requests);
    // No cache directory, and an unreachable server: silent either way.
    upgrade.test_env.server = "http://127.0.0.1:1";
    for ([_][]const u8{ "", "/nonexistent", try std.fs.path.join(f.arena.allocator(), &.{ home, "fresh" }) }) |dir| {
        const r = try zcli.testing.run(&signed, .{ .argv = &.{"hello"}, .env = &.{.{ "XDG_CACHE_HOME", dir }} });
        defer r.deinit();
        try testing.expectEqual(0, r.status);
        try testing.expectEqualStrings("", r.stderr);
    }
}
