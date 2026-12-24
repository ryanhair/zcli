# One module and a command table

Status: accepted

The first framework compiled every command as its own Zig module and generated a registry type specialized for them. Three costs followed. Sharing a helper meant registering it in `build.zig`, because a file can belong to only one module. `context` was `anytype` or a generated type, so editors couldn't complete it. And routing, help, and parsing were compiled again for each command, which made builds slower and errors hard to read.

## Decision

- Commands belong to one module, rooted at a generated file inside `src/`. Relative imports work everywhere.
- Each command file becomes a value in a table. One runtime parser and one help printer read it.
- `zcli.Context` is one concrete type. Plugin state is reached with `ctx.plugin(T)`, and a command declares `uses` so a missing plugin is still a compile error.
- A plugin is a file whose struct is its state. Four optional functions (`resolve`, `before`, `after`, `deinit`) replace the older set of hooks.
- `zcli.app` replaces the executable, registry, and test wiring in `build.zig`.
- A command that returns a value gets `--json`.
- Tests always go through argv, so there is one in-process test function.

## Dropped

- TOML and YAML config files, HTML and man page output, and per-command plugin settings.
- An app-wide failure policy. A command sets its own status and code with `ctx.failWith`.
- The commands that edited or moved source: `zcli mv`, `rm`, `tree`, and `add arg`, `option`, `group`, and `plugin`. Editing the file is now as short.
- The `init` wizard.

## Consequences

Every app has to be rewritten to the new API. The value of a field is parsed at run time from the table, so the cost of parsing is small but no longer specialized per command.

This replaces ADRs 0005, 0006, 0007, 0028, 0030, 0031, 0036, and 0040.
