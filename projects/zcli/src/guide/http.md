# http

  var client: zcli.http.Client = .init(ctx.allocator, ctx.io, .{});
  defer client.deinit();
  const response = try client.get("https://api.example.com/users/1");
  if (response.status != .ok) return ctx.fail("the server returned {d}", .{@intFromEnum(response.status)});
  const user = (try response.json(User, ctx.allocator)).value;

Also `post`, `postJson`, and `request`, which takes headers. Requests time out,
responses have a size limit, and credentials are dropped if a redirect leaves
the original site.

To run another program, without a shell:

  var runner = ctx.process();
  const result = try runner.run(.{ .search_path = "git" }, .{ .args = &.{ "status", "--short" } });
  if (!result.ok()) return ctx.fail("{s}", .{result.stderr.trimmed()});
  const text = result.stdout.trimmed();
