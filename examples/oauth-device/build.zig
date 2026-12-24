const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    _ = zcli.app(b, .{
        .name = "oauth-device",
        .description = "GitHub via the OAuth device flow",
        .plugins = &.{.secrets},
    });
}
