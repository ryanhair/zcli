const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    _ = zcli.app(b, .{
        .name = "signup-cli",
        .description = "Password and multi-select prompts",
    });
}
