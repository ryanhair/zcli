//! Adds `completions <shell>`, which prints a script that calls back into the
//! binary. The scripts carry no command data, so they never go stale.

const std = @import("std");
const schema = @import("../schema.zig");
const Context = @import("../Context.zig");

pub const meta = .{ .name = "completions" };

pub const commands = .{ .completions = struct {
    pub const meta = .{
        .description = "Print a shell completion script",
        .examples = &.{ "completions zsh > ~/.zfunc/_myapp", "completions fish | source" },
        .args = .{ .shell = "Shell to generate for" },
    };
    pub const Args = struct { shell: enum { bash, zsh, fish } };
    pub const Options = struct {};

    pub fn execute(args: Args, _: Options, ctx: *Context) !void {
        const template = switch (args.shell) {
            .bash => bash,
            .zsh => zsh,
            .fish => fish,
        };
        const ident = try ctx.allocator.dupe(u8, ctx.app.name);
        for (ident) |*c| if (!std.ascii.isAlphanumeric(c.*)) {
            c.* = '_';
        };
        const named = try std.mem.replaceOwned(u8, ctx.allocator, template, "@APP@", ctx.app.name);
        try ctx.stdout().writeAll(try std.mem.replaceOwned(u8, ctx.allocator, named, "@FN@", ident));
    }
} };

const bash =
    \\_@FN@_complete() {
    \\    local line value
    \\    COMPREPLY=()
    \\    while IFS= read -r line; do
    \\        value="${line%%$'\t'*}"
    \\        case "$value" in
    \\            :file) while IFS= read -r value; do COMPREPLY+=("$value"); done < <(compgen -f -- "$2") ;;
    \\            :dir) while IFS= read -r value; do COMPREPLY+=("$value"); done < <(compgen -d -- "$2") ;;
    \\            *) COMPREPLY+=("$(printf '%q' "$value")") ;;
    \\        esac
    \\    done < <("${COMP_WORDS[0]}" __complete "${COMP_WORDS[@]:1:COMP_CWORD}" 2>/dev/null)
    \\}
    \\complete -F _@FN@_complete @APP@
    \\
;

const zsh =
    \\#compdef @APP@
    \\_@FN@() {
    \\    local line value
    \\    local -a values
    \\    while IFS= read -r line; do
    \\        value="${line%%$'\t'*}"
    \\        case "$value" in
    \\            :file) _files ;;
    \\            :dir) _files -/ ;;
    \\            *)
    \\                if [[ "$line" == *$'\t'* ]]; then
    \\                    values+=("${value//:/\\:}:${line#*$'\t'}")
    \\                else
    \\                    values+=("${value//:/\\:}")
    \\                fi ;;
    \\        esac
    \\    done < <("${words[1]}" __complete "${(@)words[2,CURRENT]}" 2>/dev/null)
    \\    (( ${#values} )) && _describe '@APP@' values
    \\}
    \\if [[ "$funcstack[1]" == "_@FN@" ]]; then _@FN@ "$@"; else compdef _@FN@ @APP@; fi
    \\
;

const fish =
    \\function __@FN@_complete
    \\    set -l words (commandline -opc)
    \\    set -l partial (commandline -ct)
    \\    for line in ($words[1] __complete $words[2..-1] "$partial" 2>/dev/null)
    \\        switch $line
    \\            case ':file'
    \\                __fish_complete_path "$partial"
    \\            case ':dir'
    \\                __fish_complete_directories "$partial"
    \\            case '*'
    \\                echo $line
    \\        end
    \\    end
    \\end
    \\complete -c @APP@ -f -a '(__@FN@_complete)'
    \\
;
