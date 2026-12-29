# Contributing to zcli

## Prerequisites

- **Zig 0.16.0** (`minimum_zig_version` in build.zig.zon; [mise](https://mise.jdx.dev/) users get it from `.tool-versions`)
- No other toolchain requirements — the terminal stack is libc-free on POSIX, and Windows is supported. The secrets plugin's Linux backend shells out to `secret-tool` / `pass` rather than linking (see [ADR-0010](docs/adr/0010-linux-secrets-shell-out-and-pass.md)), so building it needs no dev packages; `zig build test-secrets-live` needs one of those tools installed.

## Repository layout

```
build.zig        zcli.app and zcli.docs, and this repository's own steps
build/           generates an app's src/commands.gen.zig
src/             the framework
plugins/         config, secrets, upgrade
packages/        libraries that also work without the framework
tools/           the Markdown docs generator
projects/zcli/   the zcli command
examples/        complete apps, built and tested in CI (ADR-0004)
docs/            DESIGN.md, release signing, and decisions in adr/
website/         zcli.sh, built with Zine
```

[docs/DESIGN.md](docs/DESIGN.md) explains how the pieces fit.

## Building and testing

From the repo root:

- `zig build test`: everything below except `test-secrets-live`, `e2e`, and the coverage-guided search
- `zig build test-core`: the framework, in a few seconds
- `zig build test-<name>`: one package or example (`test-prompts`, `test-tasks`), or `test-plugins` and `test-cli`
- `zig build fuzz --fuzz=50K`: search for a command line that crashes the framework (not on Windows)
- `zig build test-secrets-live`: writes throwaway entries to this machine's real credential store, then deletes them
- `zig build build-examples`: compile the examples
- `zig build e2e`: create, build, watch, and release real projects with the zcli command
- `cd projects/zcli && zig build budget -Doptimize=ReleaseSafe -Dstrip=true`: binary size and startup time

Each package also builds and tests on its own from its directory.

Before pushing:

```sh
zig fmt build.zig build src plugins tools packages projects examples
zig build test
```

### What CI runs

`.github/workflows/ci.yml`, on every PR and every push to `main`. Keep this list in sync when you add a job — it drifted silently once.

| job | what it covers |
| --- | --- |
| `classify changed paths` | Path filters that gate the jobs below. PR-only: pushes to `main` always run everything, and the `ci-full` label forces the full matrix. |
| `zig fmt check` | `zig fmt --check`, the output-contract grep (no `std.debug.print` / `std.process.exit` outside the command context), and a doc-comment gate on `packages/vterm/src/vterm.zig` (every `pub` declaration needs a `///`). |
| `main ruleset shape` | Anonymous, fail-closed assertion that the public `Main Protection` ruleset still targets the default branch and remains active with deletion, non-fast-forward, and non-strict `CI OK` requirements. It cannot observe bypass actors; those require authenticated administrative audit. |
| `version consistency` | The `build.zig.zon` versions, README/ROADMAP archive tags, ROADMAP current release, newest dated CHANGELOG release, and built CLI agree; validator regressions run first. The website transcript injects its version instead of hardcoding one, and install URLs use the branded host. |
| `unit tests` | `zig build test` on **ubuntu, macos and windows**, and real shells parsing the completion scripts. |
| `parser fuzz + coverage report` | A bounded coverage-guided search over whole command lines, on macOS. Publishes coverage without a minimum. |
| `zcli end-to-end tests` | `zig build e2e` on **ubuntu, macos and windows**. |
| `windows release build` | The CLI built natively on Windows in ReleaseSafe — the only ReleaseSafe Windows coverage on PRs. |
| `linux musl release build` | Both static-musl targets, byte-for-byte the release's build command; x86_64 is smoke-run. |
| `zcli_secrets backend` | The plugins' tests, then real reads and writes in the credential store, on all three OSes. |
| `installer signature binding` | `install.sh` / `install.ps1` signature + version binding on all three OSes (`scripts/test-install-signature.{sh,ps1}`). |
| `release orchestration` | Deterministic workflow dispatch correlation, resumable docs recovery, bounded workflow waiting, and tagged-installer compatibility (`scripts/test-release-orchestration.sh`) on Linux and macOS. |
| `canonical examples compile` | `zig build build-examples`, and `zig build docs` in `examples/tasks`. |
| `many commands compile` | A generated app with 120 commands, compiled and run (#730). |
| `performance budgets` | `zig build budget`: startup time and binary size. |
| `CI OK` | Aggregates all of the above. This is the **only** required status check; adding a job needs no ruleset edit, only an entry in its `needs`. |

Most jobs are path-gated, so a docs-only PR runs `zig fmt check`, `main ruleset shape`, `version consistency`, and `CI OK`.

## Change conventions

- **One focused PR per change**, branched off `main` — see [What CI runs](#what-ci-runs) for the gate it has to clear.
- **Routine PRs squash-merge.** Use a conventional, imperative squash-commit subject such as `docs: clarify release policy` or `fix: reject invalid input`; do not rewrite shared history merely to make an existing branch conform.
- **Tests ride with the change.** A behavioral fix wants a regression test that fails without it.
- **The examples are load-bearing** (ADR-0004): if a framework change breaks `zig build build-examples`, update the examples in the same PR — they're the canonical idiom source.
- **Docs live next to decisions**: significant design choices get an ADR in `docs/adr/`; user-facing changes update `zcli guide` (`projects/zcli/src/guide/`), the website, and the READMEs.
- Zig style: `zig fmt` is the arbiter; match the surrounding code's comment density and naming.
