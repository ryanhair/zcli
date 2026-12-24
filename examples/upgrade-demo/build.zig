const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    _ = zcli.app(b, .{
        .name = "upgrade-demo",
        .description = "A CLI that can upgrade itself",
    });
}
