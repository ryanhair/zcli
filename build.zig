const std = @import("std");
const generate = @import("build/generate.zig");

pub const Plugin = union(enum) {
    /// `completions <bash|zsh|fish|powershell>`.
    completions,
    /// Option values from a JSON file. Commands reach it as `zcli_config`.
    config,
    /// Credentials in the system's secure store. Commands reach it as
    /// `zcli_secrets`.
    secrets,
    /// A dependency in build.zig.zon that exposes a module named "plugin".
    /// Commands import it by the same name.
    package: []const u8,
    /// The same, but only made importable. For a plugin that needs settings,
    /// which a file in `src/plugins/` supplies:
    ///
    ///     pub const plugin = @import("name").with(.{ ... });
    ///
    /// The bundled `zcli_upgrade` works that way and is always importable.
    import: []const u8,
};

pub const AppOptions = struct {
    name: []const u8,
    description: []const u8 = "",
    /// Plugins from `src/plugins/*.zig` are added automatically, after these.
    plugins: []const Plugin = &.{},
    /// Run `<name>-<command>` from PATH for commands the app doesn't have.
    external_commands: bool = false,
    /// Replace an `@file` argument with that file's lines. Off by default: `@`
    /// starts ordinary values too, and this reads any file the user can.
    response_files: bool = false,
    /// Leave debug information out of the binary. Defaults to the `-Dstrip` option.
    strip: ?bool = null,
    /// Default to the standard `-Dtarget` and `-Doptimize` options.
    target: ?std.Build.ResolvedTarget = null,
    optimize: ?std.builtin.OptimizeMode = null,
};

pub const App = struct {
    /// Add imports, libraries, or build options through `exe.root_module`; the
    /// tests share that module.
    exe: *std.Build.Step.Compile,
    tests: *std.Build.Step.Compile,
};

const bundled = [_][]const u8{ "zcli_config", "zcli_upgrade" };

/// Define a CLI from `src/commands/`. Installs the executable and adds the
/// `run` and `test` steps. The version comes from build.zig.zon.
pub fn app(b: *std.Build, options: AppOptions) App {
    const target = options.target orelse b.standardTargetOptions(.{});
    const optimize = options.optimize orelse b.standardOptimizeOption(.{});
    const dep = b.dependencyFromBuildZig(@This(), .{ .target = target, .optimize = optimize });
    const zcli = dep.module("zcli");

    const root = b.createModule(.{
        .root_source_file = b.path("src/commands.gen.zig"),
        .target = target,
        .optimize = optimize,
        .strip = options.strip orelse b.option(bool, "strip", "Leave debug information out of the binary"),
    });
    root.addImport("zcli", zcli);
    // Costs nothing unless imported.
    for (bundled) |name| root.addImport(name, dep.module(name));

    var plugins: std.ArrayList(generate.PluginImport) = .empty;
    for (options.plugins) |plugin| {
        const expr = switch (plugin) {
            .completions => "zcli.completions",
            .config => "@import(\"zcli_config\")",
            .secrets => blk: {
                // Links system libraries, so only for apps that ask for it.
                root.addImport("zcli_secrets", dep.module("zcli_secrets"));
                break :blk "@import(\"zcli_secrets\")";
            },
            .package, .import => |name| blk: {
                const module = b.dependency(name, .{ .target = target, .optimize = optimize }).module("plugin");
                module.addImport("zcli", zcli);
                root.addImport(name, module);
                if (plugin == .import) continue;
                break :blk b.fmt("@import(\"{s}\")", .{name});
            },
        };
        plugins.append(b.allocator, .{ .expr = expr }) catch @panic("OOM");
    }
    writeGenerated(b, .{
        .name = options.name,
        .version = readVersion(b),
        .description = options.description,
        .external_commands = options.external_commands,
        .response_files = options.response_files,
        .plugins = plugins.items,
    });

    const exe = b.addExecutable(.{ .name = options.name, .root_module = root });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    if (b.args) |args| run.addArgs(args);
    b.step("run", "Run the app").dependOn(&run.step);
    const tests = b.addTest(.{ .root_module = root });
    b.step("test", "Run every test under src/").dependOn(&b.addRunArtifact(tests).step);
    return .{ .exe = exe, .tests = tests };
}

/// Add a `docs` step that writes one Markdown page per command to
/// `zig-out/docs`.
pub fn docs(b: *std.Build, exe: *std.Build.Step.Compile) void {
    const schema = b.addRunArtifact(exe);
    schema.addArg("--schema");
    const write = b.addRunArtifact(b.dependencyFromBuildZig(@This(), .{}).artifact("zcli-docs"));
    write.addFileArg(schema.captureStdOut(.{}));
    const pages = write.addOutputDirectoryArg("docs");
    const install = b.addInstallDirectory(.{ .source_dir = pages, .install_dir = .prefix, .install_subdir = "docs" });
    b.step("docs", "Write command reference pages").dependOn(&install.step);
}

fn writeGenerated(b: *std.Build, options: generate.Options) void {
    const io = b.graph.io;
    var src = b.build_root.handle.openDir(io, "src", .{ .iterate = true }) catch fatal("src/", "directory not found");
    defer src.close(io);
    var problem: generate.Problem = undefined;
    const text = generate.render(b.allocator, io, src, options, &problem) catch |err| switch (err) {
        error.InvalidProject => fatal(b.fmt("src/{s}", .{problem.path}), problem.message),
        else => fatal("src/", @errorName(err)),
    };
    const name = "commands.gen.zig";
    // Leave an up-to-date file alone so nothing watching src/ wakes up.
    if (src.readFileAlloc(io, name, b.allocator, .limited(16 << 20))) |old| {
        if (std.mem.eql(u8, old, text)) return;
    } else |_| {}
    src.writeFile(io, .{ .sub_path = name, .data = text }) catch |err| fatal("src/" ++ name, @errorName(err));
}

fn fatal(path: []const u8, message: []const u8) noreturn {
    std.debug.print("zcli: {s}: {s}\n", .{ path, message });
    std.process.exit(1);
}

fn readVersion(b: *std.Build) []const u8 {
    const text = b.build_root.handle.readFileAlloc(b.graph.io, "build.zig.zon", b.allocator, .limited(1 << 20)) catch return "0.0.0";
    const Manifest = struct { version: []const u8 };
    const manifest = std.zon.parse.fromSliceAlloc(Manifest, b.allocator, b.allocator.dupeZ(u8, text) catch @panic("OOM"), null, .{ .ignore_unknown_fields = true }) catch
        fatal("build.zig.zon", "cannot read .version");
    return manifest.version;
}

const packages = [_][]const u8{ "theme", "ui", "prompts", "progress", "terminal", "markdown", "http", "process", "paths", "vterm", "testing" };
const examples = [_][]const u8{ "tasks", "ghauth", "oauth-device", "notes", "vault", "repostat", "ext-plugin", "options-features", "prompts-features", "testing-demo", "upgrade-demo" };

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const options = .{ .target = target, .optimize = optimize };

    const zcli = b.addModule("zcli", .{ .root_source_file = b.path("src/zcli.zig"), .target = target, .optimize = optimize });
    for ([_][]const u8{ "theme", "ui", "prompts", "progress", "markdown", "http", "process", "paths" }) |name| {
        const module = b.dependency(name, options).module(name);
        zcli.addImport(name, module);
        expose(b, name, module);
    }
    expose(b, "terminal", b.dependency("terminal", options).module("terminal"));
    // Run the built CLI and check its output, or drive it through a terminal.
    expose(b, "zcli_testing", b.dependency("testing", options).module("testing"));
    expose(b, "zcli_testing_terminal", b.dependency("testing", options).module("e2e"));

    const secrets = pluginModule(b, "zcli_secrets", "plugins/secrets/secrets.zig", zcli);
    linkSecureStore(secrets);
    _ = pluginModule(b, "zcli_config", "plugins/config/config.zig", zcli);
    _ = pluginModule(b, "zcli_upgrade", "plugins/upgrade/upgrade.zig", zcli);

    b.installArtifact(b.addExecutable(.{
        .name = "zcli-docs",
        .root_module = b.createModule(.{ .root_source_file = b.path("tools/docs.zig"), .target = b.graph.host }),
    }));

    // Tests.
    const all = b.step("test", "Run every package's tests, then the examples' and the CLI's");
    const core = b.step("test-core", "Run the framework's own tests");
    all.dependOn(core);
    core.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = zcli })).step);
    core.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("build/generate_test.zig"),
        .target = b.graph.host,
    }) })).step);

    // Zig 0.16's fuzzer doesn't compile with error tracing.
    const fuzz_root = b.createModule(.{ .root_source_file = b.path("src/zcli.zig"), .target = target, .optimize = optimize, .error_tracing = false });
    for (zcli.import_table.keys(), zcli.import_table.values()) |name, module| fuzz_root.addImport(name, module);
    b.step("fuzz", "Search for a command line that crashes the framework; pass --fuzz")
        .dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = fuzz_root, .filters = &.{"any command line"} })).step);

    const plugins = b.step("test-plugins", "Run the plugins' tests that touch no real credential store");
    all.dependOn(plugins);
    const native: ?[]const u8 = switch (target.result.os.tag) {
        .macos => "keychain_macos.zig",
        .windows => "credential_manager_windows.zig",
        else => null,
    };
    // The Linux dispatcher is portable code, so it is tested on every host.
    for ([_]?[]const u8{ "Secret.zig", "linux.zig", native }) |file| if (file) |name| {
        plugins.dependOn(testFile(b, b.fmt("plugins/secrets/{s}", .{name}), zcli, optimize));
    };
    plugins.dependOn(testFile(b, "plugins/upgrade/pipeline.zig", zcli, optimize));
    plugins.dependOn(testFile(b, "plugins/upgrade/minisign.zig", zcli, optimize));
    plugins.dependOn(testFile(b, "plugins/upgrade/upgrade_test.zig", zcli, optimize));
    // Debug builds on Windows print a stack trace for a refused connection.
    plugins.dependOn(testFile(b, "plugins/upgrade/pipeline_test.zig", zcli, .ReleaseSafe));
    b.step("test-secrets-live", "Write to and delete from this machine's real credential store")
        .dependOn(testFile(b, "plugins/secrets/live_test.zig", zcli, optimize));

    for (packages) |name| {
        const tests = b.dependency(name, options).builder.top_level_steps.get("test").?;
        const step = b.step(b.fmt("test-{s}", .{name}), b.fmt("Run the tests of packages/{s}", .{name}));
        step.dependOn(&tests.step);
        all.dependOn(step);
    }

    // The examples and the CLI depend on this package, so they build the way
    // any app does: with their own `zig build`.
    const build_examples = b.step("build-examples", "Build every example");
    for (examples) |name| {
        const dir = b.fmt("examples/{s}", .{name});
        build_examples.dependOn(zigBuild(b, dir, &.{}));
        const step = b.step(b.fmt("test-{s}", .{name}), b.fmt("Run the tests of {s}", .{dir}));
        step.dependOn(zigBuild(b, dir, &.{"test"}));
        all.dependOn(step);
    }
    const cli = b.step("test-cli", "Run the zcli command's tests");
    cli.dependOn(zigBuild(b, "projects/zcli", &.{"test"}));
    all.dependOn(cli);
    b.step("e2e", "Create, build, and test a new app with the zcli command")
        .dependOn(zigBuild(b, "projects/zcli", &.{"e2e"}));
}

fn pluginModule(b: *std.Build, name: []const u8, file: []const u8, zcli: *std.Build.Module) *std.Build.Module {
    const module = b.addModule(name, .{ .root_source_file = b.path(file), .target = zcli.resolved_target, .optimize = zcli.optimize });
    module.addImport("zcli", zcli);
    return module;
}

fn linkSecureStore(module: *std.Build.Module) void {
    switch (module.resolved_target.?.result.os.tag) {
        .macos => {
            module.linkFramework("Security", .{});
            module.linkFramework("CoreFoundation", .{});
        },
        .windows => module.linkSystemLibrary("advapi32", .{}),
        else => {},
    }
}

fn testFile(b: *std.Build, file: []const u8, zcli: *std.Build.Module, optimize: std.builtin.OptimizeMode) *std.Build.Step {
    const live = std.mem.endsWith(u8, file, "live_test.zig");
    const module = b.createModule(.{
        .root_source_file = b.path(file),
        .target = zcli.resolved_target,
        .optimize = optimize,
        // The live test reads its own environment.
        .link_libc = if (live) true else null,
    });
    module.addImport("zcli", zcli);
    if (std.mem.startsWith(u8, file, "plugins/secrets/")) linkSecureStore(module);
    const run = b.addRunArtifact(b.addTest(.{ .root_module = module }));
    if (live) run.has_side_effects = true;
    return &run.step;
}

fn zigBuild(b: *std.Build, dir: []const u8, args: []const []const u8) *std.Build.Step {
    const run = b.addSystemCommand(&.{ b.graph.zig_exe, "build" });
    run.addArgs(args);
    run.setCwd(b.path(dir));
    run.setName(b.fmt("zig build {s} ({s})", .{ if (args.len > 0) args[0] else "", dir }));
    run.has_side_effects = true;
    return &run.step;
}

fn expose(b: *std.Build, name: []const u8, module: *std.Build.Module) void {
    b.modules.put(b.graph.arena, b.dupe(name), module) catch @panic("OOM");
}
