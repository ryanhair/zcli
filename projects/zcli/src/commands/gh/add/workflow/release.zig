const zcli = @import("zcli");
const workflows = @import("../../../../workflows.zig");

pub const meta = .{ .description = "Add a GitHub Actions workflow that publishes binaries for every release", .examples = &.{"gh add workflow release"} };
pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !workflows.Created {
    return workflows.add(ctx, "release.yml", workflows.release_yml);
}

pub fn render(created: workflows.Created, ctx: *zcli.Context) !void {
    try ctx.stdout().print("Created {s}\n\nCommit and push it, then run `zcli release 0.1.0`.\n", .{created.path});
}
