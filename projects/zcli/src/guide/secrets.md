# secrets

Add `.secrets` to the plugins in build.zig. Credentials go to the macOS
Keychain, the Windows Credential Manager, or Secret Service or `pass` on Linux.

  const secrets = @import("zcli_secrets");
  pub const uses = .{secrets};

  pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
      try ctx.plugin(secrets).set("token", token);
      const found = try ctx.plugin(secrets).get("token") orelse return ctx.fail("not logged in", .{});
      defer found.deinit(); // wipes it
      use(found.bytes);
      try ctx.plugin(secrets).delete("token");
  }

Tests use a store in memory and never touch real credentials.
