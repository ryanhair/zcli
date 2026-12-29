const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    _ = zcli.app(b, .{
        .name = "options-features",
        .description = "Required, repeatable, validated, and constrained options",
    });
}
