//! A plugin shipped as its own Zig package. An app lists the package in its
//! build.zig.zon and registers it in build.zig:
//!
//!     .plugins = &.{.{ .package = "greet_plugin" }},
//!
//! It is written exactly like a file in `src/plugins/`. The app supplies the
//! `zcli` import, so this package has no zcli dependency of its own.

const zcli = @import("zcli");
const Greet = @This();

enabled: bool,

pub const meta = .{ .name = "greet", .options = .{ .greet = "Greet before running the command" } };
pub const Options = struct { greet: bool = false };

pub fn init(options: Options, _: *zcli.Context) !Greet {
    return .{ .enabled = options.greet };
}

/// Runs once the command's input is known to be valid.
pub fn before(self: *Greet, ctx: *zcli.Context, _: *const zcli.Command) !void {
    if (self.enabled) try ctx.stderr().writeAll("hello from the external greet plugin\n");
}
