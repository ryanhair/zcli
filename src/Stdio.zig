//! The process's standard streams, replaceable for tests. Must be initialized
//! in place: the writers point into the buffers beside them.

const std = @import("std");
const Stdio = @This();

out_file: std.Io.File.Writer = undefined,
err_file: std.Io.File.Writer = undefined,
in_file: std.Io.File.Reader = undefined,
out_buf: [4096]u8 = undefined,
err_buf: [4096]u8 = undefined,
in_buf: [4096]u8 = undefined,
stdout: *std.Io.Writer,
stderr: *std.Io.Writer,
stdin: *std.Io.Reader,
/// In-memory streams: never a terminal, whatever the process descriptors say.
captured: bool,

/// Streaming, never positional: an inherited stdout can be a regular file
/// whose offset is shared with other processes (`cmd >>log`).
pub fn initProcess(self: *Stdio, io: std.Io) void {
    self.* = .{ .stdout = undefined, .stderr = undefined, .stdin = undefined, .captured = false };
    self.out_file = std.Io.File.stdout().writerStreaming(io, &self.out_buf);
    self.err_file = std.Io.File.stderr().writerStreaming(io, &self.err_buf);
    self.in_file = std.Io.File.stdin().readerStreaming(io, &self.in_buf);
    self.stdout = &self.out_file.interface;
    self.stderr = &self.err_file.interface;
    self.stdin = &self.in_file.interface;
}

pub fn initCaptured(self: *Stdio, stdout: *std.Io.Writer, stderr: *std.Io.Writer, stdin: *std.Io.Reader) void {
    self.* = .{ .stdout = stdout, .stderr = stderr, .stdin = stdin, .captured = true };
}

/// The reader on the other end of stdout went away (`myapp | head`).
pub fn brokenPipe(self: *const Stdio) bool {
    if (self.captured) return false;
    return if (self.out_file.err) |err| err == error.BrokenPipe else false;
}
