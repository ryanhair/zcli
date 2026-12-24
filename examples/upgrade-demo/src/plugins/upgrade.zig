pub const plugin = @import("zcli_upgrade").with(.{
    .repo = "your-org/your-cli",
    // For the demo only. A real app should sign its releases and pin the key:
    //     .verification = .{ .minisign = "RWT9g..." },
    .verification = .checksum_only,
});
