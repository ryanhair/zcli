const std = @import("std");
const generate = @import("build/generate.zig");

pub const Plugin = union(enum) {
    /// `completions <bash|zsh|fish>`.
    completions,
    /// A dependency in build.zig.zon that exposes a module named "plugin".
    /// Commands import it by the same name.
    package: []const u8,
    /// The same, but only made importable. For a plugin that needs settings,
    /// which a file in `src/plugins/` supplies:
    ///
    ///     pub const plugin = @import("zcli_upgrade").with(.{ .repo = "me/app", ... });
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

/// Define a CLI from `src/commands/`. Installs the executable and adds the
/// `run` and `test` steps. The version comes from build.zig.zon.
pub fn app(b: *std.Build, options: AppOptions) App {
    const target = options.target orelse b.standardTargetOptions(.{});
    const optimize = options.optimize orelse b.standardOptimizeOption(.{});
    const zcli = b.dependencyFromBuildZig(@This(), .{ .target = target, .optimize = optimize }).module("zcli");

    const root = b.createModule(.{
        .root_source_file = b.path("src/commands.gen.zig"),
        .target = target,
        .optimize = optimize,
    });
    root.addImport("zcli", zcli);

    var plugins: std.ArrayList(generate.PluginImport) = .empty;
    for (options.plugins) |plugin| switch (plugin) {
        .completions => plugins.append(b.allocator, .{ .expr = "zcli.completions" }) catch @panic("OOM"),
        .package, .import => |name| {
            const module = b.dependency(name, .{ .target = target, .optimize = optimize }).module("plugin");
            module.addImport("zcli", zcli);
            root.addImport(name, module);
            if (plugin == .package) plugins.append(b.allocator, .{ .expr = b.fmt("@import(\"{s}\")", .{name}) }) catch @panic("OOM");
        },
    };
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

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.addModule("zcli", .{
        .root_source_file = b.path("src/zcli.zig"),
        .target = target,
        .optimize = optimize,
    });
    for ([_][]const u8{ "theme", "ui", "prompts", "progress" }) |name| {
        module.addImport(name, b.dependency(name, .{ .target = target, .optimize = optimize }).module(name));
    }
    const step = b.step("test", "Run the framework tests");
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);
    const build_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("build/generate_test.zig"),
        .target = b.graph.host,
    }) });
    step.dependOn(&b.addRunArtifact(build_tests).step);
}
