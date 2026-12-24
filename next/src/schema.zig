//! The command table: plain data describing a whole CLI.
//!
//! `define.zig` produces it at comptime from command files. Everything else —
//! routing, parsing, help, completion, `--schema`, docs — is ordinary runtime
//! code reading these structs, so none of it is re-instantiated per command.

const std = @import("std");
const Context = @import("Context.zig");

/// How a field consumes command-line tokens.
pub const Kind = enum { flag, value, list };

/// Where a field's final value came from, lowest precedence last.
pub const Source = enum { argument, stdin, env, config, default, unset };

pub const Candidate = struct {
    value: []const u8,
    description: []const u8 = "",
};

pub const CompleteFn = *const fn (ctx: *Context, partial: []const u8) anyerror![]const Candidate;

pub const Complete = union(enum) { none, file, dir, hook: CompleteFn };

/// One positional argument or option.
pub const Field = struct {
    name: []const u8,
    /// Long flag without dashes; for positionals, the display name.
    long: []const u8,
    short: ?u8 = null,
    description: []const u8 = "",
    kind: Kind,
    required: bool,
    /// What a valid value looks like, phrased to follow "expected".
    expected: []const u8,
    /// Rendered default, or null when there is nothing worth showing.
    default: ?[]const u8 = null,
    choices: []const []const u8 = &.{},
    env: ?[]const u8 = null,
    delimiter: ?u8 = null,
    /// `-` on the command line means "read this value from stdin".
    stdin: bool = false,
    /// Field names that must also be supplied when this one is.
    requires: []const []const u8 = &.{},
    /// Never print this value (diagnostics, `--explain`).
    secret: bool = false,
    /// Never fill this from a config source.
    no_config: bool = false,
    complete: Complete = .none,
};

pub const Mode = enum { execute, check };

pub const Command = struct {
    /// Path components; empty for the root command.
    path: []const []const u8,
    description: []const u8 = "",
    examples: []const []const u8 = &.{},
    /// Alternative names for the last path component.
    aliases: []const []const u8 = &.{},
    hidden: bool = false,
    args: []const Field = &.{},
    options: []const Field = &.{},
    /// Sets of option names of which at most one may be supplied.
    exclusive: []const []const []const u8 = &.{},
    /// The command returns a value, so `--json` is available.
    has_result: bool = false,
    /// Plugins this command reads through `ctx.plugin(T)`.
    uses: []const Plugin = &.{},
    /// Decode the raw slots into the command's own structs, then execute.
    /// Null for a group.
    run: ?*const fn (ctx: *Context, args: []const Slot, options: []const Slot, mode: Mode) anyerror!void = null,

    pub fn name(self: Command) []const u8 {
        return if (self.path.len == 0) "" else self.path[self.path.len - 1];
    }
};

/// The raw, still-textual value of one field.
pub const Slot = struct {
    values: []const []const u8 = &.{},
    source: Source = .unset,
    /// Environment variable name or config file location, for messages.
    origin: []const u8 = "",
};

/// What a config-like plugin returns to fill a field.
pub const Resolved = struct {
    values: []const []const u8,
    origin: []const u8,
};

pub const TypeId = *const u8;

/// A stable identity for `T`, comparable at comptime and runtime.
pub fn typeId(comptime T: type) TypeId {
    return &(struct {
        const Owner = T;
        var id: u8 = 0;
    }).id;
}

pub const Plugin = struct {
    id: TypeId,
    name: []const u8,
    /// Options accepted by every command.
    options: []const Field = &.{},
    commands: []const Command = &.{},
    /// Allocate and initialize the plugin; null when its options were invalid.
    init: *const fn (ctx: *Context, options: []const Slot) anyerror!?*anyopaque,
    deinit: ?*const fn (self: *anyopaque) void = null,
    resolve: ?*const fn (self: *anyopaque, ctx: *Context, command: *const Command, field: *const Field) anyerror!?Resolved = null,
    before: ?*const fn (self: *anyopaque, ctx: *Context, command: *const Command) anyerror!void = null,
    after: ?*const fn (self: *anyopaque, ctx: *Context, succeeded: bool) anyerror!void = null,
};

pub const App = struct {
    name: []const u8,
    version: []const u8 = "0.0.0",
    description: []const u8 = "",
    commands: []const Command,
    plugins: []const Plugin = &.{},
    /// Run `<app>-<name>` from PATH when `<name>` is not a built-in command.
    external_commands: bool = false,
    /// Replace `@file` arguments with the lines of that file.
    response_files: bool = false,

    /// Iterate file commands, then plugin commands.
    pub fn iterate(self: *const App) Iterator {
        return .{ .app = self };
    }

    pub const Iterator = struct {
        app: *const App,
        list: usize = 0,
        index: usize = 0,

        pub fn next(self: *Iterator) ?*const Command {
            while (self.list <= self.app.plugins.len) {
                const commands = if (self.list == 0) self.app.commands else self.app.plugins[self.list - 1].commands;
                if (self.index < commands.len) {
                    defer self.index += 1;
                    return &commands[self.index];
                }
                self.list += 1;
                self.index = 0;
            }
            return null;
        }
    };

    pub fn find(self: *const App, path: []const []const u8) ?*const Command {
        var it = self.iterate();
        while (it.next()) |command| if (pathEql(command.path, path)) return command;
        return null;
    }

    /// The direct child of `parent` called `token`, by name or alias.
    pub fn child(self: *const App, parent: []const []const u8, token: []const u8) ?*const Command {
        var it = self.iterate();
        while (it.next()) |command| {
            if (!isChild(parent, command.path)) continue;
            if (std.mem.eql(u8, command.name(), token)) return command;
            for (command.aliases) |alias| if (std.mem.eql(u8, alias, token)) return command;
        }
        return null;
    }
};

pub fn isChild(parent: []const []const u8, path: []const []const u8) bool {
    return path.len == parent.len + 1 and pathEql(parent, path[0..parent.len]);
}

pub fn pathEql(a: []const []const u8, b: []const []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (!std.mem.eql(u8, x, y)) return false;
    return true;
}
