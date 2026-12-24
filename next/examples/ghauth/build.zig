const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    const app = zcli.app(b, .{
        .name = "ghauth",
        .description = "An authenticated GitHub client",
        .plugins = &.{.{ .package = "zcli_secrets" }},
    });
    app.exe.root_module.addImport("http", b.dependency("zcli_http", .{}).module("http"));
}
