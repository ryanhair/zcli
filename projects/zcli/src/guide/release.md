# release

  zcli gh add workflow release   builds binaries when a version tag is pushed
  zcli release minor             bumps the version, tags it, and pushes

To let the app upgrade itself from those releases, add src/plugins/upgrade.zig:

  pub const plugin = @import("zcli_upgrade").with(.{
      .repo = "me/app",
      .verification = .{ .minisign = "RWT..." },
  });

That adds an `upgrade` command. It installs a release only if checksums.txt is
signed with that key, so keep the private half off the build machine.
`.verification = .checksum_only` skips the signature and trusts whoever
controls the repository.
