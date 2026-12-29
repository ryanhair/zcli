# structure

A command's path is its file's path:

  src/commands/deploy.zig        app deploy
  src/commands/users/create.zig  app users create
  src/commands/users/index.zig   app users (optional; describes the group, or runs)
  src/commands/index.zig         app itself, with no subcommand
  src/commands/_helper.zig       not a command, because of the `_`
  src/plugins/auth.zig           a plugin, registered automatically
  src/theme.zig                  the app's colors, as `pub const theme`

Nothing registers a command. `zig build` scans src/ and writes
src/commands.gen.zig, which holds the command table and `main`. Do not edit or
commit it. To move or delete a command, move or delete its file.

A command file:

  const std = @import("std");
  const zcli = @import("zcli");

  pub const meta = .{
      .description = "Create a user",
      .examples = &.{"users create ada --admin"},
      .aliases = &.{"new"},
      .args = .{ .name = "Login name" },
      .options = .{ .admin = .{ .short = 'a', .description = "Grant admin rights" } },
  };

  pub const Args = struct { name: []const u8 };
  pub const Options = struct { admin: bool = false };

  pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !void {
      try ctx.stdout().print("created {s} (admin: {})\n", .{ args.name, options.admin });
  }

`Args` and `Options` are both required. Write `struct {}` when empty.

Share code with an ordinary relative import: `@import("../store.zig")`.

The app itself is configured in build.zig:

  _ = zcli.app(b, .{
      .name = "app",
      .description = "Manage users",
      .plugins = &.{ .completions, .config, .secrets },
  });

`zcli.app` returns `.exe` and `.tests`. Both share `.exe.root_module`, so add
other packages there once with `addImport`. The version comes from build.zig.zon.
