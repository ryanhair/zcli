const zcli = @import("zcli");
const secrets = @import("zcli_secrets");

pub const meta = .{
    .description = "Store your GitHub token, read from $GITHUB_TOKEN",
    .examples = &.{"login"},
};
pub const uses = .{secrets};
pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
    // From the environment, so the token never lands in shell history.
    const token = ctx.environ.get("GITHUB_TOKEN") orelse "";
    if (token.len == 0) return ctx.fail("set GITHUB_TOKEN to a personal access token, then run 'ghauth login'", .{});
    try ctx.plugin(secrets).set("token", token);
    try ctx.stdout().writeAll("Saved your GitHub token. Try 'ghauth whoami'.\n");
}
