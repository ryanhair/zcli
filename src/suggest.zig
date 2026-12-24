//! "Did you mean?"

const std = @import("std");

/// The candidate nearest to `typed`, if any is near enough to be a typo.
pub fn closest(typed: []const u8, candidates: []const []const u8) ?[]const u8 {
    var best: ?[]const u8 = null;
    var best_distance: usize = @max(1, typed.len / 3) + 1;
    for (candidates) |candidate| {
        const d = distance(typed, candidate) orelse continue;
        if (d < best_distance) {
            best = candidate;
            best_distance = d;
        }
    }
    return best;
}

/// Edit distance counting an adjacent swap as one edit. Null for long input.
fn distance(a: []const u8, b: []const u8) ?usize {
    const max = 64;
    if (a.len > max or b.len > max) return null;
    var rows: [3][max + 1]usize = undefined;
    for (0..b.len + 1) |j| rows[0][j] = j;
    for (1..a.len + 1) |i| {
        const row = &rows[i % 3];
        const prev = &rows[(i - 1) % 3];
        row[0] = i;
        for (1..b.len + 1) |j| {
            const cost: usize = @intFromBool(a[i - 1] != b[j - 1]);
            row[j] = @min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + cost);
            if (i > 1 and j > 1 and a[i - 1] == b[j - 2] and a[i - 2] == b[j - 1])
                row[j] = @min(row[j], rows[(i - 2) % 3][j - 2] + 1);
        }
    }
    return rows[a.len % 3][b.len];
}

test closest {
    const names = [_][]const u8{ "deploy", "export", "list" };
    try std.testing.expectEqualStrings("deploy", closest("deplyo", &names).?);
    try std.testing.expectEqualStrings("list", closest("lst", &names).?);
    try std.testing.expect(closest("zzz", &names) == null);
}
