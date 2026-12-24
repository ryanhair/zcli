//! One invocation, start to finish. The process entry point and the test
//! harness both go through `invoke`.

const std = @import("std");
const builtin = @import("builtin");
const theme_pkg = @import("theme");
const schema = @import("schema.zig");
const parse = @import("parse.zig");
const help = @import("help.zig");
const report = @import("report.zig");
const complete = @import("complete.zig");
const suggest = @import("suggest.zig");
const external = @import("external.zig");
const Context = @import("Context.zig");
const Stdio = @import("Stdio.zig");
const console_utf8 = @import("console_utf8.zig");
const response_file = @import("response_file.zig");

pub const Status = struct {
    pub const ok = 0;
    pub const failed = 1;
    pub const usage = 2;
    pub const unknown_command = 3;
    pub const broken_pipe = 141;
};

/// The body of a generated `main`.
pub fn run(app: *const schema.App, init: std.process.Init) u8 {
    const console = console_utf8.enable();
    defer console.restore();
    var stdio: Stdio = undefined;
    stdio.initProcess(init.io);
    const argv = init.minimal.args.toSlice(init.arena.allocator()) catch return Status.failed;
    return invoke(app, .{
        .gpa = init.gpa,
        .io = init.io,
        .environ = init.environ_map,
        .argv = if (argv.len > 0) argv[1..] else &.{},
        .stdio = &stdio,
    });
}

pub const Invocation = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    environ: *const std.process.Environ.Map,
    /// Without the program name.
    argv: []const []const u8,
    stdio: *Stdio,
};

pub fn invoke(app: *const schema.App, invocation: Invocation) u8 {
    var arena: std.heap.ArenaAllocator = .init(invocation.gpa);
    defer arena.deinit();
    var ctx: Context = .{
        .allocator = arena.allocator(),
        .io = invocation.io,
        .environ = invocation.environ,
        .app = app,
        .command = &parse.root_group,
        .theme = themeFor(invocation, .stdout()),
        .stderr_theme = themeFor(invocation, .stderr()),
        .stdio = invocation.stdio,
    };
    const status = lifecycle(&ctx, invocation.argv) catch |err| report.failure(&ctx, err, @errorReturnTrace());
    ctx.stdout().flush() catch {};
    ctx.stderr().flush() catch {};
    if (ctx.stdio.brokenPipe()) return Status.broken_pipe;
    if (!ctx.stdio.captured) if (ctx.stdio.out_file.err) |err| {
        ctx.stderr().print("Error: cannot write output: {s}\n", .{@errorName(err)}) catch {};
        ctx.stderr().flush() catch {};
        return Status.failed;
    };
    return status;
}

fn themeFor(invocation: Invocation, file: std.Io.File) theme_pkg.ThemeContext {
    if (invocation.stdio.captured) return .{ .caps = .{ .capability = .no_color, .is_tty = false, .color_enabled = false } };
    return .{ .caps = .initFor(invocation.environ, invocation.io, file) };
}

fn lifecycle(ctx: *Context, raw_argv: []const []const u8) !u8 {
    var argv = raw_argv;
    if (argv.len > 0 and std.mem.eql(u8, argv[0], complete.entry)) {
        try complete.run(ctx, argv[1..]);
        return Status.ok;
    }
    if (ctx.app.response_files) argv = try response_file.expand(ctx, argv);
    var parsed = try parse.parse(ctx, argv);
    ctx.command = parsed.command;
    ctx.json = parsed.builtins.json;

    if (parsed.builtins.version) {
        try ctx.stdout().print("{s} {s}\n", .{ ctx.app.name, ctx.app.version });
        return Status.ok;
    }
    if (parsed.builtins.schema) {
        try report.schemaJson(ctx.app, ctx.stdout());
        return Status.ok;
    }
    if (parsed.unknown) |at| {
        if (parsed.command.path.len == 0 and ctx.app.external_commands) {
            if (try external.run(ctx, argv[at], argv[at + 1 ..])) |status| return status;
        }
        ctx.issues.clearRetainingCapacity();
        try unknownCommand(ctx, argv[at]);
        report.issues(ctx);
        return Status.unknown_command;
    }
    if (parsed.builtins.help or (parsed.command.run == null and ctx.issues.items.len == 0)) {
        try help.print(ctx, ctx.stdout(), parsed.command);
        return Status.ok;
    }
    const run_command = parsed.command.run orelse {
        report.issues(ctx);
        return Status.usage;
    };
    if (ctx.json and !parsed.command.has_result) try ctx.addIssue(.{
        .kind = .unknown_option,
        .subject = "--json",
        .message = "This command has no --json output",
    });

    // Plugins start in list order; a plugin with bad options never starts.
    const plugins = ctx.app.plugins;
    const instances = try ctx.allocator.alloc(?*anyopaque, plugins.len);
    @memset(instances, null);
    ctx.plugins = instances;
    defer {
        var i = plugins.len;
        while (i > 0) {
            i -= 1;
            if (instances[i]) |self| if (plugins[i].deinit) |deinit| deinit(self);
        }
    }
    for (plugins, instances, parsed.plugins) |p, *instance, slots| {
        try parse.applyEnvironment(ctx, p.options, slots);
        instance.* = try p.init(ctx, slots);
    }

    try parse.applyEnvironment(ctx, parsed.command.options, parsed.options);
    for (plugins, instances) |p, instance| {
        const resolve = p.resolve orelse continue;
        const self = instance orelse continue;
        for (parsed.command.options, parsed.options) |*field, *slot| {
            if (slot.source != .unset or field.no_config) continue;
            if (try resolve(self, ctx, parsed.command, field)) |found| {
                slot.* = .{ .values = found.values, .source = .config, .origin = found.origin };
            }
        }
    }
    try parse.checkConstraints(ctx, &parsed);

    if (ctx.issues.items.len > 0 or parsed.builtins.explain) {
        // Decode too, so bad values are reported alongside everything else.
        try run_command(ctx, parsed.args, parsed.options, .check);
        if (parsed.builtins.explain) try report.explain(ctx, &parsed);
        if (ctx.issues.items.len == 0) return Status.ok;
        report.issues(ctx);
        return Status.usage;
    }

    try parse.readStdin(ctx, parsed.command.options, parsed.options);
    // Decoding happens before any hook, so invalid input has no side effects.
    try run_command(ctx, parsed.args, parsed.options, .check);
    if (ctx.issues.items.len > 0) {
        report.issues(ctx);
        return Status.usage;
    }
    var primary: ?anyerror = null;
    for (plugins, instances) |p, instance| {
        if (p.before) |before| if (instance) |self| before(self, ctx, parsed.command) catch |err| {
            primary = err;
            break;
        };
    }
    if (primary == null) run_command(ctx, parsed.args, parsed.options, .execute) catch |err| {
        primary = err;
        if (ctx.failureFor(err) == null and builtin.mode == .Debug) report.trace(ctx, err, @errorReturnTrace());
    };
    for (plugins, instances) |p, instance| {
        const after = p.after orelse continue;
        const self = instance orelse continue;
        const saved = ctx.failure;
        after(self, ctx, primary == null) catch |err| {
            // The command's own failure is the one worth reporting.
            if (primary == null) primary = err else ctx.failure = saved;
        };
    }
    if (primary) |err| return report.failure(ctx, err, null);
    return Status.ok;
}

fn unknownCommand(ctx: *Context, typed: []const u8) !void {
    const a = ctx.allocator;
    var names: std.ArrayList([]const u8) = .empty;
    var it = ctx.app.iterate();
    while (it.next()) |c| {
        if (c.hidden or !schema.isChild(ctx.command.path, c.path)) continue;
        try names.append(a, c.name());
        try names.appendSlice(a, c.aliases);
    }
    try ctx.addIssue(.{
        .kind = .unknown_command,
        .subject = typed,
        .message = try std.fmt.allocPrint(a, "Unknown command '{s}'", .{typed}),
        .hint = if (suggest.closest(typed, names.items)) |n| try std.fmt.allocPrint(a, "Did you mean '{s}'?", .{n}) else "",
    });
}
