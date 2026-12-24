pub const plugin = @import("zcli_upgrade").with(.{
    .repo = "ryanhair/zcli",
    // Key id 1638B69B8EF680FD, from docs/zcli-minisign.pub.
    .verification = .{ .minisign = "RWT9gPaOm7Y4Fm5WFqqlWRpI4FgPTIjD5UhUsaZsdKHrWYuWa9jt8ESC" },
});
