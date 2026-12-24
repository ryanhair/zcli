//! Files are commands; one table drives everything else.

const schema = @import("schema.zig");
const define = @import("define.zig");
const run_module = @import("run.zig");

pub const Context = @import("Context.zig");
pub const App = schema.App;
pub const Command = schema.Command;
pub const Field = schema.Field;
pub const Candidate = schema.Candidate;
pub const Resolved = schema.Resolved;
pub const theme = @import("theme");
pub const Progress = @import("progress");
pub const testing = @import("testing.zig");
// Libraries of their own, re-exported so an app needs one dependency.
pub const http = @import("http");
pub const process = @import("process");
pub const Paths = @import("paths");
pub const markdown = @import("markdown");
pub const ui = @import("ui");
pub const Prompts = @import("prompts");
pub const completions = @import("plugins/completions.zig");

// Called by the generated file.
pub const command = define.command;
pub const group = define.group;
pub const plugin = define.plugin;
pub const check = define.check;
pub const run = run_module.run;
/// Restore the terminal before a crash message prints.
pub const panic = ui.panic;
pub const debug = ui.debug;

test {
    _ = @import("value.zig");
    _ = @import("suggest.zig");
    _ = @import("tests.zig");
}
