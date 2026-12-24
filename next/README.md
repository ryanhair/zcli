# zcli rebuild prototype

An experiment: the same ideas as zcli (files are commands, plain structs are
arguments, plugins compile in) on a smaller foundation. It reuses the existing
`theme`, `ui`, `prompts`, and `progress` packages and replaces `core`.

```sh
cd next && zig build test                       # framework
cd next/examples/tasks && zig build test docs   # ported example
cd next/examples/ghauth && zig build test         # secrets + http example
cd next/packages/secrets && zig build test        # platform backends
cd next/packages/upgrade && zig build test        # download, verify, install
cd next/cli && zig build && ./zig-out/bin/zcli init myapp --zcli ..
```

## How it works

`zcli.app(b, .{ .name = "tasks" })` scans `src/` and writes
`src/commands.gen.zig`: a table of commands with ordinary relative imports,
plus `main` and a test root covering every file in `src/`. It is gitignored and
rewritten only when it changes.

`src/define.zig` turns each command file into one `schema.Command` at comptime.
Everything else (routing, parsing, help, completion, `--explain`, `--schema`)
is ordinary code reading that table.

| File | Role |
|---|---|
| `src/schema.zig` | The table's types |
| `src/define.zig` | Contract checks and typed decoding: all of the comptime |
| `src/parse.zig` | argv to raw text values, sources, constraints |
| `src/run.zig` | The lifecycle, shared by `main` and tests |
| `src/Context.zig` | What a command can reach; one type for every app |
| `build/generate.zig` | Directory scan to `commands.gen.zig` |

## Command contract

```zig
pub const meta = .{ .description = "Show a task", .args = .{ .id = "Task ID" } };
pub const Args = struct { id: u32 };
pub const Options = struct {};

pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !store.Task { ... }
pub fn render(task: store.Task, ctx: *zcli.Context) !void { ... }
```

Returning a value adds `--json` and requires `render`. Returning `void` works as
it does today. A plugin is a file whose struct is its state; commands reach it
with `ctx.plugin(Auth)` and list it in `pub const uses = .{Auth}`, which makes a
missing plugin a compile error and lets a command be tested alone.

## Packages

| Package | What it shows |
|---|---|
| `packages/config` | A plugin that supplies option values |
| `packages/docs` | A tool built only on `--schema` |
| `packages/secrets` | A plugin with native libraries, per-OS code, and subprocesses |
| `packages/upgrade` | A plugin with settings; signed self-upgrade from GitHub releases |
| `packages/process`, `packages/http`, `packages/paths` | Libraries with no framework dependency |

`secrets`, `upgrade`, `process`, `http`, and `paths` build the existing source files in place from
`../packages/core`, so nothing is duplicated; a real split would move them. A
package links its own native libraries in its own `build.zig`, and an app gets
them by importing it. In test builds `secrets` uses an in-memory store, so
tests never touch real credentials; `upgrade` likewise only talks to a server
and replaces a file that the test names.

A plugin that needs settings is listed as `.{ .import = "zcli_upgrade" }` and
configured in a file under `src/plugins/`, in plain Zig; see
`cli/src/plugins/upgrade.zig`.

A plugin method returns its own errors with `ctx.failAs(err, ...)`: the message
is shown if the command passes the error on, and dropped if the command handles
it.

## Not ported

The upgrade plugin's custom command name and notice text; TOML and YAML config;
PowerShell completion; `zcli add`/`mv`/`rm`/`dev`; stdin (`-`) options; response
files; per-command plugin config; app-wide failure policy; the Windows UTF-8
console setup.
