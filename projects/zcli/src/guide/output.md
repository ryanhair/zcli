# output

  ctx.stdout()   results
  ctx.stderr()   everything else

Both are buffered and flushed when the command ends.

A command that returns a value gets `--json` for free. Return the data and
print it in `render`, which `--json` skips:

  const User = struct { name: []const u8, admin: bool };

  pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !User { ... }

  pub fn render(user: User, ctx: *zcli.Context) !void {
      try ctx.stdout().print("{s}\n", .{user.name});
  }

Color turns itself off when output is redirected or NO_COLOR is set:

  try zcli.theme.styled("done").success().render(ctx.stdout(), &ctx.theme);

Pass `&ctx.stderr_theme` when writing to stderr.

Also on the context:

  ctx.table().print(columns, rows)   a table fitted to the terminal
  ctx.markdown()                     styled Markdown: `var md = ctx.markdown();`,
                                     then `try md.write("**hi**", .{});`
  ctx.progress()                     spinners and progress bars, on stderr
