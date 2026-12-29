# zcli

[![CI](https://github.com/ryanhair/zcli/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/ryanhair/zcli/actions/workflows/ci.yml)
[![Zig 0.16.0](https://img.shields.io/badge/zig-0.16.0-f7a41d?logo=zig&logoColor=white)](https://ziglang.org/download/)
[![Release](https://img.shields.io/github/v/release/ryanhair/zcli?filter=v*)](https://github.com/ryanhair/zcli/releases)

**The filesystem is your command tree. The compiler is your argument parser.**

zcli is a batteries-included framework for building polished command-line apps in Zig. Drop a `.zig` file in `commands/` and it becomes a command — it gets typed arguments, help, shell completions, `--json`, and typo suggestions. One dependency, one self-contained binary.

**Full documentation lives at [zcli.sh](https://zcli.sh)** — [getting started](https://zcli.sh/getting-started/), the [docs](https://zcli.sh/docs/), [plugins](https://zcli.sh/plugins/), the [CLI/TUI hybrid](https://zcli.sh/ui/), [theming](https://zcli.sh/theming/), and [building CLIs with coding agents](https://zcli.sh/ai/). This README is the tour; the site is the reference.

<img alt="Demo of a zcli app: interactive prompts, a colored task table, live search filtering, and a spinner" src="examples/tasks/demo.gif" width="600" />

## Your CLI is a directory

```
src/commands/
├── deploy.zig            → myapp deploy
└── users/
    ├── create.zig        → myapp users create
    └── list.zig          → myapp users list
```

A command is one file: metadata, two structs, and an `execute` function.

```zig
// src/commands/deploy.zig
const zcli = @import("zcli");

pub const meta = .{
    .description = "Deploy a service",
    .options = .{
        .region = .{ .short = 'r', .env = "REGION", .description = "Target region" },
    },
};

pub const Args = struct { service: []const u8 };
pub const Options = struct { region: enum { us, eu } = .us, dry_run: bool = false };

pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !void {
    try ctx.stdout().print("Deploying {s} to {t}\n", .{ args.service, options.region });
}
```

```
$ myapp deploy api --region eu
Deploying api to eu
```

There is no command list to maintain, and there is no `main.zig`. `zig build` scans `src/commands` and writes one gitignored file, `src/commands.gen.zig`. Your commands import each other's helpers with ordinary relative imports.

## Quick start

```bash
curl -fsSL https://zcli.sh/install.sh | sh    # macOS and Linux
irm https://zcli.sh/install.ps1 | iex         # Windows, in PowerShell
```

```bash
zcli init myapp && cd myapp
zig build run -- --help
```

From there, `zcli add command users/create` adds a command, `zcli dev` rebuilds as you edit, and `zcli guide` prints a short reference that matches your installed version, for you or your coding agent.

<details>
<summary><strong>Manual setup</strong>, without the zcli command</summary>

```bash
zig fetch --save=zcli https://github.com/ryanhair/zcli/archive/refs/tags/v0.26.0.tar.gz
```

```zig
// build.zig
const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    _ = zcli.app(b, .{
        .name = "myapp",
        .description = "My command-line app",
        .plugins = &.{ .completions, .config },
    });
}
```

Add a command file under `src/commands/`, put `*.gen.zig` in `.gitignore`, and run `zig build`. The version comes from `build.zig.zon`.

</details>

## What every command gets

- **Typed input.** Field types decide how arguments and options are parsed: numbers, enums, lists, optionals, or your own type with a `parse` function. Every mistake is reported at once, with "did you mean" suggestions.
- **Values from several places.** The command line, then the environment, then a config file, then the default. `--explain` shows where each value came from without running the command.
- **`--json`.** Return a value from `execute` and print it in `render`; `--json` prints the value instead. Errors become JSON too.
- **Help and completions** for bash, zsh, fish, and PowerShell, including values your own functions compute.
- **`--schema`**, the whole command tree as JSON, for tools and agents. `zcli.docs` in `build.zig` turns it into Markdown pages.

```zig
const User = struct { name: []const u8, admin: bool };

pub fn execute(args: Args, options: Options, _: *zcli.Context) !User {
    return .{ .name = args.name, .admin = options.admin };
}

pub fn render(user: User, ctx: *zcli.Context) !void {
    try ctx.stdout().print("created {s}\n", .{user.name});
}
```

## The context

`ctx: *zcli.Context` is a concrete type, so editors can complete it.

| | |
|---|---|
| `ctx.stdout()`, `ctx.stderr()`, `ctx.stdin()` | buffered streams, flushed when the command ends |
| `ctx.fail("no user '{s}'", .{name})` | stop with a message and exit status 1; `failWith` adds a code and a status |
| `ctx.prompts()` | text, confirm, select, multi-select, password, number, and editor prompts, which read plain lines when there is no terminal ([prompts](packages/prompts/)) |
| `ctx.progress()` | spinners and progress bars ([progress](packages/progress/)) |
| `ctx.table()`, `ctx.markdown()` | tables fitted to the terminal, and styled Markdown |
| `ctx.liveUi(.{})`, `ctx.fullScreenUi(.{})` | a live region above the shell prompt, or the whole screen, with layout and widgets ([ui](packages/ui/)) |
| `ctx.paths()` | config, data, and cache locations on each platform |
| `ctx.process()` | run other programs with bounded output |
| `ctx.plugin(T)` | a plugin's state |
| `ctx.allocator` | memory freed when the command ends |

`zcli.http` is an HTTPS client with timeouts and bounded responses.

## Theming

Put a palette in `src/theme.zig` and help, prompts, progress, and styled text all follow it:

```zig
const zcli = @import("zcli");

pub const theme: zcli.theme.Theme = .{ .palette = .{
    .accent = .{ .foreground = .{ .rgb = .{ .r = 255, .g = 179, .b = 71 } } },
} };
```

```zig
try zcli.theme.styled("Synced").success().render(ctx.stdout(), &ctx.theme);
```

Colors adapt to the terminal and turn off when output is redirected or `NO_COLOR` is set. More in [packages/theme](packages/theme/).

## Plugins

Four ship with zcli: `.completions`, `.config` (option values from JSON), `.secrets` (the system's credential store), and `zcli_upgrade` (signed self-upgrade from GitHub releases).

Your own is one file in `src/plugins/`. The file is the plugin's state, and it can add options to every command, supply option values, run code around commands, and bring commands of its own:

```zig
// src/plugins/verbose.zig
const zcli = @import("zcli");
const Verbose = @This();

enabled: bool,

pub const meta = .{ .name = "verbose", .options = .{ .verbose = "Say more" } };
pub const Options = struct { verbose: bool = false };

pub fn init(options: Options, _: *zcli.Context) !Verbose {
    return .{ .enabled = options.verbose };
}
```

A command that needs it says so with `pub const uses = .{Verbose};`, and leaving the plugin out is then a compile error.

## Testing

Tests run the command the way the program does, from argv to exit status:

```zig
test "deploys to the chosen region" {
    const result = try zcli.testing.run(@This(), .{ .argv = &.{ "api", "--region", "eu" } });
    defer result.deinit();
    try std.testing.expectEqualStrings("Deploying api to eu\n", result.stdout);
    try std.testing.expectEqual(0, result.status);
}
```

`zig build test` finds every test under `src/`. For the built binary, snapshots, scripted HTTP servers, and real terminals, see [packages/testing](packages/testing/).

## Why zcli?

Zig already has good CLI libraries — the difference is the level they operate at.

[zig-clap](https://github.com/Hejsil/zig-clap) is an argument parser, and the lightest of the three: describe flags in a comptime help-text DSL, get typed results back, build the rest of the CLI yourself. If flag parsing is all you need, it's a great choice. [zli](https://github.com/xcaeser/zli) is a batteries-included framework built around a runtime builder: commands are constructed with `Command.init(...)`, wired up with `addCommand`, flags registered with `addFlag` and read by name — the command tree is assembled when the program starts.

zcli moves that work to the filesystem and the compiler. The directory tree *is* the command tree, discovered at build time with routing generated as ordinary Zig code. Arguments and options are plain structs, so the parser is generated for your exact types. And the batteries extend past parsing into the whole terminal experience.

| | zig-clap | zli | zcli |
|---|----------|-----|------|
| Scope | argument parser | CLI framework | CLI framework |
| Commands defined by | manual dispatch | runtime builder | files on disk, discovered at build time |
| Flags are | comptime DSL → typed result | registered at runtime, read by name | struct fields, checked at compile time |
| Beyond parsing | help text | help, version, spinners | help, completions, prompts, progress, theming, config files, plugins, testing tools |

If you want one dependency that covers the whole terminal experience, that's the niche zcli aims to fill.

## Examples

[tasks](examples/tasks/) is the app in the demo above. Eleven complete example apps are indexed in [examples](examples/), and the [zcli command](projects/zcli/) is itself a zcli app.

Building something with zcli? Open a PR to add it here.

## Packages

These work in any Zig project, without the framework:

| Package | Description |
|---------|-------------|
| [**ui**](packages/ui/) | Terminal layout engine: live regions, widgets, full-screen mode |
| [**prompts**](packages/prompts/) | Interactive prompts |
| [**progress**](packages/progress/) | Spinners and progress bars |
| [**theme**](packages/theme/) | Semantic colors and terminal capability detection |
| [**markdown**](packages/markdown/) | Markdown for the terminal |
| [**terminal**](packages/terminal/) | Raw mode, key reading, cursor control |
| [**http**](packages/http/) | HTTPS client with safe defaults |
| [**process**](packages/process/) | Subprocess runner |
| [**paths**](packages/paths/) | Per-platform application directories |
| [**vterm**](packages/vterm/) | Virtual terminal for testing ANSI output |
| [**testing**](packages/testing/) | Subprocess, snapshot, HTTP, and terminal tests |

## Zig version support

zcli targets **stable Zig** — no nightly required. `main` and the latest release are built and tested against Zig 0.16.0 on Linux, macOS, and Windows in CI on every commit.

| zcli | Zig |
|------|-----|
| `main`, v0.18.0 and later | 0.16.0 |
| v0.14.0 – v0.17.0 | 0.15.1 |

Each release is tagged twice: `vX.Y.Z` is the framework library — the tag for your `build.zig.zon` — and `zcli-vX.Y.Z` carries the prebuilt meta-CLI binaries that `install.sh` downloads. The two ship in lockstep. Release history and the versioning policy live in [CHANGELOG.md](CHANGELOG.md).

### Verifying a release

CLI releases are signed. `checksums.txt` carries a SHA-256 for every binary and is itself signed with a [minisign](https://jedisct1.github.io/minisign/) key held offline — so a compromised release cannot forge a matching signature, not just a matching checksum.

The signature is also **bound to its release tag**. `checksums.txt` names artifacts but carries no version, so a signature alone cannot tell a current release from an older one; the signing ceremony therefore writes the tag into minisign's trusted comment, which minisign's second signature covers. Every client requires that comment to name the exact tag being installed, as a whole token — so a genuinely-signed *older* release replayed under a newer tag is refused rather than silently installed (a downgrade/replay, CWE-294). `install.sh` and `install.ps1` both **require `minisign`** and verify signature and tag before installing (fail closed); `zcli upgrade` verifies both natively with no external tools.

To check by hand:

```bash
gh release download zcli-vX.Y.Z -p 'checksums.txt*'
minisign -Vm checksums.txt -p docs/zcli-minisign.pub   # verifies the signature,
                                                       # and prints the trusted
                                                       # comment — confirm it
                                                       # names zcli-vX.Y.Z
sha256sum -c checksums.txt                              # then the binaries
```

The trust model and the key rotation/compromise procedure live in [docs/RELEASE-SIGNING.md](docs/RELEASE-SIGNING.md) ([ADR-0023](docs/adr/0023-release-signing-minisign.md)).

## Stability

zcli is pre-1.0: breaking changes can land in minor versions and are always listed in the [CHANGELOG](CHANGELOG.md). [ROADMAP.md](ROADMAP.md) covers what 1.0 will promise. How the framework works inside is in [docs/DESIGN.md](docs/DESIGN.md).

## License

MIT
