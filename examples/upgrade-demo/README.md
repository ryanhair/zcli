# upgrade-demo

An app that can replace itself with its latest GitHub release. `src/plugins/upgrade.zig` is the whole setup:

```zig
pub const plugin = @import("zcli_upgrade").with(.{
    .repo = "your-org/your-cli",
    .verification = .checksum_only,
});
```

That adds an `upgrade` command, which downloads the release for the current platform, verifies it, and swaps the binary. The repository here is a placeholder, so running it finds no release.

`.checksum_only` trusts whoever controls the repository. A real app should sign `checksums.txt` and give the public key instead, as [zcli itself does](../../projects/zcli/src/plugins/upgrade.zig). See [RELEASE-SIGNING.md](../../docs/RELEASE-SIGNING.md).

```
zig build
./zig-out/bin/upgrade-demo upgrade --help
```
