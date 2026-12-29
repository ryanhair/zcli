# prompts

  const p = ctx.prompts();
  const name = try p.text(.{ .message = "Name:" });
  const ok = try p.confirm(.{ .message = "Proceed?", .default = true });
  const index = try p.select(.{ .message = "Pick one:", .choices = &.{ "a", "b" } });
  const token = try p.password(.{ .message = "Token:" });

There are also `multiSelect`, `number`, `editor`, and `edit`.

When input or output is redirected, prompts read plain lines from stdin, so a
script can answer them. To insist on a terminal, call `try
p.requireInteractive()` first. Always offer an option for the same value, so the
command can run unattended.
