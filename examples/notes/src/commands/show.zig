const std = @import("std");
const zcli = @import("zcli");
const store = @import("../store.zig");

pub const meta = .{
    .description = "Print the body of a named note",
    .examples = &.{
        "show greeting",
    },
};

pub const Args = struct {
    title: []const u8,
};

pub const Options = struct {};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !void {
    const notes = try store.load(ctx.io, ctx.allocator);
    if (store.find(notes, args.title)) |note| {
        try ctx.stdout().print("{s}\n", .{note.body});
    } else {
        // Fail with a message the user should see. ctx.fail prints it and
        // exits non-zero cleanly — no `error: Name`, no stack trace. (A plain
        // `return error.X` is for unexpected bugs, where the name and Debug
        // trace help you debug.)
        return ctx.fail("No note titled '{s}'", .{args.title});
    }
}
