const std = @import("std");
const zcli = @import("zcli");
const theme = zcli.theme;

pub const Status = enum {
    todo,
    in_progress,
    done,

    pub fn label(self: Status) []const u8 {
        return switch (self) {
            .todo => "todo",
            .in_progress => "in progress",
            .done => "done",
        };
    }

    /// Wrap `text` in this status's semantic color. Render with
    /// `.render(writer, &context.theme)` so it adapts to terminal capability.
    pub fn themed(self: Status, text: []const u8) theme.Styled([]const u8) {
        return switch (self) {
            .todo => theme.styled(text).muted(),
            .in_progress => theme.styled(text).warning(),
            .done => theme.styled(text).success(),
        };
    }
};

pub const Priority = enum {
    low,
    medium,
    high,
    critical,

    pub fn label(self: Priority) []const u8 {
        return switch (self) {
            .low => "low",
            .medium => "medium",
            .high => "high",
            .critical => "critical",
        };
    }

    /// Wrap `text` in this priority's semantic color (medium is left unstyled).
    pub fn themed(self: Priority, text: []const u8) theme.Styled([]const u8) {
        return switch (self) {
            .low => theme.styled(text).muted(),
            .medium => theme.styled(text),
            .high => theme.styled(text).warning(),
            .critical => theme.styled(text).err(),
        };
    }
};

pub const Task = struct {
    id: u32,
    title: []const u8,
    description: []const u8 = "",
    status: Status = .todo,
    priority: Priority = .medium,
    points: ?u32 = null,
    sprint: ?[]const u8 = null,
};

pub const ProjectData = struct {
    name: []const u8 = "My Project",
    description: []const u8 = "",
    next_id: u32 = 1,
    tasks: []Task = &.{},
    sprints: [][]const u8 = &.{},
};

const FILENAME = "tasks.json";

pub fn load(ctx: *zcli.Context) !ProjectData {
    const text = std.Io.Dir.cwd().readFileAlloc(ctx.io, FILENAME, ctx.allocator, .limited(1 << 20)) catch |err| switch (err) {
        error.FileNotFound => return .{},
        else => return err,
    };
    return std.json.parseFromSliceLeaky(ProjectData, ctx.allocator, text, .{}) catch
        ctx.fail("{s} is not a valid task file", .{FILENAME});
}

pub fn save(ctx: *zcli.Context, data: ProjectData) !void {
    const text = try std.json.Stringify.valueAlloc(ctx.allocator, data, .{ .whitespace = .indent_2 });
    try std.Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = FILENAME, .data = text });
}

pub fn require(ctx: *zcli.Context, data: ProjectData, id: u32) !*Task {
    for (data.tasks) |*task| if (task.id == id) return task;
    return ctx.failWith(.{ .code = "not_found" }, "Task #{d} not found", .{id});
}

/// Offer live task ids, each labelled with its title.
pub fn completeId(ctx: *zcli.Context, _: []const u8) ![]const zcli.Candidate {
    const data = try load(ctx);
    const out = try ctx.allocator.alloc(zcli.Candidate, data.tasks.len);
    for (data.tasks, out) |task, *candidate| candidate.* = .{
        .value = try std.fmt.allocPrint(ctx.allocator, "{d}", .{task.id}),
        .description = task.title,
    };
    return out;
}
