# testing

`zig build test` runs every `test` block under src/.

  test "creates a user" {
      const result = try zcli.testing.run(@This(), .{ .argv = &.{ "ada", "--admin" } });
      defer result.deinit();
      try std.testing.expectEqualStrings("created ada (admin: true)\n", result.stdout);
      try std.testing.expectEqual(0, result.status);
  }

`run` takes `.argv`, `.stdin`, and `.env`, and goes through the same parsing and
plugins as the real program. The environment is empty unless set. Pass a
`*const zcli.App` in place of `@This()` to test several commands together.

Files are real: a command that writes to the current directory does so in tests
too.

To test the built program itself, or one that draws on a terminal, use the
`zcli_testing` and `zcli_testing_terminal` modules of the zcli dependency.
