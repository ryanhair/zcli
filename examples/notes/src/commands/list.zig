const std = @import("std");
const zcli = @import("zcli");
const store = @import("../store.zig");

pub const meta = .{
    .description = "List every saved note title",
};

pub const Args = struct {};
pub const Options = struct {};

pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
    const notes = try store.load(ctx.io, ctx.allocator);
    if (notes.notes.len == 0) {
        try ctx.stdout().writeAll("No notes yet.\n");
        return;
    }
    for (notes.notes) |note| {
        try ctx.stdout().print("{s}\n", .{note.title});
    }
}
