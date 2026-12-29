const std = @import("std");
const zcli = @import("zcli");
const project = @import("../project.zig");

pub const meta = .{
    .description = "Tag a new version of this app and push it",
    .examples = &.{ "release patch", "release 1.5.0", "release minor --dry-run", "release patch --no-push" },
    .args = .{ .version = "major, minor, patch, or an exact version" },
    .options = .{
        .dry_run = "Check everything and show the plan without changing anything",
        .tests = "Skip `zig build test`",
        .checks = "Skip the clean working tree and branch checks",
        .push = "Keep the commit and tag on this machine",
        .sign = "Sign the tag with GPG",
        .message = .{ .short = 'm', .description = "Release notes; without this an editor opens" },
        .branch = "Branch to release from",
    },
};

pub const Args = struct { version: Target };
pub const Options = struct {
    dry_run: bool = false,
    tests: bool = true,
    checks: bool = true,
    push: bool = true,
    sign: bool = false,
    message: ?[]const u8 = null,
    branch: []const u8 = "main",
};

const Target = union(enum) {
    major,
    minor,
    patch,
    exact: std.SemanticVersion,

    pub const hint = "patch or 1.2.0";

    pub fn parse(text: []const u8) !Target {
        if (std.mem.eql(u8, text, "major")) return .major;
        if (std.mem.eql(u8, text, "minor")) return .minor;
        if (std.mem.eql(u8, text, "patch")) return .patch;
        return .{ .exact = try .parse(if (std.mem.startsWith(u8, text, "v")) text[1..] else text) };
    }

    fn from(self: Target, v: std.SemanticVersion) std.SemanticVersion {
        return switch (self) {
            .major => .{ .major = v.major + 1, .minor = 0, .patch = 0 },
            .minor => .{ .major = v.major, .minor = v.minor + 1, .patch = 0 },
            .patch => .{ .major = v.major, .minor = v.minor, .patch = v.patch + 1 },
            .exact => |exact| exact,
        };
    }
};

const Released = struct { tag: []const u8, pushed: bool, dry_run: bool };

pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !Released {
    const a = ctx.allocator;
    const status = ctx.stderr();
    const app = try project.appName(ctx);
    const manifest = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "build.zig.zon", a, .limited(1 << 20));

    const previous = try latest(ctx, app);
    const version = if (previous) |tag|
        args.version.from(try std.SemanticVersion.parse(tag[app.len + 2 ..]))
    else switch (args.version) {
        // The first release publishes the version the project already declares.
        .exact => |exact| exact,
        else => try manifestVersion(ctx, manifest),
    };
    const tag = try std.fmt.allocPrint(a, "{s}-v{f}", .{ app, version });
    try status.print("{s} (previous: {s})\n", .{ tag, previous orelse "none" });

    if (options.checks) {
        if ((try git(ctx, &.{ "status", "--porcelain" })).len > 0)
            return ctx.failWith(.{ .code = "dirty" }, "the working tree has uncommitted changes", .{});
        const branch = try git(ctx, &.{ "rev-parse", "--abbrev-ref", "HEAD" });
        if (!std.mem.eql(u8, branch, options.branch))
            return ctx.failWith(.{ .code = "wrong_branch" }, "on branch '{s}', not '{s}'", .{ branch, options.branch });
    }
    if (options.dry_run) return .{ .tag = tag, .pushed = false, .dry_run = true };
    if (options.tests) {
        try status.writeAll("Running tests\n");
        try status.flush();
        _ = try command(ctx, "zig", &.{ "build", "test" });
    }

    const notes = options.message orelse try editNotes(ctx, tag, previous);
    if (options.message == null and !try ctx.prompts().confirm(.{
        .message = try std.fmt.allocPrint(a, "Release {s}?", .{tag}),
        .default = true,
    })) return ctx.fail("not released", .{});

    // Safe to repeat after a failed push: the commit and tag may already exist.
    try writeManifest(ctx, try withVersion(a, manifest, version));
    if ((try git(ctx, &.{ "status", "--porcelain", "--", "build.zig.zon" })).len > 0)
        _ = try git(ctx, &.{ "commit", "-m", try std.fmt.allocPrint(a, "Bump version to {f}", .{version}), "--", "build.zig.zon" });
    if ((try git(ctx, &.{ "tag", "--list", tag })).len > 0) {
        if (options.push and (try git(ctx, &.{ "ls-remote", "--tags", "origin", tag })).len > 0)
            return ctx.failWith(.{ .code = "exists" }, "{s} is already published", .{tag});
        _ = try git(ctx, &.{ "tag", "--delete", tag });
    }
    _ = try git(ctx, &.{ "tag", if (options.sign) "--sign" else "--annotate", tag, "--message", notes });
    // Both refs or neither, so a failed push can simply be run again.
    if (options.push) _ = try git(ctx, &.{ "push", "--atomic", "origin", options.branch, tag });
    return .{ .tag = tag, .pushed = options.push, .dry_run = false };
}

pub fn render(released: Released, ctx: *zcli.Context) !void {
    const w = ctx.stdout();
    if (released.dry_run) return w.print("Would release {s}; nothing was changed\n", .{released.tag});
    try w.print("Released {s}\n", .{released.tag});
    if (!released.pushed) try w.print("Push it with:\n  git push --atomic origin HEAD {s}\n", .{released.tag});
}

/// The newest `<app>-v<version>` tag reachable from here.
fn latest(ctx: *zcli.Context, app: []const u8) !?[]const u8 {
    const pattern = try std.fmt.allocPrint(ctx.allocator, "{s}-v[0-9]*", .{app});
    const tags = try git(ctx, &.{ "tag", "--list", pattern, "--merged", "HEAD" });
    return newest(app, tags);
}

fn newest(app: []const u8, tags: []const u8) ?[]const u8 {
    var best: ?struct { []const u8, std.SemanticVersion } = null;
    var lines = std.mem.tokenizeAny(u8, tags, "\r\n");
    while (lines.next()) |tag| {
        if (tag.len < app.len + 2) continue;
        const version = std.SemanticVersion.parse(tag[app.len + 2 ..]) catch continue;
        if (best == null or version.order(best.?[1]) == .gt) best = .{ tag, version };
    }
    return if (best) |b| b[0] else null;
}

fn editNotes(ctx: *zcli.Context, tag: []const u8, previous: ?[]const u8) ![]const u8 {
    const a = ctx.allocator;
    const p = ctx.prompts();
    if (!p.isInteractive()) return ctx.failWith(.{ .code = "no_notes" }, "no terminal to write release notes in; pass --message", .{});
    const changes = if (previous) |from|
        try git(ctx, &.{ "log", try std.fmt.allocPrint(a, "{s}..HEAD", .{from}), "--pretty=format:- %s" })
    else
        "- Initial release";
    try ctx.stdout().flush();
    return switch (try p.edit(.{ .io = ctx.io, .environ = ctx.environ, .default = try std.fmt.allocPrint(a, "{s}\n\n{s}\n", .{ tag, changes }) })) {
        .edited => |text| text,
        .failed => ctx.fail("the editor failed; pass --message instead", .{}),
    };
}

fn manifestVersion(ctx: *zcli.Context, manifest: []const u8) !std.SemanticVersion {
    const at = versionAt(manifest) orelse return ctx.fail("no .version in build.zig.zon", .{});
    return std.SemanticVersion.parse(manifest[at[0]..at[1]]) catch ctx.fail("the .version in build.zig.zon is not valid", .{});
}

/// `manifest` with only its `.version` value replaced.
fn withVersion(a: std.mem.Allocator, manifest: []const u8, version: std.SemanticVersion) ![]const u8 {
    const at = versionAt(manifest) orelse return error.NoVersion;
    return std.fmt.allocPrint(a, "{s}{f}{s}", .{ manifest[0..at[0]], version, manifest[at[1]..] });
}

/// Where the text of the top-level `.version` string starts and ends.
fn versionAt(manifest: []const u8) ?struct { usize, usize } {
    var start: usize = 0;
    var lines = std.mem.splitScalar(u8, manifest, '\n');
    while (lines.next()) |line| : (start += line.len + 1) {
        const text = std.mem.trimStart(u8, line, " \t");
        if (!std.mem.startsWith(u8, text, ".version")) continue;
        const open = std.mem.indexOfScalar(u8, line, '"') orelse continue;
        const close = std.mem.indexOfScalarPos(u8, line, open + 1, '"') orelse continue;
        return .{ start + open + 1, start + close };
    }
    return null;
}

fn writeManifest(ctx: *zcli.Context, text: []const u8) !void {
    const cwd = std.Io.Dir.cwd();
    const permissions = (try cwd.statFile(ctx.io, "build.zig.zon", .{})).permissions;
    var file = try cwd.createFileAtomic(ctx.io, "build.zig.zon", .{ .permissions = permissions, .replace = true });
    defer file.deinit(ctx.io);
    try file.file.writeStreamingAll(ctx.io, text);
    try file.replace(ctx.io);
}

fn git(ctx: *zcli.Context, args: []const []const u8) ![]const u8 {
    return command(ctx, "git", args);
}

/// Run a program that must succeed; its trimmed output.
fn command(ctx: *zcli.Context, program: []const u8, args: []const []const u8) ![]const u8 {
    var runner = ctx.process();
    const result = runner.run(.{ .search_path = program }, .{ .args = args, .stdin = .inherit }) catch |err|
        return ctx.fail("cannot run {s}: {s}", .{ program, @errorName(err) });
    if (result.ok()) return result.stdout.trimmed();
    const detail = if (result.stderr.trimmed().len > 0) result.stderr.trimmed() else result.stdout.trimmed();
    return ctx.fail("`{s} {s}` failed:\n{s}", .{ program, args[0], detail });
}

const testing = std.testing;

test "bumps reset the lower parts" {
    const v: std.SemanticVersion = .{ .major = 5, .minor = 10, .patch = 15 };
    for ([_][2][]const u8{ .{ "major", "6.0.0" }, .{ "minor", "5.11.0" }, .{ "patch", "5.10.16" }, .{ "v2.0.0", "2.0.0" } }) |case| {
        const got = try std.fmt.allocPrint(testing.allocator, "{f}", .{(try Target.parse(case[0])).from(v)});
        defer testing.allocator.free(got);
        try testing.expectEqualStrings(case[1], got);
    }
    try testing.expect(std.meta.isError(Target.parse("1.2")));
}

test "the newest tag wins by version, not by spelling" {
    try testing.expectEqualStrings("app-v0.10.0", newest("app", "app-v0.9.0\napp-v0.10.0\napp-vnext\napp-v0.2.0").?);
    try testing.expectEqual(null, newest("app", ""));
}

test "only .version changes in the manifest" {
    const before = ".{\n    .name = .app,\n    .version = \"0.1.0\", // now\n    .minimum_zig_version = \"0.16.0\",\n}\n";
    const after = try withVersion(testing.allocator, before, .{ .major = 2, .minor = 0, .patch = 0 });
    defer testing.allocator.free(after);
    try testing.expectEqualStrings(".{\n    .name = .app,\n    .version = \"2.0.0\", // now\n    .minimum_zig_version = \"0.16.0\",\n}\n", after);
}
