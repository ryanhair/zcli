//! A plugin of this app's own: a global `--verbose` flag. Any file in
//! `src/plugins/` is registered automatically.

const zcli = @import("zcli");
const log = @import("../log.zig");
const Verbose = @This();

enabled: bool,

pub const meta = .{
    .name = "verbose",
    .options = .{ .verbose = .{ .short = 'v', .description = "Print diagnostic output" } },
};
pub const Options = struct { verbose: bool = false };

pub fn init(options: Options, _: *zcli.Context) !Verbose {
    return .{ .enabled = options.verbose };
}

pub fn before(self: *Verbose, ctx: *zcli.Context, _: *const zcli.Command) !void {
    if (self.enabled) try ctx.stderr().print("[verbose] activity log: {s}\n", .{log.filename});
}
