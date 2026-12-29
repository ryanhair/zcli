const zcli = @import("zcli");
const workflows = @import("../../../../workflows.zig");

pub const meta = .{ .description = "Add a GitHub Actions workflow that builds and tests every push", .examples = &.{"gh add workflow ci"} };
pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !workflows.Created {
    return workflows.add(ctx, "ci.yml", workflows.ci_yml);
}

pub fn render(created: workflows.Created, ctx: *zcli.Context) !void {
    try ctx.stdout().print("Created {s}\n\nCommit and push it to turn it on.\n", .{created.path});
}
