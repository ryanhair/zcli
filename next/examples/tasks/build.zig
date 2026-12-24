const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    const app = zcli.app(b, .{
        .name = "tasks",
        .description = "A task tracker CLI built with zcli",
        .plugins = &.{ .completions, .{ .package = "zcli_config" } },
    });
    @import("zcli_docs").add(b, app.exe);
}
