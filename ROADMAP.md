# Roadmap to 1.0

This document exists to answer one question an evaluator has before adopting a
pre-1.0 framework: **can I build on this now, and what will break under me?**

The [CHANGELOG](CHANGELOG.md) is honest that "breaking changes may land in minor
versions" before 1.0. This page gives that policy a destination — what freezes at
1.0, what stays deliberately open, and what has to land first — so you can decide
whether to adopt today or wait.

It is a statement of *intent*, not a delivery contract. **There is no 1.0 date.**
The freeze list below is the ratified plan for what 1.0 will promise when it
happens. The invocation and input/output contracts are still settling (§3);
1.0 ships when the maintainer judges the frozen surfaces have settled — not before.

## 1. Where zcli is today

Current release: **v0.26.0** (Zig 0.16.0, Linux/macOS/Windows).

`main` has since been rebuilt on a simpler foundation ([ADR-0041](docs/adr/0041-one-module-and-a-command-table.md)), and the next release breaks every app. The framework is exercised by its own command-line tool, by the example apps, and by CI on Linux, macOS, and Windows. The terminal libraries (`ui`, `prompts`, `progress`, `theme`) carried over unchanged; the command, plugin, build, and in-process testing APIs are new and still need real use.

## 2. What "1.0" means

1.0 is a promise about *source compatibility*: code that compiles against 1.0
keeps compiling against every 1.x after it, with breaking changes reserved for
2.0. It is **not** a claim that the framework is "finished" — the UI catalog and
the plugin set will keep growing under 1.x, additively.

The two lists below are ratified: this is the line 1.0 will draw.

### Freezes at 1.0 (breaking changes ⇒ 2.0)

- **The command contract.** The keys of `meta`, how `Args` and `Options` fields are parsed, `execute(args, options, ctx)`, `render`, and `uses`.
- **`zcli.Context`.** The names of its functions and fields. The standard library types they return are excluded; see the Zig rule in §4.
- **Exit statuses.** `0` success, `1` failure, `2` bad input, `3` unknown command, `130` cancelled, and `141` when the reader of a pipe goes away.
- **Machine-readable output.** `--json` errors and `--schema`.
- **The build API.** `zcli.app`, its options, and `zcli.docs`.
- **The plugin contract.** `meta`, `Options`, `init`, `deinit`, `resolve`, `before`, `after`, and `commands`.
- **Module names** and what `zcli` re-exports.
- **The `ui` node/layout primitives.** The immediate-mode node API
  (`ui.box`/`ui.text`/`ui.spacer`/`ui.column` and friends, the `fit`/`len`/`fill`
  sizing model) and the `App.emit()`/`App.frame()` loop. The *widget catalog*
  built on top of these stays open — see below.
- **The dual-tag release scheme.** `vX.Y.Z` (library) + `zcli-vX.Y.Z` (CLI
  binaries) in lockstep.

### Stays versioned-but-unstable under 1.x (additive, may change)

These grow and evolve under 1.x; changes are announced in the CHANGELOG but do
**not** wait for a major bump. Betting on zcli's *core* doesn't require betting
these are final.

- **The `ui` widget catalog.** New widgets, new options on existing widgets, and
  layout-engine internals. The Select/TextInput/Button/etc. catalog is declared
  "capability-complete" for common forms (ADR-0018) and the `handle()`/state
  contract was recently unified across all widgets, but the surface is expected
  to keep gaining leaves and knobs. (The node/layout *primitives* the widgets are
  built on freeze at 1.0 — see the list above.)
- **New plugins and new options on existing plugins.** Adding a plugin, or adding
  a setting to one, is additive.
- **Theme tokens.** New semantic roles and component tokens (ADR-0012/0020).
  Existing role *names* are part of the frozen theme API; the set grows.
- **The meta-CLI's own commands and their flags.** `zcli add/dev/guide/…`
  are developer tooling, versioned with `zcli-vX.Y.Z`; their UX can change more
  freely than the library API an app compiles against. This looser bar is
  intentional: the semver promise protects code that *compiles* against zcli,
  not muscle memory in the dev tool.
- **The wording of help, errors, and generated docs.** Use `--schema` and `--json` from scripts.

## 3. What must land before 1.0

1.0 is a *stability* declaration, not a feature gate, so the bar for an item here
is "shipping this after 1.0 would be a breaking change or an integrity gap we'd
regret freezing around." **1.0 is deliberately not scheduled.** The freeze follows
validation of the documented contracts, once the surfaces in §2 have settled.

**Blockers (in order):**

- **Real use of the rebuilt framework.** The command, plugin, and build APIs need to survive a few releases and apps we didn't write.
- **A last pass over the freeze list in §2**, to rename or remove anything awkward while it's still free.

**Already landed (was on this list):**

- **Release integrity.** `checksums.txt` is signed with an offline-custody
  [minisign](https://jedisct1.github.io/minisign/) key ([ADR-0023](docs/adr/0023-release-signing-minisign.md));
  `install.sh` and `zcli upgrade` verify fail-closed. The install/upgrade path
  freezes with publisher-level integrity already in place.

**Decided against:**

- **Un-bundling the TUI libraries from the public surface.** The batteries-included
  terminal stack is the differentiator; it stays bundled, and the `ui` split in §2
  (frozen primitives, open catalog) is how it coexists with a stability promise.
  Un-bundling can't be a quiet 1.x change, so this decision holds until at least
  2.0. (The compile-time plugin stance is likewise settled — see
  [ADR-0027](docs/adr/0027-plugins-are-compile-time.md).)

## 4. Cadence & compatibility promises

**Pre-1.0 (now):** As the CHANGELOG states — breaking changes may land in minor
versions and are always called out in the entry; patch versions are always safe
to take. Each release is tagged twice (`vX.Y.Z` library, `zcli-vX.Y.Z` CLI) in
lockstep.

**Post-1.0:** Standard semver. Breaking changes to the frozen surfaces in §2
require a major bump. Additive changes (new widgets, new plugins, new theme
tokens, new `meta` keys) are minor. Fixes are patch. Every release keeps the
CHANGELOG's per-entry API notes.

**Zig-version coupling** — this is the one place a dependency's instability can
reach through a "stable" zcli, so it gets an explicit rule:

- zcli targets **stable Zig only** — never nightly. `main` and the latest release
  build and test against a single stable Zig (currently 0.16.0) on all three OSes
  every commit.
- **Moving to a new stable Zig is at least a minor bump**, stated in the release
  entry (0.18.0 → Zig 0.16 is the precedent). This holds after 1.0 too: a Zig
  upgrade that forces source changes on your commands is a zcli minor, and the
  entry says what changed.
- Because `context.io` exposes `std.Io` and commands can touch `std` directly,
  **zcli's source-compatibility promise is bounded by Zig's own.** A 1.x that
  moves to a new stable Zig may require the *same* mechanical edits Zig's release
  required — zcli won't paper over a std API change, but it will (a) never make
  you chase nightly, and (b) document the delta.
- **Each zcli release targets exactly one stable Zig; there is no back-support.**
  CI only ever builds one Zig, and that's the honest promise: staying on an older
  Zig means pinning the last zcli release that targeted it, which receives no
  further changes once the next minor ships.
- **1.0 will not wait on a Zig release.** It ships on whichever stable Zig is
  current when the freeze list has settled (today that's 0.16.0), and zcli 1.0
  does not track or wait for Zig 1.0.

## 5. How to bet on zcli today

You can build on zcli now, knowing that the next release changes the API.
To insulate yourself:

- **Pin a release tag** with its immutable hash — never track `main` in a project
  you ship:
  ```bash
  zig fetch --save https://github.com/ryanhair/zcli/archive/refs/tags/v0.26.0.tar.gz
  ```
  (`main`'s hash changes every commit; that's for trying the development branch,
  not depending on it.)
- **Read the CHANGELOG entry before every upgrade.** Breaking changes pre-1.0 are
  always listed there with API notes, and only ever in minor/major bumps —
  patch upgrades are always safe.

If you need a hard source-stability guarantee *today*, wait for 1.0 —
that's precisely the line this document exists to draw. The documented APIs remain subject to change before that freeze.

---

*Questions or want to weigh in on the 1.0 freeze list? Open an issue. This
roadmap is versioned with the repo and updated as decisions land.*
