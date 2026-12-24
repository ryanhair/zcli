const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    _ = zcli.app(b, .{
        .name = "zcli",
        .description = "Create and work on zcli apps",
        .plugins = &.{.completions},
        .external_commands = true,
    });
}
