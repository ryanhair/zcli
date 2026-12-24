//! Adds `completions <shell>`, which prints a script that calls back into the
//! binary. The scripts carry no command data, so they never go stale.

const std = @import("std");
const schema = @import("../schema.zig");
const Context = @import("../Context.zig");

pub const meta = .{ .name = "completions" };

pub const commands = .{ .completions = struct {
    pub const meta = .{
        .description = "Print a shell completion script",
        .examples = &.{ "completions zsh > ~/.zfunc/_<app>", "completions fish | source", "completions powershell | Out-String | Invoke-Expression" },
        .args = .{ .shell = "Shell to generate for" },
    };
    pub const Args = struct { shell: enum { bash, zsh, fish, powershell } };
    pub const Options = struct {};

    pub fn execute(args: Args, _: Options, ctx: *Context) !void {
        const template = switch (args.shell) {
            .bash => bash,
            .zsh => zsh,
            .fish => fish,
            .powershell => powershell,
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

// Before 7.3, PowerShell drops an empty argument unless it is spelled `""`.
const powershell =
    \\Register-ArgumentCompleter -Native -CommandName '@APP@' -ScriptBlock {
    \\    param($partial, $ast, $cursor)
    \\    $words = @('__complete')
    \\    foreach ($e in @($ast.CommandElements | Select-Object -Skip 1)) {
    \\        if ($e.Extent.EndOffset -ge $cursor) { break }
    \\        $words += if ($e -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $e.Value } else { $e.Extent.Text }
    \\    }
    \\    $legacy = $PSVersionTable.PSVersion -lt [version]'7.3' -or $PSNativeCommandArgumentPassing -eq 'Legacy'
    \\    $words += if ($partial -eq '' -and $legacy) { '""' } else { "$partial" }
    \\    $encoding = [Console]::OutputEncoding
    \\    try {
    \\        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    \\        $lines = @(& $ast.GetCommandName() @words 2>$null)
    \\    } finally { [Console]::OutputEncoding = $encoding }
    \\    foreach ($line in $lines) {
    \\        if ($line -eq ':file' -or $line -eq ':dir') {
    \\            $found = [System.Management.Automation.CompletionCompleters]::CompleteFilename($partial)
    \\            if ($line -eq ':dir') { $found = $found | Where-Object ResultType -eq 'ProviderContainer' }
    \\            $found
    \\            continue
    \\        }
    \\        $value, $about = $line -split "`t", 2
    \\        if (-not $about) { $about = $value }
    \\        $text = if ($value -match '[^\w\-=./:\\+%]') { "'" + $value.Replace("'", "''") + "'" } else { $value }
    \\        [System.Management.Automation.CompletionResult]::new($text, $value, 'ParameterValue', $about)
    \\    }
    \\}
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
