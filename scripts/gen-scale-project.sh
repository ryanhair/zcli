#!/usr/bin/env bash
set -euo pipefail

# Generate a synthetic zcli app with N top-level commands, for the comptime
# scaling gate (#730).
#
# An app's command table is built at compile time under one evaluation budget,
# which used to run out at 28 commands. CI compiles a project well past that
# (.github/workflows/ci.yml, registry-scale).
#
# Usage: scripts/gen-scale-project.sh <command-count> <output-dir>
#
# The generated project path-depends on THIS checkout, so it exercises the
# working tree rather than a published release. Run it by hand to reproduce a
# scaling failure locally:
#
#   scripts/gen-scale-project.sh 120 /tmp/zcli-scale && \
#     (cd /tmp/zcli-scale && zig build)

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <command-count> <output-dir>" >&2
  exit 2
fi

count="$1"
out="$2"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

rm -rf "$out"
mkdir -p "$out/src/commands"

# Relative, because Zig rejects an absolute `.path` dependency.
rel_root="$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' \
  "$repo_root" "$(cd "$out" && pwd)")"

cat > "$out/build.zig" <<'EOF'
const std = @import("std");
const zcli = @import("zcli");

pub fn build(b: *std.Build) void {
    // The plugins `zcli init` gives an app, so this compiles what a real one does.
    _ = zcli.app(b, .{ .name = "scale", .plugins = &.{.completions} });
}
EOF

# The fingerprint's high half is a checksum of the package name and its low half
# is an arbitrary id, so this literal stays valid on every machine as long as
# the name is `.scale`.
cat > "$out/build.zig.zon" <<EOF
.{
    .name = .scale,
    .version = "0.1.0",
    .fingerprint = 0xec462584ba3dd91e,
    .minimum_zig_version = "0.16.0",
    .dependencies = .{
        .zcli = .{ .path = "$rel_root" },
    },
    .paths = .{
        "build.zig",
        "build.zig.zon",
        "src",
    },
}
EOF

# Each command carries the shapes the comptime passes actually walk: positional
# args, several options (one enum, so completions have choices to enumerate),
# `meta` with a description and examples, and an alias — a bare `execute` would
# understate the per-command comptime cost the quota has to cover.
for i in $(seq 1 "$count"); do
  cat > "$out/src/commands/cmd$i.zig" <<EOF
const std = @import("std");
const zcli = @import("zcli");

pub const meta = .{
    .description = "Synthetic command number $i",
    .examples = &.{ "cmd$i", "cmd$i target --count 3" },
    .aliases = &.{"c$i"},
};

pub const Args = struct {
    target: ?[]const u8 = null,
};

pub const Options = struct {
    verbose: bool = false,
    count: u32 = 1,
    label: []const u8 = "default",
    mode: enum { fast, slow } = .fast,
};

pub fn execute(args: Args, options: Options, ctx: *zcli.Context) !void {
    try ctx.stdout().print("cmd$i {s} {d} {s} {s} {}\n", .{
        args.target orelse "-",
        options.count,
        options.label,
        @tagName(options.mode),
        options.verbose,
    });
}
EOF
done

echo "generated $count-command project at $out (zcli path dep: $rel_root)"
