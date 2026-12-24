# The zcli command

Creates and maintains [zcli](../../README.md) projects. It is itself a zcli app: each command below is a file in [`src/commands/`](src/commands/).

## Install

```bash
curl -fsSL https://zcli.sh/install.sh | sh
```

Prebuilt binaries ship with every release under the `zcli-vX.Y.Z` tags; the installer picks the right one for your platform. Once installed, `zcli upgrade` updates in place.

## Commands

| Command | Does |
|---------|------|
| `zcli init <name>` | Create a project |
| `zcli add command <path>` | Create a command file, such as `users/create` |
| `zcli dev` | Rebuild whenever a file changes, then run a command if you give one |
| `zcli guide [topic]` | Print the reference for this version |
| `zcli release <major\|minor\|patch>` | Bump the version, test, tag, and push |
| `zcli gh add workflow <ci\|release>` | Add a GitHub Actions workflow |
| `zcli completions <shell>` | Print a completion script |
| `zcli upgrade` | Install the latest release |

`zcli init` writes an `AGENTS.md` that points coding agents at `zcli guide`, and `myapp --schema` lists every command as JSON.

## Development

Built and tested from this repo:

```bash
zig build          # builds zig-out/bin/zcli
zig build test     # unit tests
zig build e2e      # create, build, watch, and release real projects
zig build budget -Doptimize=ReleaseSafe -Dstrip=true  # size and startup limits
```
