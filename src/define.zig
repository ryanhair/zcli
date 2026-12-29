//! Turns a command file or plugin file into table entries. This is the whole
//! comptime surface: contract checks, field descriptions, and one decode/run
//! thunk per command.

const std = @import("std");
const schema = @import("schema.zig");
const value = @import("value.zig");
const Context = @import("Context.zig");

const Field = schema.Field;
const Slot = schema.Slot;

const quota = 200_000;

/// Describe the command file `M` mounted at `path` ("sprint create").
pub fn command(comptime path: []const u8, comptime M: type) schema.Command {
    @setEvalBranchQuota(quota);
    const where = "command '" ++ (if (path.len == 0) "(root)" else path) ++ "': ";
    const meta = if (@hasDecl(M, "meta")) M.meta else .{};
    checkKeys(where ++ "meta", meta, &.{ "description", "examples", "aliases", "hidden", "args", "options", "exclusive" });

    var result: schema.Command = .{
        .path = splitPath(path),
        .description = attr(meta, "description", ""),
        .examples = attr(meta, "examples", &.{}),
        .aliases = attr(meta, "aliases", &.{}),
        .hidden = attr(meta, "hidden", false),
    };
    if (!@hasDecl(M, "execute")) {
        if (@hasDecl(M, "Args") or @hasDecl(M, "Options")) @compileError(where ++ "declares Args/Options but no execute function");
        return result;
    }
    for (.{ "Args", "Options" }) |decl| {
        if (!@hasDecl(M, decl)) @compileError(where ++ "missing `pub const " ++ decl ++ " = struct {};`");
    }

    const args_meta = attr(meta, "args", .{});
    const options_meta = attr(meta, "options", .{});
    result.args = fields(where, M.Args, args_meta, .positional);
    result.options = fields(where, M.Options, options_meta, .option);
    result.exclusive = nameSets(where, M.Options, attr(meta, "exclusive", .{}));
    checkOrder(where, result.args);
    if (@hasDecl(M, "uses")) {
        for (M.uses) |P| result.uses = result.uses ++ .{plugin(P)};
    }

    const Result = ResultOf(where, M);
    result.has_result = Result != void;
    if (Result != void and !@hasDecl(M, "render"))
        @compileError(where ++ "returns a value, so it needs `pub fn render(result: " ++ @typeName(Result) ++ ", ctx: *zcli.Context) !void` for text output");

    const arg_fields = result.args;
    const option_fields = result.options;
    result.run = &struct {
        fn run(ctx: *Context, args: []const Slot, options: []const Slot, mode: schema.Mode) anyerror!void {
            const typed_args = try decode(M.Args, args_meta, arg_fields, args, .positional, ctx);
            const typed_options = try decode(M.Options, options_meta, option_fields, options, .option, ctx);
            if (typed_args == null or typed_options == null or mode == .check) return;
            const output = try M.execute(typed_args.?, typed_options.?, ctx);
            if (Result != void) {
                if (ctx.json) {
                    try std.json.Stringify.value(output, .{ .whitespace = .indent_2 }, ctx.stdout());
                    try ctx.stdout().writeByte('\n');
                } else try M.render(output, ctx);
            }
        }
    }.run;
    return result;
}

/// A directory with no index.zig.
pub fn group(comptime path: []const u8) schema.Command {
    return .{ .path = splitPath(path) };
}

/// Describe the plugin file `P`. The file is the plugin's state struct:
///
///     options: Options,
///     pub const Options = struct { profile: []const u8 = "default" };
///     pub fn init(options: Options, ctx: *zcli.Context) !@This()
///
/// A file may instead hold `pub const plugin = <type>`, usually a type
/// returned by a package's `with(settings)`.
///
/// A plugin without `Options` has `init(ctx)`. Add any of `deinit`, `resolve`, `before`, `after`, `commands`, `meta`.
pub fn plugin(comptime File: type) schema.Plugin {
    const P = if (@hasDecl(File, "plugin")) File.plugin else File;
    @setEvalBranchQuota(quota);
    const where = "plugin '" ++ @typeName(P) ++ "': ";
    const meta = if (@hasDecl(P, "meta")) P.meta else .{};
    checkKeys(where ++ "meta", meta, &.{ "name", "options" });
    const Options = if (@hasDecl(P, "Options")) P.Options else struct {};
    const options_meta = attr(meta, "options", .{});
    const option_fields = fields(where, Options, options_meta, .option);

    for (option_fields) |f| if (f.stdin) @compileError(where ++ "options." ++ f.name ++ ".stdin: stdin belongs to the command");

    var commands: []const schema.Command = &.{};
    if (@hasDecl(P, "commands")) {
        for (@typeInfo(@TypeOf(P.commands)).@"struct".fields) |f| {
            commands = commands ++ .{command(f.name, @field(P.commands, f.name))};
        }
    }

    const Thunks = struct {
        fn init(ctx: *Context, options: []const Slot) anyerror!?*anyopaque {
            const typed = try decode(Options, options_meta, option_fields, options, .option, ctx) orelse return null;
            const self = try ctx.allocator.create(P);
            self.* = if (!@hasDecl(P, "init")) .{} else if (@hasDecl(P, "Options")) try P.init(typed, ctx) else try P.init(ctx);
            return self;
        }
        fn deinit(self: *anyopaque) void {
            P.deinit(@ptrCast(@alignCast(self)));
        }
        fn resolve(self: *anyopaque, ctx: *Context, c: *const schema.Command, f: *const Field) anyerror!?schema.Resolved {
            return P.resolve(@ptrCast(@alignCast(self)), ctx, c, f);
        }
        fn before(self: *anyopaque, ctx: *Context, c: *const schema.Command) anyerror!void {
            return P.before(@ptrCast(@alignCast(self)), ctx, c);
        }
        fn after(self: *anyopaque, ctx: *Context, succeeded: bool) anyerror!void {
            return P.after(@ptrCast(@alignCast(self)), ctx, succeeded);
        }
    };
    return .{
        .id = schema.typeId(P),
        .name = attr(meta, "name", @typeName(P)),
        .options = option_fields,
        .commands = commands,
        .init = &Thunks.init,
        .deinit = if (@hasDecl(P, "deinit")) &Thunks.deinit else null,
        .resolve = if (@hasDecl(P, "resolve")) &Thunks.resolve else null,
        .before = if (@hasDecl(P, "before")) &Thunks.before else null,
        .after = if (@hasDecl(P, "after")) &Thunks.after else null,
    };
}

/// Whole-table checks: things no single file can see.
pub fn check(comptime app: schema.App) void {
    @setEvalBranchQuota(quota + 2_000 * app.commands.len * (app.commands.len + 1));
    var it = app.iterate();
    while (it.next()) |c| {
        const shown = joinPath(c.path);
        for (c.uses) |used| {
            for (app.plugins) |p| {
                if (p.id == used.id) break;
            } else @compileError("command '" ++ shown ++ "' uses plugin '" ++ used.name ++ "', which is not in this app's plugin list");
        }
        for (app.plugins) |p| for (p.options) |g| for (c.options) |o| {
            if (std.mem.eql(u8, g.long, o.long)) @compileError("command '" ++ shown ++ "': option --" ++ o.long ++ " is already a global option of plugin '" ++ p.name ++ "'");
        };
        if (c.path.len == 0) continue;
        const parent = c.path[0 .. c.path.len - 1];
        for ([_][]const u8{c.name()} ++ c.aliases) |spelling| {
            var count: usize = 0;
            var others = app.iterate();
            while (others.next()) |other| {
                if (!schema.isChild(parent, other.path)) continue;
                for ([_][]const u8{other.name()} ++ other.aliases) |s| {
                    if (std.mem.eql(u8, s, spelling)) count += 1;
                }
            }
            if (count > 1) @compileError("command '" ++ shown ++ "': the name or alias '" ++ spelling ++ "' is used more than once");
        }
    }
}

const Position = enum { positional, option };

const field_keys = [_][]const u8{ "description", "validate", "complete", "secret" };
const option_keys = field_keys ++ [_][]const u8{ "short", "name", "env", "delimiter", "requires", "no_config", "stdin" };

fn fields(comptime where: []const u8, comptime T: type, comptime meta: anytype, comptime position: Position) []const Field {
    const what = if (position == .option) "options" else "args";
    for (@typeInfo(@TypeOf(meta)).@"struct".fields) |f| {
        if (!@hasField(T, f.name)) @compileError(where ++ "meta." ++ what ++ "." ++ f.name ++ " does not match any field");
    }
    var out: []const Field = &.{};
    for (@typeInfo(T).@"struct".fields) |f| {
        const E = value.Element(f.type);
        const label = where ++ what ++ "." ++ f.name;
        if (value.unsupported(E)) |why| @compileError(label ++ " has unsupported type " ++ @typeName(f.type) ++ ": " ++ why);
        const m = fieldMeta(meta, f.name);
        checkKeys(label, m, if (position == .option) &option_keys else &field_keys);
        const list = value.isList(f.type);
        const optional = @typeInfo(f.type) == .optional;
        const has_default = f.default_value_ptr != null;
        const is_flag = position == .option and E == bool and !list;
        const long = attr(m, "name", value.dashed(f.name));
        if (is_flag and std.mem.startsWith(u8, long, "no-")) @compileError(label ++ ": name the positive form; --no-<name> is automatic");
        if (std.mem.eql(u8, long, "help")) @compileError(label ++ ": --help is reserved");
        const short: ?u8 = attr(m, "short", null);
        for (out) |other| {
            if (std.mem.eql(u8, other.long, long)) @compileError(label ++ ": --" ++ long ++ " is declared twice");
            if (short != null and other.short == short) @compileError(label ++ ": -" ++ .{short.?} ++ " is declared twice");
        }
        if (short == 'h') @compileError(label ++ ": -h is reserved for --help");
        const stdin = attr(m, "stdin", false);
        if (stdin and (E != []const u8 or list)) @compileError(label ++ ".stdin: only a single text value can be read from stdin");
        var requires: []const []const u8 = &.{};
        for (attr(m, "requires", .{})) |r| requires = requires ++ .{optionName(label ++ ".requires", T, r)};
        out = out ++ .{Field{
            .name = f.name,
            .long = long,
            .short = short,
            .description = attr(m, "description", ""),
            .kind = if (list) .list else if (is_flag) .flag else .value,
            .required = !optional and !has_default and !list and !is_flag,
            .expected = value.expected(E),
            .default = if (f.defaultValue()) |d| value.renderDefault(f.type, d) else null,
            .choices = value.choices(E),
            .env = attr(m, "env", null),
            .delimiter = attr(m, "delimiter", null),
            .stdin = stdin,
            .requires = requires,
            .secret = attr(m, "secret", false),
            .no_config = attr(m, "no_config", false),
            .complete = completion(label, m),
        }};
    }
    return out;
}

fn completion(comptime label: []const u8, comptime m: anytype) schema.Complete {
    if (!@hasField(@TypeOf(m), "complete")) return .none;
    if (@TypeOf(m.complete) == @TypeOf(.literal)) return switch (m.complete) {
        .file => .file,
        .dir => .dir,
        else => @compileError(label ++ ".complete: expected .file, .dir, or a function"),
    };
    return .{ .hook = struct {
        fn hook(ctx: *Context, partial: []const u8) anyerror![]const schema.Candidate {
            return m.complete(ctx, partial);
        }
    }.hook };
}

/// Convert raw slots to `T`, recording a problem for every bad field. Returns
/// null if any field was unusable.
fn decode(
    comptime T: type,
    comptime meta: anytype,
    comptime table: []const Field,
    slots: []const Slot,
    comptime position: Position,
    ctx: *Context,
) error{OutOfMemory}!?T {
    @setEvalBranchQuota(quota);
    var out: T = undefined;
    var ok = true;
    inline for (@typeInfo(T).@"struct".fields, 0..) |f, i| {
        const E = value.Element(f.type);
        const slot = slots[i];
        const field = &table[i];
        const m = comptime fieldMeta(meta, f.name);
        var field_ok = true;
        defer ok = ok and field_ok;
        if (slot.values.len == 0) {
            if (comptime f.defaultValue()) |d| {
                @field(out, f.name) = d;
            } else if (comptime @typeInfo(f.type) == .optional) {
                @field(out, f.name) = null;
            } else if (comptime value.isList(f.type)) {
                @field(out, f.name) = &.{};
            } else if (comptime E == bool and position == .option) {
                @field(out, f.name) = false;
            } else field_ok = false; // Missing and required: already reported.
        } else if (comptime value.isList(f.type)) {
            const items = try ctx.allocator.alloc(E, slot.values.len);
            for (slot.values, items) |text, *item| {
                item.* = value.parse(E, text) catch {
                    try ctx.invalidValue(field, position == .option, slot, text, null);
                    field_ok = false;
                    continue;
                };
            }
            @field(out, f.name) = items;
        } else {
            const text = slot.values[slot.values.len - 1];
            if (value.parse(E, text)) |v| {
                @field(out, f.name) = v;
            } else |_| {
                try ctx.invalidValue(field, position == .option, slot, text, null);
                field_ok = false;
            }
        }
        if (comptime @hasField(@TypeOf(m), "validate")) {
            if (field_ok) {
                const present = if (comptime @typeInfo(f.type) == .optional) @field(out, f.name) != null else true;
                if (present) {
                    const v = if (comptime @typeInfo(f.type) == .optional) @field(out, f.name).? else @field(out, f.name);
                    if (m.validate(v)) |reason| {
                        const text = if (slot.values.len > 0) slot.values[slot.values.len - 1] else field.default orelse "";
                        try ctx.invalidValue(field, position == .option, slot, text, reason);
                        field_ok = false;
                    }
                }
            }
        }
    }
    return if (ok) out else null;
}

fn ResultOf(comptime where: []const u8, comptime M: type) type {
    const info = @typeInfo(@TypeOf(M.execute)).@"fn";
    const signature = "`pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !Result`";
    if (info.params.len != 3 or info.params[0].type != M.Args or info.params[1].type != M.Options or info.params[2].type != *Context)
        @compileError(where ++ "execute must be " ++ signature);
    return switch (@typeInfo(info.return_type.?)) {
        .error_union => |e| e.payload,
        else => info.return_type.?,
    };
}

fn checkOrder(comptime where: []const u8, comptime args: []const Field) void {
    for (args, 0..) |arg, i| {
        if (arg.kind == .list and i + 1 != args.len) @compileError(where ++ "args." ++ arg.name ++ " takes the remaining arguments, so it must be last");
        if (i > 0 and arg.required and !args[i - 1].required) @compileError(where ++ "args." ++ arg.name ++ " is required but follows an optional argument");
    }
}

fn nameSets(comptime where: []const u8, comptime Options: type, comptime sets: anytype) []const []const []const u8 {
    var out: []const []const []const u8 = &.{};
    for (sets) |set| {
        var names: []const []const u8 = &.{};
        for (set) |member| names = names ++ .{optionName(where ++ "meta.exclusive", Options, member)};
        out = out ++ .{names};
    }
    return out;
}

fn optionName(comptime where: []const u8, comptime Options: type, comptime literal: @TypeOf(.literal)) []const u8 {
    if (!@hasField(Options, @tagName(literal))) @compileError(where ++ ": no option field named '" ++ @tagName(literal) ++ "'");
    return @tagName(literal);
}

/// Field metadata, accepting a bare string as shorthand for a description.
fn fieldMeta(comptime meta: anytype, comptime name: []const u8) if (!@hasField(@TypeOf(meta), name))
    struct {}
else if (@typeInfo(@TypeOf(@field(meta, name))) == .@"struct")
    @TypeOf(@field(meta, name))
else
    struct { description: []const u8 } {
    if (!@hasField(@TypeOf(meta), name)) return .{};
    if (@typeInfo(@TypeOf(@field(meta, name))) == .@"struct") return @field(meta, name);
    return .{ .description = @field(meta, name) };
}

fn attr(comptime meta: anytype, comptime name: []const u8, comptime default: anytype) if (@hasField(@TypeOf(meta), name)) @TypeOf(@field(meta, name)) else @TypeOf(default) {
    return if (@hasField(@TypeOf(meta), name)) @field(meta, name) else default;
}

fn checkKeys(comptime where: []const u8, comptime meta: anytype, comptime allowed: []const []const u8) void {
    for (@typeInfo(@TypeOf(meta)).@"struct".fields) |f| {
        for (allowed) |key| {
            if (std.mem.eql(u8, key, f.name)) break;
        } else {
            var list: []const u8 = "";
            for (allowed, 0..) |key, i| list = list ++ (if (i > 0) ", " else "") ++ key;
            @compileError(where ++ ": unknown key '" ++ f.name ++ "' (expected " ++ list ++ ")");
        }
    }
}

fn splitPath(comptime path: []const u8) []const []const u8 {
    if (path.len == 0) return &.{};
    var parts: []const []const u8 = &.{};
    var it = std.mem.splitScalar(u8, path, ' ');
    while (it.next()) |part| parts = parts ++ .{part};
    return parts;
}

fn joinPath(comptime path: []const []const u8) []const u8 {
    var out: []const u8 = "";
    for (path, 0..) |part, i| out = out ++ (if (i > 0) " " else "") ++ part;
    return out;
}
