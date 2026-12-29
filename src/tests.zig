const std = @import("std");
const zcli = @import("zcli.zig");
const run = zcli.testing.run;
const testing = std.testing;

const Duration = struct {
    seconds: u32,
    pub const hint = "30s or 5m";
    pub fn parse(text: []const u8) !Duration {
        if (text.len < 2) return error.InvalidDuration;
        const n = try std.fmt.parseInt(u32, text[0 .. text.len - 1], 10);
        return .{ .seconds = switch (text[text.len - 1]) {
            's' => n,
            'm' => n * 60,
            else => return error.InvalidDuration,
        } };
    }
    pub fn format(self: Duration, w: *std.Io.Writer) !void {
        try w.print("{d}s", .{self.seconds});
    }
};

const deploy = struct {
    pub const meta = .{
        .description = "Deploy a service",
        .examples = &.{"deploy api --region us"},
        .args = .{ .service = "Service to deploy" },
        .options = .{
            .region = .{ .short = 'r', .env = "REGION", .description = "Target region" },
            .replicas = .{ .validate = checkReplicas },
            .zone = .{ .short = 'z', .env = "ZONES", .delimiter = ',' },
            .token = .{ .secret = true, .env = "TOKEN" },
            .format = .{ .requires = .{.output} },
        },
        .exclusive = .{.{ .quiet, .verbose }},
    };
    pub const Args = struct { service: []const u8 };
    pub const Options = struct {
        region: []const u8,
        replicas: u8 = 1,
        zone: []const enum { primary, canary_two } = &.{},
        timeout: Duration = .{ .seconds = 30 },
        token: ?[]const u8 = null,
        quiet: bool = false,
        verbose: bool = false,
        color: bool = true,
        output: ?[]const u8 = null,
        format: ?[]const u8 = null,
    };
    const Result = struct { service: []const u8, region: []const u8, replicas: u8, zones: usize, seconds: u32, color: bool, verbose: bool };
    fn checkReplicas(n: u8) ?[]const u8 {
        return if (n == 0) "must be at least 1" else null;
    }
    pub fn execute(args: Args, o: Options, _: *zcli.Context) !Result {
        return .{ .service = args.service, .region = o.region, .replicas = o.replicas, .zones = o.zone.len, .seconds = o.timeout.seconds, .color = o.color, .verbose = o.verbose };
    }
    pub fn render(r: Result, ctx: *zcli.Context) !void {
        try ctx.stdout().print("{s} {s} x{d} zones={d} {d}s color={} verbose={}\n", .{ r.service, r.region, r.replicas, r.zones, r.seconds, r.color, r.verbose });
    }
};

const greet = struct {
    pub const meta = .{ .aliases = &.{"hi"}, .args = .{ .names = .{ .complete = names } } };
    pub const Args = struct { names: []const []const u8 };
    pub const Options = struct {};
    fn names(_: *zcli.Context, _: []const u8) ![]const zcli.Candidate {
        return &.{ .{ .value = "ada", .description = "Lovelace" }, .{ .value = "bob" } };
    }
    pub fn execute(args: Args, _: Options, ctx: *zcli.Context) !void {
        if (args.names.len == 0) return ctx.failWith(.{ .code = "nobody", .status = 4 }, "nobody to greet", .{});
        for (args.names) |n| try ctx.stdout().print("hi {s}\n", .{n});
    }
};

const Config = struct {
    path: []const u8,
    log: *std.ArrayList(u8),
    var events: std.ArrayList(u8) = .empty;
    pub const meta = .{ .name = "config", .options = .{ .config = "Config file" } };
    pub const Options = struct { config: []const u8 = "none" };
    pub fn init(o: Options, _: *zcli.Context) !Config {
        return .{ .path = o.config, .log = &events };
    }
    pub fn resolve(self: *Config, _: *zcli.Context, _: *const zcli.Command, field: *const zcli.Field) !?zcli.Resolved {
        if (!std.mem.eql(u8, field.name, self.path)) return null;
        return .{ .values = &.{"7"}, .origin = "test.json" };
    }
    pub fn before(self: *Config, _: *zcli.Context, _: *const zcli.Command) !void {
        try self.log.append(testing.allocator, 'b');
    }
    pub fn after(self: *Config, _: *zcli.Context, ok: bool) !void {
        try self.log.append(testing.allocator, if (ok) 'a' else 'f');
    }
    pub fn deinit(self: *Config) void {
        self.log.append(testing.allocator, 'd') catch {};
    }
};

const whoami = struct {
    pub const uses = .{Config};
    pub const Args = struct {};
    pub const Options = struct {};
    pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
        try ctx.stdout().print("{s}\n", .{ctx.plugin(Config).path});
    }
};

const app: zcli.App = .{
    .name = "demo",
    .version = "1.2.3",
    .commands = &.{ zcli.command("deploy", deploy), zcli.command("greet", greet), zcli.group("db"), zcli.command("db whoami", whoami) },
    .plugins = &.{ zcli.plugin(Config), zcli.plugin(zcli.completions) },
};
comptime {
    zcli.check(app);
}

fn expectRun(options: zcli.testing.RunOptions, status: u8, stdout: []const u8, stderr: []const u8) !void {
    defer Config.events.clearAndFree(testing.allocator);
    const r = try run(&app, options);
    defer r.deinit();
    try testing.expectEqualStrings(stderr, r.stderr);
    try testing.expectEqualStrings(stdout, r.stdout);
    try testing.expectEqual(status, r.status);
}

fn expectContains(options: zcli.testing.RunOptions, status: u8, wants: []const []const u8) !void {
    defer Config.events.clearAndFree(testing.allocator);
    const r = try run(&app, options);
    defer r.deinit();
    for (wants) |want| {
        if (std.mem.indexOf(u8, r.stdout, want) == null and std.mem.indexOf(u8, r.stderr, want) == null) {
            std.debug.print("missing: {s}\nstdout:\n{s}\nstderr:\n{s}\n", .{ want, r.stdout, r.stderr });
            return error.TestUnexpectedResult;
        }
    }
    try testing.expectEqual(status, r.status);
}

test "option spellings" {
    const plain = "api us x2 zones=2 60s color=false verbose=true\n";
    try expectRun(.{ .argv = &.{ "deploy", "api", "--region", "us", "--replicas=2", "-zprimary", "--zone", "canary-two", "--timeout", "1m", "--no-color", "--verbose" } }, 0, plain, "");
    try expectRun(.{ .argv = &.{ "deploy", "-r=us", "--verbose", "--replicas", "2", "-z", "primary,canary_two", "--timeout=60s", "--color=false", "--", "api" } }, 0, plain, "");
}

test "arguments that look like options" {
    try expectRun(.{ .argv = &.{ "greet", "-", "-5", "--", "--x" } }, 0, "hi -\nhi -5\nhi --x\n", "");
    try expectContains(.{ .argv = &.{ "deploy", "api", "--region", "--verbose" } }, 2, &.{ "--region needs a value", "--region=--verbose" });
}

test "precedence: argument, env, config, default" {
    const env = [_]struct { []const u8, []const u8 }{.{ "REGION", "eu" }};
    try expectContains(.{ .argv = &.{ "deploy", "api", "-r", "us" }, .env = &.{.{ "REGION", "eu" }} }, 0, &.{"api us x1"});
    try expectContains(.{ .argv = &.{ "deploy", "api", "--config", "region" }, .env = &.{.{ env[0][0], env[0][1] }} }, 0, &.{"api eu x1"});
    try expectContains(.{ .argv = &.{ "deploy", "api", "-r", "us", "--config", "replicas" } }, 0, &.{"api us x7"});
    try expectContains(.{ .argv = &.{ "deploy", "api", "-r", "us", "--replicas", "3", "--config", "replicas" } }, 0, &.{"api us x3"});
}

test "every problem is reported at once" {
    try expectRun(.{ .argv = &.{ "deploy", "--replicas", "0", "--zone", "primry", "--timeout", "5x", "--quiet", "--verbose", "--format", "j" } }, 2, "",
        \\Error: Missing argument <service>: Service to deploy
        \\Error: Missing required option --region: expected text
        \\       It can also be set with $REGION
        \\Error: --format only works together with --output
        \\Error: --quiet and --verbose can't be used together
        \\Error: Invalid value '0' for --replicas: must be at least 1
        \\Error: Invalid value 'primry' for --zone: expected one of primary, canary-two
        \\       Did you mean 'primary'?
        \\Error: Invalid value '5x' for --timeout: expected a value like 30s or 5m
        \\
        \\Run 'demo deploy --help' for usage.
        \\
    );
}

test "a typo is one problem, not three" {
    try expectRun(.{ .argv = &.{ "deploy", "api", "--regoin", "us" } }, 2, "",
        \\Error: Unknown option --regoin
        \\       Did you mean --region?
        \\
        \\Run 'demo deploy --help' for usage.
        \\
    );
}

test "values from the environment are not echoed" {
    const r = try run(&app, .{ .argv = &.{ "deploy", "api", "-r", "us" }, .env = &.{.{ "ZONES", "hunter2" }} });
    defer r.deinit();
    defer Config.events.clearAndFree(testing.allocator);
    try testing.expect(std.mem.indexOf(u8, r.stderr, "hunter2") == null);
    try testing.expect(std.mem.indexOf(u8, r.stderr, "(from $ZONES)") != null);
}

test "unknown commands" {
    try expectContains(.{ .argv = &.{"deplyo"} }, 3, &.{ "Unknown command 'deplyo'", "Did you mean 'deploy'?" });
    try expectContains(.{ .argv = &.{ "db", "whoam" } }, 3, &.{ "Did you mean 'whoami'?", "Run 'demo db --help'" });
    try expectContains(.{ .argv = &.{ "hi", "ada" } }, 0, &.{"hi ada"});
}

test "control bytes in argv never reach the terminal" {
    try expectContains(.{ .argv = &.{"\x1b[31mred"} }, 3, &.{"Unknown command '?[31mred'"});
}

test "json results and errors" {
    try expectContains(.{ .argv = &.{ "deploy", "api", "-r", "us", "--json" } }, 0, &.{ "\"service\": \"api\"", "\"replicas\": 1" });
    try expectContains(.{ .argv = &.{ "deploy", "--json" } }, 2, &.{ "\"code\": \"usage\"", "\"kind\": \"missing\"" });
    try expectContains(.{ .argv = &.{ "greet", "--json" } }, 2, &.{"This command has no --json output"});
    try expectRun(.{ .argv = &.{"greet"} }, 4, "", "Error: nobody to greet\n");
}

test "explain shows sources and hides secrets" {
    try expectRun(.{ .argv = &.{ "deploy", "api", "--config", "replicas", "--explain" }, .env = &.{ .{ "REGION", "eu" }, .{ "TOKEN", "s3cret" } } }, 0,
        \\service     api       command line
        \\--region    eu        $REGION
        \\--replicas  7         test.json
        \\--zone      (none)    default
        \\--timeout   30s       default
        \\--token     (hidden)  $TOKEN
        \\--quiet     false     default
        \\--verbose   false     default
        \\--color     true      default
        \\--output    (none)    default
        \\--format    (none)    default
        \\
    , "");
    try expectContains(.{ .argv = &.{ "deploy", "--explain" } }, 2, &.{ "(missing)", "Missing argument <service>" });
}

test "help" {
    try expectRun(.{ .argv = &.{ "deploy", "--help" } }, 0,
        \\Deploy a service
        \\
        \\Usage:
        \\  demo deploy --region <region> <service> [options]
        \\
        \\Arguments:
        \\  service  Service to deploy [required]
        \\
        \\Options:
        \\  -r, --region <region>      Target region [required] [env: REGION]
        \\      --replicas <replicas>  [default: 1]
        \\  -z, --zone <zone>          [primary|canary-two] [repeatable, or separate with
        \\                             ','] [env: ZONES]
        \\      --timeout <timeout>    [default: 30s]
        \\      --token <token>        [env: TOKEN]
        \\      --quiet
        \\      --verbose
        \\      --no-color
        \\      --output <output>
        \\      --format <format>      [needs --output]
        \\      --json                 Print the result as JSON
        \\
        \\Global options:
        \\      --config <config>  Config file [default: none]
        \\      --explain          Show each value and where it came from, without running
        \\  -h, --help             Show this help
        \\
        \\Examples:
        \\  demo deploy api --region us
        \\
    , "");
    try expectContains(.{}, 0, &.{ "demo 1.2.3", "greet", "[alias: hi]", "completions" });
    try expectRun(.{ .argv = &.{"--version"} }, 0, "demo 1.2.3\n", "");
}

test "plugin lifecycle" {
    defer Config.events.clearAndFree(testing.allocator);
    (try run(&app, .{ .argv = &.{ "greet", "x" } })).deinit();
    (try run(&app, .{ .argv = &.{"greet"} })).deinit();
    (try run(&app, .{ .argv = &.{ "greet", "--nope" } })).deinit();
    try testing.expectEqualStrings("bad" ++ "bfd" ++ "d", Config.events.items);
}

test "one command file, tested alone, brings the plugins it uses" {
    defer Config.events.clearAndFree(testing.allocator);
    const r = try run(whoami, .{ .argv = &.{ "--config", "mine" } });
    defer r.deinit();
    try testing.expectEqualStrings("mine\n", r.stdout);
}

test "a handled failure's message is not shown for a later error" {
    const command = struct {
        pub const Args = struct {};
        pub const Options = struct { stop: bool = false };
        pub fn execute(_: Args, o: Options, ctx: *zcli.Context) !void {
            const err = ctx.failAs(error.TooLarge, .{ .code = "too_large", .status = 5 }, "that is too large", .{});
            return if (o.stop) err else error.SomethingElse;
        }
    };
    const stopped = try run(command, .{ .argv = &.{"--stop"} });
    defer stopped.deinit();
    try testing.expectEqualStrings("Error: that is too large\n", stopped.stderr);
    try testing.expectEqual(5, stopped.status);
    const moved_on = try run(command, .{});
    defer moved_on.deinit();
    try testing.expectEqualStrings("Error: SomethingElse\n", moved_on.stderr);
    try testing.expectEqual(1, moved_on.status);
}

const note = struct {
    pub const meta = .{ .options = .{
        .body = .{ .stdin = true, .env = "BODY", .validate = noTabs },
        .title = .{ .stdin = true },
    } };
    pub const Args = struct { tags: []const []const u8 };
    pub const Options = struct { body: []const u8 = "", title: []const u8 = "" };
    fn noTabs(text: []const u8) ?[]const u8 {
        return if (std.mem.indexOfScalar(u8, text, '\t') != null) "tabs are not allowed" else null;
    }
    pub fn execute(args: Args, o: Options, ctx: *zcli.Context) !void {
        try ctx.stdout().print("[{s}][{s}]", .{ o.title, o.body });
        for (args.tags) |t| try ctx.stdout().print("<{s}>", .{t});
    }
};

test "a value from stdin" {
    const cases = [_]struct { zcli.testing.RunOptions, u8, []const u8, []const u8 }{
        .{ .{ .argv = &.{ "--body", "-" }, .stdin = "two\nlines\n" }, 0, "[][two\nlines\n]", "" },
        .{ .{ .argv = &.{"--body=-"} }, 0, "[][]", "" },
        // Only the final, typed value counts.
        .{ .{ .argv = &.{ "--body", "-", "--body", "x" }, .stdin = "no" }, 0, "[][x]", "" },
        .{ .{ .env = &.{.{ "BODY", "-" }}, .stdin = "no" }, 0, "[][-]", "" },
        .{ .{ .argv = &.{ "--body", "-", "--title", "-" } }, 2, "", "--body and --title can't both read stdin" },
        .{ .{ .argv = &.{ "--body", "-" }, .stdin = "s3cret\t" }, 2, "", "Invalid value for --body (from stdin): tabs are not allowed" },
    };
    for (cases) |c| {
        const r = try run(note, c[0]);
        defer r.deinit();
        try testing.expectEqual(c[1], r.status);
        try testing.expectEqualStrings(c[2], r.stdout);
        try testing.expect(std.mem.indexOf(u8, r.stderr, c[3]) != null and std.mem.indexOf(u8, r.stderr, "s3cret") == null);
    }
}

test "response files" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "args", .data = "# note\r\n--title\r\n  two words \n\n@nested\n" });
    var buffer: [128]u8 = undefined;
    const file = try std.fmt.bufPrint(&buffer, "@.zig-cache/tmp/{s}/args", .{tmp.sub_path});
    const on: zcli.App = comptime .{ .name = "note", .commands = &.{zcli.command("", note)}, .response_files = true };
    const off: zcli.App = comptime .{ .name = "note", .commands = &.{zcli.command("", note)} };
    const cases = [_]struct { bool, []const []const u8, u8, []const u8 }{
        .{ true, &.{ file, "@", "last" }, 0, "[two words][]<@nested><@><last>" },
        .{ true, &.{ "--", file }, 0, "[][]<@" },
        .{ false, &.{"@scope/pkg"}, 0, "[][]<@scope/pkg>" },
        .{ true, &.{"@missing"}, 2, "Cannot read arguments from missing: no such file" },
    };
    for (cases) |c| {
        const options: zcli.testing.RunOptions = .{ .argv = c[1] };
        const r = if (c[0]) try run(&on, options) else try run(&off, options);
        defer r.deinit();
        try testing.expectEqual(c[2], r.status);
        try testing.expect(std.mem.startsWith(u8, r.stdout, c[3]) or std.mem.indexOf(u8, r.stderr, c[3]) != null);
    }
}

test "completion" {
    try expectRun(.{ .argv = &.{ "__complete", "de" } }, 0, "deploy\tDeploy a service\n", "");
    try expectRun(.{ .argv = &.{ "__complete", "db", "" } }, 0, "whoami\n", "");
    try expectRun(.{ .argv = &.{ "__complete", "greet", "ada", "" } }, 0, "ada\tLovelace\nbob\n", "");
    try expectRun(.{ .argv = &.{ "__complete", "deploy", "--zone", "c" } }, 0, "canary-two\n", "");
    try expectRun(.{ .argv = &.{ "__complete", "deploy", "--zone=p" } }, 0, "--zone=primary\n", "");
    try expectRun(.{ .argv = &.{ "__complete", "deploy", "--re" } }, 0, "--region\tTarget region\n--replicas\n", "");
}

test "schema is valid JSON" {
    const r = try run(&app, .{ .argv = &.{"--schema"} });
    defer r.deinit();
    const parsed = try std.json.parseFromSlice(std.json.Value, testing.allocator, r.stdout, .{});
    defer parsed.deinit();
    try testing.expectEqual(5, parsed.value.object.get("commands").?.array.items.len);
}

const Helpers = struct {
    pub const Args = struct {};
    pub const Options = struct {};
    pub fn execute(_: Args, _: Options, ctx: *zcli.Context) !void {
        var live = try ctx.liveUi(.{});
        defer live.deinit();
        try live.emit("line {d}", .{1});
        var md = ctx.markdown();
        try md.write("**bold**\n", .{});
        try ctx.stdout().print("{s}\n", .{std.fs.path.basename(try ctx.paths().dir(.cache))});
        _ = ctx.process();
        // Redirected output has no screen to take over.
        if (ctx.fullScreenUi(.{})) |_| return error.TestUnexpectedResult else |_| {}
    }
};

test "context helpers degrade to plain output when captured" {
    const result = try run(Helpers, .{ .env = &.{ .{ "HOME", "/home/me" }, .{ "LOCALAPPDATA", "C:\\me" } } });
    defer result.deinit();
    try std.testing.expectEqualStrings("", result.stderr);
    try std.testing.expect(std.mem.startsWith(u8, result.stdout, "line 1\n"));
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "bold") != null);
}

/// Any command line at all must end in an ordinary exit status, without a
/// crash or a leak. `zig build fuzz --fuzz=1K` searches for one that doesn't.
fn anyArgv(_: void, smith: *testing.Smith) !void {
    const words = [_][]const u8{ "deploy", "greet", "hi", "--region", "--region=us", "-rus", "-qv", "--no-color", "--zone=primary,canary_two", "--", "-", "--=", "-h", "--help", "--explain", "--schema", "--json", "__complete", "300", "" };
    var buffers: [8][16]u8 = undefined;
    var argv: [8][]const u8 = undefined;
    var n: usize = 0;
    while (n < argv.len and !smith.eos()) : (n += 1) {
        const word = smith.value(u8);
        argv[n] = if (word < 200) words[word % words.len] else buffers[n][0..smith.slice(&buffers[n])];
        // The operating system can't pass a NUL.
        if (std.mem.indexOfScalar(u8, argv[n], 0)) |end| argv[n] = argv[n][0..end];
    }
    defer Config.events.clearAndFree(testing.allocator);
    const r = try run(&app, .{ .argv = argv[0..n] });
    defer r.deinit();
    // 4 is what `greet` returns when it is given nobody.
    if (std.mem.indexOfScalar(u8, &.{ 0, 2, 3, 4 }, r.status) == null) {
        std.debug.print("status {d} for {f}\n{s}\n", .{ r.status, std.json.fmt(argv[0..n], .{}), r.stderr });
        return error.UnexpectedStatus;
    }
}

test "any command line ends in an ordinary status" {
    try testing.fuzz({}, anyArgv, .{});
}
