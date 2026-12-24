# testing-demo

A one-command app, `greeter`, tested at every level:

- `src/commands/greet.zig` tests the command with `zcli.testing.run`, from argv to exit status.
- `src/greeting.zig` is a helper with its own `test` blocks. `zig build test` finds them without any setup.
- `test/integration_test.zig` runs the built program with `zcli_testing`, checking exit statuses and comparing output to snapshots. `build.zig` adds it to the `test` step.

```
zig build test
```

More in [packages/testing](../../packages/testing/README.md).
