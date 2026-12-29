# ui

A live region repaints below lines that scroll past:

  const ui = zcli.ui;
  var app = try ctx.liveUi(.{});
  defer app.deinit();
  try app.emit("compiled {s}", .{name});
  try app.frame(try ui.row(app.arena(), .{ .gap = 1 }, &.{
      ui.widgets.spinner(.{}, tick),
      ui.text(.{}, "building"),
  }));

Build each frame from `app.arena()`, which is reset every frame. Redirected
output keeps the emitted lines and drops the live region.

A full-screen app reads input too:

  var app = try ctx.fullScreenUi(.{ .mouse = true });
  defer app.deinit();
  try app.run(ctx.io, &state, 250, view, update, null);

  fn update(state: *State, event: ?ui.Event) !ui.Flow {
      const e = event orelse return .keep; // null is the 250 ms tick
      if (e == .key and e.key == .char and e.key.char == 'q') return .quit;
      return .keep;
  }

The terminal is restored on exit, on a signal, and on a crash.
