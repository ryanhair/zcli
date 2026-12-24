# failures

  return ctx.fail("no user '{s}'", .{args.name});

prints the message and exits with status 1. Give scripts something stable to
check with a code, which appears in `--json` errors:

  return ctx.failWith(.{ .code = "not_found", .status = 4 }, "no user '{s}'", .{args.name});

A plugin or library can attach a message to its own error. It is shown only if
the command passes that error on:

  return ctx.failAs(error.NotLoggedIn, .{}, "run `app login` first", .{});

Any other error exits with status 1 and prints its name. Mistakes in the user's
input exit with status 2 before execute runs, and an unknown command with 3.
