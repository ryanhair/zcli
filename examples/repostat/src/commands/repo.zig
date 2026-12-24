const std = @import("std");
const zcli = @import("zcli");

pub const meta = .{
    .description = "Show stats for a public GitHub repository",
    .examples = &.{
        "repo ziglang/zig",
        "repo ryanhair/zcli",
    },
    .args = .{
        .slug = "Repository as owner/name (e.g. ziglang/zig)",
    },
};

pub const Args = struct {
    slug: []const u8,
};

pub const Options = struct {};

/// Only the fields we render. `Response.json` ignores unknown fields, so this
/// struct can model just the slice of GitHub's payload we care about.
const Repo = struct {
    full_name: []const u8,
    description: ?[]const u8 = null,
    stargazers_count: u64 = 0,
    language: ?[]const u8 = null,
    html_url: []const u8,
};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !Repo {
    const url = try std.fmt.allocPrint(ctx.allocator, "https://api.github.com/repos/{s}", .{args.slug});
    var client: zcli.http.Client = .init(ctx.allocator, ctx.io, .{});
    defer client.deinit();
    const response = client.request(.GET, url, .{
        .headers = &.{
            .{ .name = "User-Agent", .value = "zcli-repostat" }, // GitHub requires one
            .{ .name = "Accept", .value = "application/vnd.github+json" },
        },
    }) catch |err| return ctx.fail("request to GitHub failed: {s}", .{@errorName(err)});
    if (response.status == .not_found) return ctx.failWith(.{ .code = "not_found" }, "no public repository '{s}'", .{args.slug});
    if (response.status != .ok) return ctx.fail("GitHub returned {d}", .{@intFromEnum(response.status)});
    const parsed = response.json(Repo, ctx.allocator) catch return ctx.fail("could not read GitHub's response", .{});
    return parsed.value;
}

/// Plain text; `--json` prints the struct itself.
pub fn render(repo: Repo, ctx: *zcli.Context) !void {
    const stdout = ctx.stdout();
    try stdout.print("{s}\n", .{repo.full_name});
    if (repo.description) |d| try stdout.print("  {s}\n", .{d});
    try stdout.print("  \u{2605} {d} stars", .{repo.stargazers_count});
    if (repo.language) |l| try stdout.print("  \u{00b7}  {s}", .{l});
    try stdout.print("\n  {s}\n", .{repo.html_url});
}
