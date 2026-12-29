const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    _ = zcli.app(b, .{
        .name = "vault",
        .description = "A secrets-backed CLI combining config, completions, and prompts",
        .plugins = &.{ .completions, .config, .secrets },
    });
}
