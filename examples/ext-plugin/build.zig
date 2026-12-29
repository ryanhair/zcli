const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    _ = zcli.app(b, .{
        .name = "ext-plugin",
        .description = "Registering a plugin shipped as an external Zig package",
        .plugins = &.{.{ .package = "greet_plugin" }},
    });
}
