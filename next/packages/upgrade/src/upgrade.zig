//! Adds `upgrade [version]`, which replaces the running binary with a GitHub
//! release. Put your settings in `src/plugins/upgrade.zig`:
//!
//!     pub const plugin = @import("zcli_upgrade").with(.{
//!         .repo = "me/app",
//!         .verification = .{ .minisign = "RWT9g..." },
//!     });
//!
//! A release is tagged `<app>-v<version>` and holds `<app>-<arch>-<os>`
//! binaries (`.exe` on Windows), `checksums.txt`, and, when signed,
//! `checksums.txt.minisig` with the tag in its trusted comment.
//!
//! In a test build nothing reaches GitHub or the running binary; see
//! `test_env`.

const std = @import("std");
const builtin = @import("builtin");
const zcli = @import("zcli");
const http = @import("http");
const Paths = @import("paths");
const pipeline = @import("pipeline");

pub const Settings = struct {
    /// "owner/name" on GitHub.
    repo: []const u8,
    /// No default: `checksums.txt` ships beside the binaries, so on its own it
    /// can't detect a compromised release. That has to be a decision.
    verification: Verification,
    /// Look for a new version at most once a day, after a command succeeds, and
    /// mention it on stderr. Off by default because it uses the network.
    notify: bool = false,
};

pub const Verification = union(enum) {
    /// The public key, as in `minisign -P`. A missing or bad signature, or one
    /// made for another version, stops the upgrade.
    minisign: []const u8,
    /// Trust `checksums.txt`. Every upgrade prints a warning.
    checksum_only,
};

/// Test builds use these instead of GitHub and the test binary's own path.
/// An upgrade fails if they are unset.
pub const test_env = struct {
    /// Answers both the API and downloads, such as "http://127.0.0.1:1234".
    pub var server: ?[]const u8 = null;
    /// The file to replace.
    pub var executable: ?[]const u8 = null;
};

pub const Action = enum { none, upgrade, downgrade, reinstall };

pub const Report = struct {
    current: []const u8,
    version: []const u8,
    /// What this version means for the installed one.
    action: Action,
    /// False with `--check`, or when there was nothing to do.
    installed: bool = false,
    verified_by: ?enum { signature, checksum } = null,
};

pub fn with(comptime settings: Settings) type {
    comptime checkSettings(settings);
    const key: ?[]const u8 = switch (settings.verification) {
        .minisign => |k| k,
        .checksum_only => null,
    };
    return struct {
        const Upgrade = @This();
        pub const meta = .{ .name = "upgrade" };

        pub const commands = .{
            .upgrade = struct {
                pub const meta = .{
                    .description = "Install the latest version, or the one you name",
                    .examples = &.{ "upgrade", "upgrade 1.2.3", "upgrade --check" },
                    .args = .{ .version = .{ .description = "Version to install", .validate = checkVersion } },
                    .options = .{
                        .check = "Report what would happen without installing",
                        .force = "Reinstall the named version even if it is the current one",
                    },
                };
                pub const Args = struct { version: ?[]const u8 = null };
                pub const Options = struct { check: bool = false, force: bool = false };

                pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !Report {
                    const version = args.version orelse blk: {
                        var step: Step = .{};
                        defer step.stop();
                        try step.start(ctx, "Checking for updates...");
                        break :blk try latest(ctx, settings.repo, .fromSeconds(30));
                    };
                    var report: Report = .{ .current = ctx.app.version, .version = version, .action = .none };
                    report.action = switch (try compare(version, ctx.app.version)) {
                        .gt => .upgrade,
                        // Only by name: a stale or tampered release list must not
                        // be able to roll anyone back, even with --force.
                        .lt => if (args.version != null) .downgrade else .none,
                        .eq => if (args.version != null and options.force) .reinstall else .none,
                    };
                    if (options.check or report.action == .none) return report;
                    if (key == null and !ctx.json) try ctx.stderr().writeAll(
                        "warning: this app's releases are not signed. Only a checksum published with the\n" ++
                            "         release is checked, so a compromised release would not be detected.\n",
                    );
                    try install(ctx, settings.repo, version, key);
                    report.installed = true;
                    report.verified_by = if (key == null) .checksum else .signature;
                    return report;
                }

                pub fn render(r: Report, ctx: *zcli.Context) !void {
                    const out = ctx.stdout();
                    if (r.action == .none) return out.print("Already up to date ({s}).\n", .{r.current});
                    if (r.installed) return switch (r.action) {
                        .none => unreachable,
                        .upgrade => out.print("Upgraded from {s} to {s}.\n", .{ r.current, r.version }),
                        .downgrade => out.print("Downgraded from {s} to {s}.\n", .{ r.current, r.version }),
                        .reinstall => out.print("Reinstalled {s}.\n", .{r.version}),
                    };
                    try out.print("Would {t} from {s} to {s}.\n", .{ r.action, r.current, r.version });
                }
            },
        };

        pub fn after(_: *Upgrade, ctx: *zcli.Context, succeeded: bool) !void {
            if (!settings.notify or !succeeded or ctx.json) return;
            if (ctx.command.path.len == 1 and std.mem.eql(u8, ctx.command.path[0], "upgrade")) return;
            if (!ctx.stdio.captured and !(std.Io.File.stderr().isTty(ctx.io) catch false)) return;
            // A courtesy: no failure here may affect a command that worked.
            const failure = ctx.failure;
            defer ctx.failure = failure;
            notify(ctx, settings.repo) catch {};
        }
    };
}

fn checkSettings(comptime settings: Settings) void {
    @setEvalBranchQuota(20_000);
    if (std.mem.count(u8, settings.repo, "/") != 1) @compileError("zcli_upgrade: .repo must be \"owner/name\", not \"" ++ settings.repo ++ "\"");
    switch (settings.verification) {
        .checksum_only => {},
        .minisign => |key| {
            const decoder = std.base64.standard.Decoder;
            var bytes: [42]u8 = undefined;
            const ok = if (decoder.calcSizeForSlice(key)) |n| n == bytes.len else |_| false;
            if (ok) if (decoder.decode(&bytes, key)) {
                if (std.mem.startsWith(u8, &bytes, "Ed")) return;
            } else |_| {};
            @compileError("zcli_upgrade: .minisign must be the base64 line of a minisign public key file");
        },
    }
}

/// Versions become part of a URL, so nothing outside this set may get through.
fn checkVersion(text: []const u8) ?[]const u8 {
    for (text) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '.' and c != '-') return "expected a version such as 1.2.3";
    }
    _ = std.SemanticVersion.parse(text) catch return "expected a version such as 1.2.3";
    return null;
}

fn compare(a: []const u8, b: []const u8) !std.math.Order {
    return (try std.SemanticVersion.parse(a)).order(try std.SemanticVersion.parse(b));
}

/// The highest released version. Pre-releases are only installed by name.
fn latest(ctx: *zcli.Context, repo: []const u8, timeout: std.Io.Duration) ![]const u8 {
    const a = ctx.allocator;
    const url = try std.fmt.allocPrint(a, "{s}/repos/{s}/releases?per_page=100", .{ try host(ctx, "https://api.github.com"), repo });
    var client: http.Client = .init(a, ctx.io, .{ .max_response_bytes = 20 << 20, .timeout = timeout });
    defer client.deinit();
    const response = client.get(url) catch |err|
        return ctx.failWith(.{ .code = "network" }, "could not reach GitHub: {s}", .{@errorName(err)});
    switch (response.status) {
        .ok => {},
        .not_found => return ctx.failWith(.{ .code = "github" }, "GitHub has no repository {s}", .{repo}),
        .forbidden, .too_many_requests => return ctx.failWith(.{ .code = "rate_limited" }, "GitHub is limiting requests from this network; try again later", .{}),
        else => |status| return ctx.failWith(.{ .code = "github" }, "GitHub returned {d}", .{@intFromEnum(status)}),
    }
    const Release = struct { tag_name: []const u8, prerelease: bool = false, draft: bool = false };
    const releases = std.json.parseFromSliceLeaky([]const Release, a, response.body, .{ .ignore_unknown_fields = true }) catch
        return ctx.failWith(.{ .code = "github" }, "GitHub sent a release list that could not be read", .{});

    const prefix = try std.fmt.allocPrint(a, "{s}-v", .{ctx.app.name});
    var best: ?[]const u8 = null;
    for (releases) |release| {
        if (release.prerelease or release.draft or !std.mem.startsWith(u8, release.tag_name, prefix)) continue;
        const version = release.tag_name[prefix.len..];
        if (checkVersion(version) != null) continue;
        if (best == null or try compare(version, best.?) == .gt) best = version;
    }
    return best orelse ctx.failWith(.{ .code = "no_release" }, "{s} has no release tagged {s}<version>", .{ repo, prefix });
}

fn install(ctx: *zcli.Context, repo: []const u8, version: []const u8, key: ?[]const u8) !void {
    const a = ctx.allocator;
    const io = ctx.io;
    const target = try executable(ctx);
    const folder = std.fs.path.dirname(target) orelse return error.InvalidExecutablePath;
    const asset = try std.fmt.allocPrint(a, "{s}-" ++ platform, .{ctx.app.name});

    // Beside the target, so the final rename stays on one filesystem; private
    // and randomly named, so nobody can plant anything in it.
    var random: [8]u8 = undefined;
    io.random(&random);
    const scratch_name = try std.fmt.allocPrint(a, ".upgrade-{s}", .{&std.fmt.bytesToHex(&random, .lower)});
    var dir = std.Io.Dir.cwd().openDir(io, folder, .{}) catch |err| return cannotWrite(ctx, folder, err);
    defer dir.close(io);
    dir.createDir(io, scratch_name, @enumFromInt(0o700)) catch |err| return cannotWrite(ctx, folder, err);
    defer dir.deleteTree(io, scratch_name) catch {};
    var scratch = try dir.openDir(io, scratch_name, .{});
    defer scratch.close(io);

    {
        var step: Step = .{};
        defer step.stop();
        try step.start(ctx, try std.fmt.allocPrint(a, "Downloading {s} {s}...", .{ ctx.app.name, version }));
        var details: std.Io.Writer.Allocating = .init(a);
        pipeline.downloadAndVerify(a, io, &details.writer, try host(ctx, "https://github.com"), scratch, repo, ctx.app.name, version, asset, key) catch |err| {
            const code: []const u8 = switch (err) {
                error.FailedToDownloadSignature, error.SignatureVerificationFailed, error.VersionVerificationFailed, error.ChecksumMismatch, error.ChecksumNotFound, error.FailedToDownloadChecksums => "unverified",
                error.FailedToDownloadBinary => "no_binary",
                error.RateLimitExceeded => "rate_limited",
                else => "download_failed",
            };
            const text = std.mem.trim(u8, details.written(), "\n");
            if (text.len == 0) return ctx.failWith(.{ .code = code }, "could not download {s} {s}: {s}", .{ ctx.app.name, version, @errorName(err) });
            return ctx.failWith(.{ .code = code }, "{s}", .{if (std.mem.startsWith(u8, text, "Error: ")) text["Error: ".len..] else text});
        };
    }
    if (builtin.os.tag != .windows) {
        const file = try scratch.openFile(io, asset, .{});
        defer file.close(io);
        try file.setPermissions(io, .executable_file);
    }
    if (!runs(ctx, scratch, asset)) return ctx.failWith(.{ .code = "broken_binary" }, "the downloaded {s} {s} does not run on this system; nothing was changed", .{ ctx.app.name, version });
    pipeline.replaceBinaryAt(a, io, scratch, asset, target) catch |err| return cannotWrite(ctx, folder, err);
}

fn cannotWrite(ctx: *zcli.Context, folder: []const u8, err: anyerror) anyerror {
    return ctx.failWith(.{ .code = "cannot_install" }, "cannot install into {s}: {s}", .{ folder, @errorName(err) });
}

/// Whether the binary starts at all. Its bytes are already verified; this
/// catches a release built for the wrong system. The exit status is ignored.
fn runs(ctx: *zcli.Context, dir: std.Io.Dir, asset: []const u8) bool {
    const path = std.fmt.allocPrint(ctx.allocator, "./{s}", .{asset}) catch return false;
    var child = std.process.spawn(ctx.io, .{
        .argv = &.{ path, "--version" },
        .cwd = .{ .dir = dir },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    }) catch return false;
    return (child.wait(ctx.io) catch return false) == .exited;
}

fn notify(ctx: *zcli.Context, repo: []const u8) !void {
    const a = ctx.allocator;
    const io = ctx.io;
    const now = @divTrunc(std.Io.Clock.real.now(io).nanoseconds, std.time.ns_per_s);
    const paths: Paths = .{ .allocator = a, .environ = ctx.environ, .app_name = ctx.app.name };
    // No usable cache means no way to limit the checks, so don't check.
    const stamp = try paths.ensureFile(io, .cache, &.{"last-update-check"});
    if (std.Io.Dir.cwd().readFileAlloc(io, stamp, a, .limited(64))) |text| {
        const last = std.fmt.parseInt(i64, std.mem.trim(u8, text, " \r\n"), 10) catch 0;
        if (now >= last and now - last < std.time.s_per_day) return;
    } else |_| {}
    // Recorded first, so being offline doesn't mean waiting every time.
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = stamp, .data = try std.fmt.allocPrint(a, "{d}\n", .{now}) });
    // The command's output should not wait for this.
    try ctx.stdout().flush();
    const version = try latest(ctx, repo, .fromSeconds(3));
    if (try compare(version, ctx.app.version) != .gt) return;
    try ctx.stderr().print("\n{s} {s} is available (you have {s}). Run '{s} upgrade' to install it.\n", .{ ctx.app.name, version, ctx.app.version, ctx.app.name });
}

/// A spinner, or nothing under --json, where stderr is for the error object.
/// Started in place: a running spinner must not move.
const Step = struct {
    spinner: ?zcli.Progress.Spinner = null,

    fn start(self: *Step, ctx: *zcli.Context, message: []const u8) !void {
        if (ctx.json) return;
        self.spinner = try ctx.progress().spinner(.{});
        self.spinner.?.start(message);
    }
    fn stop(self: *Step) void {
        if (self.spinner) |*s| {
            s.stop();
            s.deinit();
        }
    }
};

fn host(ctx: *zcli.Context, real: []const u8) ![]const u8 {
    if (!builtin.is_test) return real;
    return test_env.server orelse ctx.fail("zcli_upgrade: set test_env.server to use the network in tests", .{});
}

fn executable(ctx: *zcli.Context) ![]const u8 {
    if (builtin.is_test) return test_env.executable orelse ctx.fail("zcli_upgrade: set test_env.executable to install in tests", .{});
    return std.process.executablePathAlloc(ctx.io, ctx.allocator);
}

const platform = switch (builtin.cpu.arch) {
    .x86_64, .aarch64 => |arch| @tagName(arch),
    else => |arch| @compileError("zcli_upgrade: no release naming for " ++ @tagName(arch)),
} ++ "-" ++ switch (builtin.os.tag) {
    .linux => "linux",
    .macos => "macos",
    .windows => "windows.exe",
    else => |os| @compileError("zcli_upgrade: no release naming for " ++ @tagName(os)),
};
