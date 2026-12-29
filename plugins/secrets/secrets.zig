//! Named credentials in the operating system's secure store: the macOS
//! Keychain, Windows Credential Manager, or on Linux the Secret Service or
//! `pass`. There is no plaintext fallback.
//!
//!     pub const uses = .{secrets};
//!
//!     try ctx.plugin(secrets).set("token", token);
//!     var token = try ctx.plugin(secrets).get("token") orelse return ctx.fail("not logged in", .{});
//!     defer token.deinit(); // Wipes it.
//!
//! In a test build the store is in memory, so `zig build test` can never read
//! or change a developer's real credentials. See `test_store`.

const std = @import("std");
const builtin = @import("builtin");
const zcli = @import("zcli");
const Secrets = @This();

pub const meta = .{ .name = "secrets" };

/// A retrieved credential; `deinit` wipes the plaintext.
pub const Secret = @import("Secret.zig");

const native = if (builtin.is_test) test_store else switch (builtin.os.tag) {
    .macos => @import("keychain_macos.zig"),
    .linux => @import("linux.zig"),
    .windows => @import("credential_manager_windows.zig"),
    else => |os| @compileError("zcli_secrets has no secure store for " ++ @tagName(os) ++ "; it supports macOS, Linux, and Windows"),
};
comptime {
    _ = native; // Reject an unsupported target even if nothing is stored.
}

ctx: *zcli.Context,

/// Each error carries a message for the user, shown if a command returns it.
pub const Error = error{
    /// The secret's name can't be a key: it has a NUL, `/`, or `..`, starts
    /// with `-`, or isn't UTF-8. The same rule applies on every system.
    InvalidSecretName,
    /// The app's own name breaks that rule.
    InvalidAppName,
    /// More than the store accepts: 2560 bytes on Windows, about 6 KiB with
    /// the Secret Service.
    SecretTooLarge,
    /// This system has no usable secure store.
    BackendUnavailable,
    /// The store refused.
    BackendFailure,
    OutOfMemory,
};

pub fn init(ctx: *zcli.Context) !Secrets {
    return .{ .ctx = ctx };
}

/// The secret called `name`, or null if it was never stored.
pub fn get(self: *Secrets, name: []const u8) Error!?Secret {
    try self.checkKey(name);
    const c = self.ctx;
    const bytes = native.get(c.allocator, c.io, c.environ, c.app.name, name) catch |err| return self.explain("read", err);
    return .{ .bytes = bytes orelse return null, .allocator = c.allocator };
}

/// Store `value`, replacing any earlier one. The caller still owns `value`.
pub fn set(self: *Secrets, name: []const u8, value: []const u8) Error!void {
    try self.checkKey(name);
    const c = self.ctx;
    native.set(c.allocator, c.io, c.environ, c.app.name, name, value) catch |err| return self.explain("save", err);
}

/// Remove a secret. Succeeds if there was none.
pub fn delete(self: *Secrets, name: []const u8) Error!void {
    try self.checkKey(name);
    const c = self.ctx;
    native.delete(c.allocator, c.io, c.environ, c.app.name, name) catch |err| return self.explain("remove", err);
}

fn checkKey(self: *Secrets, name: []const u8) Error!void {
    const options: zcli.Context.FailOptions = .{ .code = "invalid_secret_name" };
    if (!isKey(self.ctx.app.name)) return self.ctx.failAs(Error.InvalidAppName, options, "the app name can't be used as a credential key", .{});
    if (!isKey(name)) return self.ctx.failAs(Error.InvalidSecretName, options, "that name can't be used for a credential", .{});
}

/// `pass` makes a path of the key and the Linux helpers take it as an argument,
/// so nothing may escape the path or read as an option.
fn isKey(text: []const u8) bool {
    return std.mem.indexOfScalar(u8, text, 0) == null and
        std.mem.indexOfScalar(u8, text, '/') == null and
        std.mem.indexOf(u8, text, "..") == null and
        !std.mem.startsWith(u8, text, "-") and
        std.unicode.utf8ValidateSlice(text);
}

/// Map a backend's own errors to `Error`, with the best message available.
fn explain(self: *Secrets, verb: []const u8, cause: anyerror) Error {
    const ctx = self.ctx;
    const err: Error, const code: []const u8 = switch (cause) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SecretTooLarge => .{ error.SecretTooLarge, "secret_too_large" },
        error.SecretBackendUnavailable, error.InvalidBackendOverride, error.ServiceUnavailable => .{ error.BackendUnavailable, "no_secret_store" },
        else => .{ error.BackendFailure, "secret_store_failed" },
    };
    if (@hasDecl(native, "diagnostic")) {
        var text: std.Io.Writer.Allocating = .init(ctx.allocator);
        if (native.diagnostic(&text.writer, cause, ctx.environ) catch false)
            return ctx.failAs(err, .{ .code = code }, "{s}", .{std.mem.trimEnd(u8, text.written(), "\n")});
    }
    return switch (err) {
        error.SecretTooLarge => ctx.failAs(err, .{ .code = code }, "the credential is too large for this system's secure store", .{}),
        error.BackendUnavailable => ctx.failAs(err, .{ .code = code }, "this system has no usable secure store", .{}),
        else => ctx.failAs(err, .{ .code = code }, "could not {s} the credential: the system's secure store refused", .{verb}),
    };
}

/// The store used in test builds. It outlives a single `testing.run`, so one
/// command can log in and the next can use it; call `clear` between tests.
pub const test_store = struct {
    const gpa = std.heap.page_allocator;
    var entries: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    /// Set to make every operation fail as a real store would.
    pub var fail_with: ?anyerror = null;

    pub fn clear() void {
        entries.clearAndFree(gpa);
        fail_with = null;
    }

    fn key(service: []const u8, name: []const u8) ![]const u8 {
        return std.fmt.allocPrint(gpa, "{s}/{s}", .{ service, name });
    }
    pub fn get(a: std.mem.Allocator, _: std.Io, _: *const std.process.Environ.Map, service: []const u8, name: []const u8) anyerror!?[]const u8 {
        if (fail_with) |err| return err;
        return try a.dupe(u8, entries.get(try key(service, name)) orelse return null);
    }
    pub fn set(_: std.mem.Allocator, _: std.Io, _: *const std.process.Environ.Map, service: []const u8, name: []const u8, value: []const u8) anyerror!void {
        if (fail_with) |err| return err;
        try entries.put(gpa, try key(service, name), try gpa.dupe(u8, value));
    }
    pub fn delete(_: std.mem.Allocator, _: std.Io, _: *const std.process.Environ.Map, service: []const u8, name: []const u8) anyerror!void {
        if (fail_with) |err| return err;
        _ = entries.orderedRemove(try key(service, name));
    }
};
