const std = @import("std");
const zcli = @import("zcli");
const store = @import("../store.zig");
const log = @import("../log.zig");

pub const meta = .{
    .description = "Save a note under a title",
    .examples = &.{
        "add greeting \"Hello, there!\"",
    },
};

pub const Args = struct {
    title: []const u8,
    body: []const u8,
};

pub const Options = struct {};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !void {
    const arena = ctx.allocator;
    var notes = try store.load(ctx.io, arena);

    // Append the new note. Everything is arena-allocated, so there is nothing
    // to free — the whole arena is reclaimed when the command returns.
    const grown = try arena.alloc(store.Note, notes.notes.len + 1);
    @memcpy(grown[0..notes.notes.len], notes.notes);
    grown[notes.notes.len] = .{ .title = args.title, .body = args.body };
    notes.notes = grown;

    try store.save(ctx.io, notes);

    // Record the change in the shared activity log. Unlike notes.json — which
    // this command rewrites whole — the log is appended to under a lock, so
    // two `notes add` runs at the same time both land (`notes log`).
    try log.append(std.Io.Dir.cwd(), ctx.io, .{ .action = "add", .title = args.title });

    try ctx.stdout().print("Saved note '{s}'\n", .{args.title});
}
