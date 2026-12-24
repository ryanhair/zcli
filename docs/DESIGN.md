# How zcli works

`zcli guide` is the reference for using the framework. This page is for working on it.

## Build time

`zcli.app` in the root `build.zig` does everything an app's build needs:

1. `build/generate.zig` scans `src/commands`, `src/plugins`, and `src/theme.zig`. A file's path is its command path. Names that can't work (a file beside a directory of the same name, Windows device names, bad characters) stop the build.
2. It writes `src/commands.gen.zig`: a table of `@import`s and a `main`. The file is inside `src/` so that commands belong to one module and can use relative imports and shared types. It is left alone when nothing changed, so file watchers stay quiet.
3. The executable and the tests are built from that one module.

`src/define.zig` turns each command file into plain data at compile time: a `Command` with its fields' names, types, help, and a pointer to a function that runs it. It also checks the file, so a misspelled `meta` key or a missing `Args` is a compile error that names the file. Everything after that (parsing, help, completions, `--schema`) is ordinary runtime code over the table in `src/schema.zig`, compiled once however many commands there are.

## One invocation

`src/run.zig` has the whole sequence. The process entry point and `zcli.testing.run` both call `invoke`.

1. Expand `@file` arguments, if the app allows them.
2. Parse argv into slots, one per field, collecting every problem instead of stopping at the first.
3. Answer `--version`, `--schema`, and `--help`. No plugin has started yet, so these work even when a plugin can't.
4. Start plugins in order, giving each its own options.
5. Fill empty slots from the environment, then from plugins' `resolve` (config files).
6. Check that required values are present and that `exclusive` and `requires` hold. For `--explain`, print the values and stop.
7. Convert and validate values, then run plugins' `before`, the command, and plugins' `after`.
8. Stop plugins in reverse order and flush output.

Any error goes to `src/report.zig`, which chooses the message, the JSON form, and the exit status: 1 for a failure, 2 for bad input, 3 for an unknown command, 130 when cancelled, and 141 when the reader of a pipe went away.

## Source map

| | |
|---|---|
| `build.zig` | `zcli.app`, `zcli.docs`, and this repository's own steps |
| `build/generate.zig` | the scan and the generated file |
| `src/define.zig` | command and plugin files to table entries, with checks |
| `src/schema.zig` | the table's types |
| `src/parse.zig`, `src/value.zig` | argv, environment, constraints; text to typed values |
| `src/run.zig`, `src/report.zig` | the invocation; failures |
| `src/Context.zig`, `src/Stdio.zig` | what commands receive; the streams |
| `src/help.zig`, `src/complete.zig`, `src/suggest.zig` | help, shell completions, "did you mean" |
| `src/testing.zig`, `src/tests.zig` | `zcli.testing`; the framework's tests |
| `plugins/` | config, secrets, and upgrade, written against the public API |
| `packages/` | the terminal, HTTP, process, and testing libraries |
| `tools/docs.zig` | turns `--schema` into Markdown |

## Rules that hold everywhere

- Commands write through the context, never `std.debug.print`, and never call `std.process.exit`.
- Inherited streams are opened with `writerStreaming` and `readerStreaming`. Positional ones overwrite a shared log file ([ADR-0014](adr/0014-consistent-output-package-construction.md)).
- The environment, I/O, and allocator are passed in. Nothing reads process globals.
- A plugin runs only as compiled code in the app ([ADR-0027](adr/0027-plugins-are-compile-time.md)).

Decisions and their reasons are in [adr/](adr/). [ADR-0041](adr/0041-one-module-and-a-command-table.md) covers this design and lists the older ADRs it replaces.
