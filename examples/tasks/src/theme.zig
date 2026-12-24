const zcli = @import("zcli");

/// A warm amber for command names and highlights, applied everywhere.
pub const theme: zcli.theme.Theme = .{
    .palette = .{
        .command = .{ .foreground = .{ .rgb = .{ .r = 255, .g = 179, .b = 71 } } },
        .accent = .{ .foreground = .{ .rgb = .{ .r = 255, .g = 179, .b = 71 } } },
    },
};
