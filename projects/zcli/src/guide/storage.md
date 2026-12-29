# storage

`ctx.paths()` knows where files belong on each platform:

  const path = try ctx.paths().ensureFile(ctx.io, .config, &.{"settings.json"});

  .config   settings the user edits
  .data     state the app owns
  .cache    anything that can be rebuilt

`ensureFile` creates the directory, not the file. It fails when there is no home
directory instead of guessing.

Read and write typed data with the standard library:

  const cwd = std.Io.Dir.cwd();
  const bytes = try cwd.readFileAlloc(ctx.io, path, ctx.allocator, .limited(1 << 20));
  const parsed = try std.json.parseFromSlice(Settings, ctx.allocator, bytes, .{ .allocate = .alloc_always });

Memory from `ctx.allocator` lives until the command ends. Never free it. Files,
sockets, and HTTP clients still need closing.

When several processes write one file, lock it. The `notes` example in the zcli
repository has a complete append-only log.
