# testing

Tools for testing a built command-line program. To test commands in process, without building a binary, use `zcli.testing.run`, which is part of zcli itself.

- **`zcli_testing`** runs a program and checks its output, exit status, and snapshots. It also has `HttpFixture`, a scripted HTTP server on the loopback address for code that calls an API. It needs only the standard library.
- **`zcli_testing_terminal`** runs a program in a real terminal (a PTY, or ConPTY on Windows) for prompts, hidden input, signals, and anything that draws. Assert on the bytes with `.expect`, or on the rendered screen with `.expectFrameContains`, `.expectRow`, and `.expectFrame`.

Both are modules of the zcli dependency. [`examples/testing-demo`](../../examples/testing-demo/build.zig) shows the `build.zig` for a test that runs the installed binary.

## Examples

- [`examples/snapshot_example.zig`](examples/snapshot_example.zig): subprocesses, assertions, and snapshots
- [`examples/http_fixture_example.zig`](examples/http_fixture_example.zig): `HttpFixture` with a real `zcli.http` client
- [`examples/e2e_example.zig`](examples/e2e_example.zig): an interactive script, with pipes and with a terminal

`zig build examples` runs them, and so does `zig build test`.

```zig
const terminal = @import("zcli_testing_terminal");

test "login prompts for credentials" {
    var script = terminal.InteractiveScript.init(allocator);
    _ = script
        .expect("Username:")
        .send("alice")
        .expect("Password:")
        .sendHidden("secret123")
        .expect("Login successful");
    var result = try terminal.runInteractive(
        allocator,
        std.testing.io,
        &.{ "./zig-out/bin/myapp", "login" },
        script,
        .{ .allocate_pty = true },
    );
    defer result.deinit();
    try std.testing.expect(result.success);
}
```

## API

- **Integration**: `runSubprocess(allocator, io, exe_path, args)` → `Result` (`.stdout`, `.stderr`, `.exit_code`)
- **Assertions**: `expectExitCode`, `expectExitCodeNot`, `expectContains`, `expectNotContains`, `expectEqualStrings`, `expectValidJson`, `expectStdoutEmpty`, `expectStderrEmpty`
- **Snapshots**: `expectSnapshot(...)` against golden files, with `maskDynamicContent` (UUIDs, timestamps, addresses) and `stripAnsi`; update by threading `.update = true` from a build option (`zig build test -Dupdate-snapshots`)
- **HTTP fixture**: `HttpFixture.init(allocator, io, .{ .concurrency, .max_request_body_bytes })` → `*HttpFixture`; `respondWith(.{ .status, .headers, .body })` queues a response, `baseUrl()` / `url("/path")` give the loopback URL, `try requests()` returns a snapshot of every recording (`.method`, `.target`, `.headers`, `.body`, `.body_truncated`, `.header(name)`), and `deinit()` releases the socket, the serving tasks, and every byte the fixture allocated. Once the queue runs dry, further requests get `unscripted_status` / `unscripted_body` instead of hanging
- **Terminal** (`zcli_testing_terminal`): `InteractiveScript` builder — stream steps (`.expect`, `.send`, `.sendHidden`, `.sendControl`, `.sendSignal`, `.delay`, `.withTimeout`, `.optional`) and rendered-frame steps (`.expectFrameContains(text)`, `.expectRow(index, expected)`, `.expectFrame(snapshot_name)`) — executed by `runInteractive(...)` → `InteractiveResult` (`.exit_code`, `.output`, `.success`, `.transcript`); `runInteractiveDualMode` runs the same script with and without a PTY. Frame steps poll until the rendered screen matches or the step times out (no fixed sleeps); `.expectFrame` reuses the snapshot masking/update flow (`config.snapshot_root` + `config.update_snapshots`)

## Behavior notes

- PTY allocation degrades to a skip (not a failure) on hosts without working PTYs; CI greps for the skip marker so the interactive tier can't go silently vacuous.
- Snapshot files are masked and ANSI-stripped by default (`SnapshotOptions`), so dynamic content doesn't churn goldens.
- `HttpFixture` serves plain HTTP and answers every request from one queue — it does not route on method or path; assert on `requests()` instead. Its serving tasks run concurrently with the test, so the allocator must be usable from more than one thread (`std.testing.allocator` is).

## Development

On Linux and macOS, `zig build test` runs the subprocess/PTY suite both with the
default linkage and with libc linked. `zig build test-libc` runs the latter
alone. For cross-compilation without executing foreign binaries, use
`zig build test-compile test-libc-compile -Dtarget=x86_64-linux-gnu`.
