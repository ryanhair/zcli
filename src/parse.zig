//! argv to raw slots. Purely table-driven and never stops at the first
//! mistake: every problem lands in `ctx.issues`.

const std = @import("std");
const schema = @import("schema.zig");
const value = @import("value.zig");
const suggest = @import("suggest.zig");
const Context = @import("Context.zig");

const Field = schema.Field;
const Slot = schema.Slot;
const Command = schema.Command;

pub const Builtins = struct {
    help: bool = false,
    version: bool = false,
    schema: bool = false,
    explain: bool = false,
    json: bool = false,
};

pub const Parsed = struct {
    command: *const Command,
    args: []Slot,
    options: []Slot,
    /// Slots for each plugin's global options.
    plugins: [][]Slot,
    builtins: Builtins = .{},
    /// First word that named no command, and its index in argv.
    unknown: ?usize = null,
    /// Set after an unknown option: a following word may be its value, so
    /// complaints about positionals would be guesses.
    uncertain: bool = false,
};

pub const root_group: Command = .{ .path = &.{} };

const Parser = struct {
    ctx: *Context,
    argv: []const []const u8,
    index: usize = 0,
    out: Parsed,
    options: []std.ArrayList([]const u8),
    plugins: [][]std.ArrayList([]const u8),
    positionals: std.ArrayList([]const u8) = .empty,

    const Target = struct { field: *const Field, values: *std.ArrayList([]const u8) };

    fn lookup(self: *Parser, name: []const u8, short: ?u8) ?Target {
        for (self.out.command.options, self.options) |*f, *v| if (matches(f, name, short)) return .{ .field = f, .values = v };
        for (self.ctx.app.plugins, self.plugins) |p, slots| {
            for (p.options, slots) |*f, *v| if (matches(f, name, short)) return .{ .field = f, .values = v };
        }
        return null;
    }

    fn matches(f: *const Field, name: []const u8, short: ?u8) bool {
        return if (short) |s| f.short == s else std.mem.eql(u8, f.long, name);
    }

    fn builtin(self: *Parser, name: []const u8) bool {
        const b = &self.out.builtins;
        if (std.mem.eql(u8, name, "help") or std.mem.eql(u8, name, "h")) {
            b.help = true;
        } else if (std.mem.eql(u8, name, "explain")) {
            b.explain = true;
        } else if (std.mem.eql(u8, name, "json")) {
            b.json = true;
        } else if (self.out.command.path.len == 0 and (std.mem.eql(u8, name, "version") or std.mem.eql(u8, name, "V"))) {
            b.version = true;
        } else if (self.out.command.path.len == 0 and std.mem.eql(u8, name, "schema")) {
            b.schema = true;
        } else return false;
        return true;
    }

    fn long(self: *Parser, body: []const u8) !void {
        const eq = std.mem.indexOfScalar(u8, body, '=');
        const name = body[0 .. eq orelse body.len];
        const inline_value: ?[]const u8 = if (eq) |i| body[i + 1 ..] else null;
        if (self.lookup(name, null)) |t| return self.take(t, inline_value, try self.print("--{s}", .{name}));
        if (std.mem.startsWith(u8, name, "no-")) {
            if (self.lookup(name[3..], null)) |t| if (t.field.kind == .flag) {
                if (inline_value != null) return self.issue(.invalid, body, "--{s} does not take a value", .{name}, "");
                return self.set(t, "false");
            };
        }
        if (inline_value == null and self.builtin(name)) return;
        self.out.uncertain = self.out.uncertain or inline_value == null;
        const near = try self.nearestOption(name);
        try self.issue(.unknown_option, try self.print("--{s}", .{name}), "Unknown option --{s}", .{name}, if (near) |n| try self.print("Did you mean --{s}?", .{n}) else "");
    }

    fn shorts(self: *Parser, body: []const u8) !void {
        for (body, 0..) |c, i| {
            const shown = try self.print("-{c}", .{c});
            if (self.lookup("", c)) |t| {
                if (t.field.kind == .flag) {
                    try self.set(t, "true");
                    continue;
                }
                const rest = body[i + 1 ..];
                return self.take(t, if (rest.len == 0) null else if (rest[0] == '=') rest[1..] else rest, shown);
            }
            if (self.builtin(&.{c})) continue;
            self.out.uncertain = true;
            return self.issue(.unknown_option, shown, "Unknown option {s}", .{shown}, "");
        }
    }

    /// Give `t` a value, consuming the next word when none is attached.
    fn take(self: *Parser, t: Target, attached: ?[]const u8, shown: []const u8) !void {
        if (t.field.kind == .flag) return self.set(t, attached orelse "true");
        if (attached) |v| return self.set(t, v);
        if (self.index < self.argv.len) {
            const next = self.argv[self.index];
            if (!isOption(next)) {
                self.index += 1;
                return self.set(t, next);
            }
            return self.issue(.missing_value, shown, "{s} needs a value: expected {s}", .{ shown, t.field.expected }, try self.print("To pass a value starting with '-', write --{s}={s}", .{ t.field.long, next }));
        }
        return self.issue(.missing_value, shown, "{s} needs a value: expected {s}", .{ shown, t.field.expected }, "");
    }

    fn set(self: *Parser, t: Target, text: []const u8) !void {
        try split(self.ctx, t.field, text, t.values);
    }

    fn word(self: *Parser, text: []const u8, at: usize, routing: *bool) !void {
        const command = self.out.command;
        if (routing.*) {
            if (self.ctx.app.child(command.path, text)) |next| {
                for (command.options, self.options) |f, v| {
                    if (v.items.len > 0) try self.issue(.unknown_option, f.long, "--{s} must come after a command that accepts it", .{f.long}, "");
                }
                self.out.command = next;
                self.options = try self.lists(next.options.len);
                return;
            }
            routing.* = false;
            if (command.run == null or (command.args.len == 0 and hasChildren(self.ctx.app, command))) self.out.unknown = at;
        }
        try self.positionals.append(self.ctx.allocator, text);
    }

    fn assignPositionals(self: *Parser) !void {
        const command = self.out.command;
        var rest = self.positionals.items;
        for (command.args, self.out.args) |f, *slot| {
            const n = if (f.kind == .list) rest.len else @min(1, rest.len);
            if (n > 0) slot.* = .{ .values = rest[0..n], .source = .argument };
            rest = rest[n..];
        }
        if (self.out.uncertain) return;
        for (rest) |extra| try self.issue(.unexpected_argument, extra, "Unexpected argument '{s}'", .{extra}, "");
    }

    fn nearestOption(self: *Parser, name: []const u8) !?[]const u8 {
        var names: std.ArrayList([]const u8) = .empty;
        for (self.out.command.options) |f| try names.append(self.ctx.allocator, f.long);
        for (self.ctx.app.plugins) |p| for (p.options) |f| try names.append(self.ctx.allocator, f.long);
        try names.appendSlice(self.ctx.allocator, &.{ "help", "explain" });
        return suggest.closest(name, names.items);
    }

    fn lists(self: *Parser, n: usize) ![]std.ArrayList([]const u8) {
        const out = try self.ctx.allocator.alloc(std.ArrayList([]const u8), n);
        @memset(out, .empty);
        return out;
    }

    fn print(self: *Parser, comptime fmt: []const u8, args: anytype) ![]const u8 {
        return std.fmt.allocPrint(self.ctx.allocator, fmt, args);
    }

    fn issue(self: *Parser, kind: Context.Issue.Kind, subject: []const u8, comptime fmt: []const u8, args: anytype, hint: []const u8) !void {
        try self.ctx.addIssue(.{ .kind = kind, .subject = subject, .message = try self.print(fmt, args), .hint = hint });
    }
};

pub fn parse(ctx: *Context, argv: []const []const u8) !Parsed {
    const root = ctx.app.find(&.{}) orelse &root_group;
    var p: Parser = .{
        .ctx = ctx,
        .argv = argv,
        .out = .{ .command = root, .args = &.{}, .options = &.{}, .plugins = &.{} },
        .options = &.{},
        .plugins = try ctx.allocator.alloc([]std.ArrayList([]const u8), ctx.app.plugins.len),
    };
    p.options = try p.lists(root.options.len);
    for (ctx.app.plugins, p.plugins) |plugin, *slots| slots.* = try p.lists(plugin.options.len);

    var routing = true;
    var literal = false;
    while (p.index < argv.len) {
        const at = p.index;
        const token = argv[at];
        p.index += 1;
        if (literal or !isOption(token)) {
            if (literal) routing = false;
            try p.word(token, at, &routing);
            // An external command owns everything after its name.
            if (p.out.unknown != null and p.out.command.path.len == 0 and ctx.app.external_commands) break;
        } else if (std.mem.eql(u8, token, "--")) {
            literal = true;
        } else if (std.mem.startsWith(u8, token, "--")) {
            try p.long(token[2..]);
        } else try p.shorts(token[1..]);
    }

    p.out.args = try ctx.allocator.alloc(Slot, p.out.command.args.len);
    @memset(p.out.args, .{});
    if (p.out.unknown == null) try p.assignPositionals();
    p.out.options = try toSlots(ctx, p.options);
    p.out.plugins = try ctx.allocator.alloc([]Slot, p.plugins.len);
    for (p.plugins, p.out.plugins) |from, *to| to.* = try toSlots(ctx, from);
    return p.out;
}

fn toSlots(ctx: *Context, from: []const std.ArrayList([]const u8)) ![]Slot {
    const out = try ctx.allocator.alloc(Slot, from.len);
    for (from, out) |list, *slot| slot.* = if (list.items.len == 0) .{} else .{ .values = list.items, .source = .argument };
    return out;
}

/// Append `text` to `into`, honoring the field's delimiter.
pub fn split(ctx: *Context, field: *const Field, text: []const u8, into: *std.ArrayList([]const u8)) !void {
    if (field.kind == .list) if (field.delimiter) |d| {
        var it = std.mem.splitScalar(u8, text, d);
        while (it.next()) |part| try into.append(ctx.allocator, part);
        return;
    };
    try into.append(ctx.allocator, text);
}

/// Fill unsupplied options from their environment variables.
pub fn applyEnvironment(ctx: *Context, fields: []const Field, slots: []Slot) !void {
    for (fields, slots) |*field, *slot| {
        const name = field.env orelse continue;
        if (slot.source != .unset) continue;
        const text = ctx.environ.get(name) orelse continue;
        if (text.len == 0) continue; // `VAR= myapp` is how a shell unsets it.
        var values: std.ArrayList([]const u8) = .empty;
        try split(ctx, field, text, &values);
        slot.* = .{ .values = values.items, .source = .env, .origin = try std.fmt.allocPrint(ctx.allocator, "${s}", .{name}) };
    }
}

const stdin_limit = 16 << 20;

/// Replace a `-` given for a `.stdin` option with everything on stdin, byte for
/// byte. Only a value typed on the command line counts.
pub fn readStdin(ctx: *Context, fields: []const Field, slots: []Slot) !void {
    for (fields, slots) |*field, *slot| {
        if (!wantsStdin(field, slot.*)) continue;
        const text = ctx.stdin().allocRemaining(ctx.allocator, .limited(stdin_limit)) catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.StreamTooLong => ctx.failWith(.{ .code = "stdin_too_large", .status = 2 }, "stdin is larger than 16 MiB, the most --{s} accepts", .{field.long}),
            error.ReadFailed => ctx.failWith(.{ .code = "stdin_failed" }, "could not read stdin for --{s}", .{field.long}),
        };
        slot.* = .{ .values = try ctx.allocator.dupe([]const u8, &.{text}), .source = .stdin, .origin = "stdin" };
    }
}

fn wantsStdin(field: *const Field, slot: Slot) bool {
    return field.stdin and slot.source == .argument and std.mem.eql(u8, slot.values[slot.values.len - 1], "-");
}

/// Required, `requires`, and `exclusive`, after every source has been asked.
pub fn checkConstraints(ctx: *Context, parsed: *const Parsed) !void {
    const a = ctx.allocator;
    const command = parsed.command;
    if (!parsed.uncertain) for (command.args, parsed.args) |f, slot| {
        if (f.required and slot.source == .unset) try ctx.addIssue(.{
            .kind = .missing,
            .subject = try std.fmt.allocPrint(a, "<{s}>", .{f.long}),
            .message = try std.fmt.allocPrint(a, "Missing argument <{s}>{s}{s}", .{ f.long, if (f.description.len > 0) ": " else "", f.description }),
        });
    };
    for (command.options, parsed.options) |f, slot| {
        if (slot.source == .unset) {
            if (!f.required or reported(ctx, f.long)) continue;
            try ctx.addIssue(.{
                .kind = .missing,
                .subject = try std.fmt.allocPrint(a, "--{s}", .{f.long}),
                .message = try std.fmt.allocPrint(a, "Missing required option --{s}: expected {s}", .{ f.long, f.expected }),
                .hint = if (f.env) |env| try std.fmt.allocPrint(a, "It can also be set with ${s}", .{env}) else "",
            });
            continue;
        }
        for (f.requires) |needed| {
            const i = indexOf(command.options, needed);
            if (parsed.options[i].source == .unset) try ctx.addIssue(.{
                .kind = .conflict,
                .subject = try std.fmt.allocPrint(a, "--{s}", .{f.long}),
                .message = try std.fmt.allocPrint(a, "--{s} only works together with --{s}", .{ f.long, command.options[i].long }),
            });
        }
    }
    var reader: ?[]const u8 = null;
    for (command.options, parsed.options) |*f, slot| {
        if (!wantsStdin(f, slot)) continue;
        if (reader) |other| try ctx.addIssue(.{
            .kind = .conflict,
            .subject = try std.fmt.allocPrint(a, "--{s}", .{f.long}),
            .message = try std.fmt.allocPrint(a, "--{s} and --{s} can't both read stdin", .{ other, f.long }),
        }) else reader = f.long;
    }
    for (command.exclusive) |set| {
        var first: ?[]const u8 = null;
        for (set) |member| {
            const i = indexOf(command.options, member);
            if (parsed.options[i].source == .unset) continue;
            const flag = command.options[i].long;
            if (first) |other| {
                try ctx.addIssue(.{
                    .kind = .conflict,
                    .subject = try std.fmt.allocPrint(a, "--{s}", .{flag}),
                    .message = try std.fmt.allocPrint(a, "--{s} and --{s} can't be used together", .{ other, flag }),
                });
            } else first = flag;
        }
    }
}

/// `--region` with its value missing should not also be "missing --region".
fn reported(ctx: *const Context, flag: []const u8) bool {
    for (ctx.issues.items) |issue| {
        if (issue.kind == .missing_value and std.mem.endsWith(u8, issue.subject, flag)) return true;
        if (issue.kind == .unknown_option and std.mem.endsWith(u8, issue.hint, "?") and
            std.mem.endsWith(u8, issue.hint[0 .. issue.hint.len - 1], flag)) return true;
    }
    return false;
}

fn indexOf(fields: []const Field, name: []const u8) usize {
    for (fields, 0..) |f, i| if (std.mem.eql(u8, f.name, name)) return i;
    unreachable; // Constraint names are checked at compile time.
}

pub fn hasChildren(app: *const schema.App, command: *const Command) bool {
    var it = app.iterate();
    while (it.next()) |c| if (schema.isChild(command.path, c.path)) return true;
    return false;
}

/// `-` is a value (stdin by convention) and `-5` is a number.
pub fn isOption(token: []const u8) bool {
    if (token.len < 2 or token[0] != '-') return false;
    if (std.ascii.isDigit(token[1]) or token[1] == '.') {
        _ = std.fmt.parseFloat(f64, token) catch return true;
        return false;
    }
    return true;
}
