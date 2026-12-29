const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    _ = zcli.app(b, .{
        .name = "ghauth",
        .description = "An authenticated GitHub client",
        .plugins = &.{.secrets},
    });
}
