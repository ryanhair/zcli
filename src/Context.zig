//! What a command can reach. One concrete type for every app, so a command
//! file depends on `zcli` and nothing else.

const std = @import("std");
const theme_pkg = @import("theme");
const ui = @import("ui");
const markdown_pkg = @import("markdown");
const Paths = @import("paths");
const process_pkg = @import("process");
const Prompts = @import("prompts");
const Progress = @import("progress");
const schema = @import("schema.zig");
const Stdio = @import("Stdio.zig");
const Context = @This();

/// Lives for one invocation; nothing allocated from it needs freeing.
allocator: std.mem.Allocator,
io: std.Io,
environ: *const std.process.Environ.Map,
app: *const schema.App,
/// The routed command.
command: *const schema.Command,
/// Colors for stdout.
theme: theme_pkg.ThemeContext,
/// Colors for stderr, which may be redirected separately.
stderr_theme: theme_pkg.ThemeContext,
/// The user asked for machine-readable output.
json: bool = false,

stdio: *Stdio,
plugins: []?*anyopaque = &.{},
issues: std.ArrayList(Issue) = .empty,
failure: ?Failure = null,

/// One thing wrong with the user's input.
pub const Issue = struct {
    kind: Kind,
    /// The flag or argument at fault, as the user would write it.
    subject: []const u8 = "",
    message: []const u8,
    hint: []const u8 = "",

    pub const Kind = enum { unknown_command, unknown_option, unexpected_argument, missing_value, missing, invalid, conflict };
};

pub const Failure = struct {
    /// The error this describes. A command may catch it and go on to fail for
    /// another reason, and then this message must not be shown.
    cause: anyerror,
    message: []const u8,
    /// Stable identifier for scripts, present in `--json` errors.
    code: []const u8 = "failed",
    status: u8 = 1,
};

pub const FailOptions = struct { code: []const u8 = "failed", status: u8 = 1 };

/// Stop with a message for the user: `return ctx.fail("no task {d}", .{id})`.
pub fn fail(self: *Context, comptime fmt: []const u8, args: anytype) error{CommandFailed} {
    return self.failWith(.{}, fmt, args);
}

/// `fail` with a stable error code and exit status.
pub fn failWith(self: *Context, options: FailOptions, comptime fmt: []const u8, args: anytype) error{CommandFailed} {
    return self.failAs(error.CommandFailed, options, fmt, args);
}

/// Attach a user-facing message to `err` and return it. For plugins and
/// libraries whose callers may want to handle a specific error.
pub fn failAs(self: *Context, err: anytype, options: FailOptions, comptime fmt: []const u8, args: anytype) @TypeOf(err) {
    const message = std.fmt.allocPrint(self.allocator, fmt, args) catch "out of memory";
    self.failure = .{ .cause = err, .message = message, .code = options.code, .status = options.status };
    return err;
}

/// The message recorded for `err`, if any.
pub fn failureFor(self: *const Context, err: anyerror) ?Failure {
    const f = self.failure orelse return null;
    return if (f.cause == err) f else null;
}

pub fn stdout(self: *Context) *std.Io.Writer {
    return self.stdio.stdout;
}
pub fn stderr(self: *Context) *std.Io.Writer {
    return self.stdio.stderr;
}
pub fn stdin(self: *Context) *std.Io.Reader {
    return self.stdio.stdin;
}

/// The running instance of plugin `T`. A command that calls this should list
/// the plugin in `pub const uses`, which makes a missing one a compile error.
pub fn plugin(self: *Context, comptime T: type) *T {
    for (self.app.plugins, 0..) |p, i| {
        if (p.id != schema.typeId(T)) continue;
        if (i < self.plugins.len) if (self.plugins[i]) |instance| return @ptrCast(@alignCast(instance));
        std.debug.panic("plugin {s} is not initialized yet; plugins start in list order", .{p.name});
    }
    std.debug.panic("plugin {s} is not registered; add it to `pub const uses` to catch this at compile time", .{@typeName(T)});
}

/// Interactive questions. Under `--json` they move to stderr in line mode, so
/// stdout stays a single JSON document.
pub fn prompts(self: *Context) Prompts {
    return .{
        .writer = if (self.json) self.stderr() else self.stdout(),
        .reader = self.stdin(),
        .allocator = self.allocator,
        .theme = self.theme,
        .interactive = if (self.stdio.captured or self.json) false else null,
    };
}

/// Spinners and progress bars, on stderr.
pub fn progress(self: *Context) Progress {
    return .{ .writer = self.stderr(), .io = self.io, .allocator = self.allocator, .theme = self.stderr_theme };
}

/// Static tables: fitted to a terminal, full width when redirected.
pub fn table(self: *Context) ui.StaticTable {
    const width = if (self.stdio.captured) null else ui.stdoutWidth();
    return .{ .writer = self.stdout(), .allocator = self.allocator, .theme = self.theme, .width = width };
}

/// Live output: lines that scroll, above a region that repaints. Piped output
/// degrades to plain lines.
pub fn liveUi(self: *Context, options: ui.App.SessionOptions) !ui.App {
    return .init(self.allocator, if (self.json) self.stderr() else self.stdout(), self.uiOptions(options));
}

/// A full-screen terminal app, with input. Leaving restores the screen.
pub fn fullScreenUi(self: *Context, options: ui.App.SessionOptions) !ui.App {
    var all = self.uiOptions(options);
    all.stdin = self.stdin();
    return .initFullScreen(self.allocator, if (self.json) self.stderr() else self.stdout(), all);
}

fn uiOptions(self: *Context, session: ui.App.SessionOptions) ui.App.Options {
    return .{
        .capability = self.theme.capability(),
        .unicode = ui.unicodeSupported(self.environ),
        .interactive = self.theme.caps.is_tty and !self.stdio.captured and !self.json,
        .session = session,
    };
}

/// Where this app keeps config, cache, and data on this platform.
pub fn paths(self: *Context) Paths {
    return .{ .allocator = self.allocator, .environ = self.environ, .app_name = self.app.name };
}

/// Runs other programs and captures their output, without a shell.
pub fn process(self: *Context) process_pkg.Runner {
    return .{ .allocator = self.allocator, .io = self.io, .environ = self.environ };
}

/// Markdown, styled for the terminal.
pub fn markdown(self: *Context) markdown_pkg.Formatter(theme_pkg.appTheme().palette) {
    return .{ .writer = self.stdout(), .capability = self.theme.capability() };
}

pub fn addIssue(self: *Context, issue: Issue) error{OutOfMemory}!void {
    try self.issues.append(self.allocator, issue);
}

/// Report a value that did not parse or validate. Values from stdin, the
/// environment, or a config file are not echoed: that is where people keep secrets.
pub fn invalidValue(self: *Context, field: *const schema.Field, is_option: bool, slot: schema.Slot, text: []const u8, reason: ?[]const u8) error{OutOfMemory}!void {
    const a = self.allocator;
    const subject = if (is_option) try std.fmt.allocPrint(a, "--{s}", .{field.long}) else try std.fmt.allocPrint(a, "<{s}>", .{field.long});
    const shown = if (field.secret or slot.source == .stdin or slot.source == .env or slot.source == .config) "" else try std.fmt.allocPrint(a, " '{s}'", .{text});
    const from = if (slot.origin.len > 0) try std.fmt.allocPrint(a, " (from {s})", .{slot.origin}) else "";
    try self.addIssue(.{
        .kind = .invalid,
        .subject = subject,
        .message = if (reason) |r|
            try std.fmt.allocPrint(a, "Invalid value{s} for {s}{s}: {s}", .{ shown, subject, from, r })
        else
            try std.fmt.allocPrint(a, "Invalid value{s} for {s}{s}: expected {s}", .{ shown, subject, from, field.expected }),
        .hint = if (shown.len > 0) if (@import("suggest.zig").closest(text, field.choices)) |c| try std.fmt.allocPrint(a, "Did you mean '{s}'?", .{c}) else "" else "",
    });
}
