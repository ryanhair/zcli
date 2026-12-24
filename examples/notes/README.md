# notes

A tiny note keeper built with [zcli](../../README.md) — the canonical example
for **saving and loading data in a JSON file**, and for **sharing a helper
module across commands**.

```
notes add greeting "Hello, there!"
notes add todo "Buy milk"
notes list          # greeting, todo
notes show greeting # Hello, there!
notes log           # add greeting, add todo
```

Data is persisted to `notes.json` in the current directory, and every change is
also recorded in an append-only `notes.log`.

## What it demonstrates

- **`src/store.zig`** loads and saves a typed struct as JSON with `std.json`.
- **`src/log.zig`** is an append-only log that several processes can read and write at once: a shared lock to read, an exclusive lock to append, bounded reads, and repair of a half-written last record. `test/log_multiprocess_test.zig` checks it with real child processes, because a file lock belongs to a process.
- **Sharing code** is an ordinary import: commands use `@import("../store.zig")`.
- **Memory** comes from `ctx.allocator` and is freed when the command ends.
- **`src/plugins/verbose.zig`** adds a `--verbose` option to every command.
