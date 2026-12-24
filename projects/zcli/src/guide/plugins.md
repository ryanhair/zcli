# plugins

A plugin is a file in src/plugins/. The file is the plugin's state:

  const zcli = @import("zcli");
  const Verbose = @This();

  enabled: bool,

  pub const meta = .{ .name = "verbose", .options = .{ .verbose = "Say more" } };
  pub const Options = struct { verbose: bool = false }; // accepted by every command

  pub fn init(options: Options, ctx: *zcli.Context) !Verbose {
      return .{ .enabled = options.verbose };
  }

A command lists the plugins it uses, and a missing one is a compile error:

  const Verbose = @import("../plugins/verbose.zig");
  pub const uses = .{Verbose};
  // in execute:
  if (ctx.plugin(Verbose).enabled) ...

Optional functions:

  deinit(self)                          release resources
  resolve(self, ctx, command, field)    supply an option's value, as a config file does
  before(self, ctx, command)            after the input is checked, before execute
  after(self, ctx, succeeded)           when the command is done

`pub const commands = .{ .login = Login }` adds commands of its own.

Plugins from other packages go in build.zig as `.{ .package = "name" }`, where
the package exposes a module called "plugin". One that takes settings is listed
as `.{ .import = "name" }` and configured in a file:

  // src/plugins/name.zig
  pub const plugin = @import("name").with(.{ ... });
