# Changelog

All notable changes to zcli are documented here.

**Versioning policy:** zcli follows [semver](https://semver.org). Until 1.0, breaking changes may land in minor versions and are called out below; patch versions are always safe to take. Releases target **stable Zig** — moving to a new Zig version is at least a minor bump and is stated in the entry. Each release is tagged twice in lockstep: `vX.Y.Z` is the framework library (the tag for your `build.zig.zon`), `zcli-vX.Y.Z` carries the prebuilt meta-CLI binaries.

## Unreleased

### Breaking

The framework has been rebuilt, and every app needs changes ([ADR-0041](https://github.com/ryanhair/zcli/blob/main/docs/adr/0041-one-module-and-a-command-table.md)).

- `build.zig` calls `zcli.app(b, .{ .name, .description, .plugins })`. This replaces `zcli.generate`, `zcli.builtin`, `addCommandTests`, and `src/main.zig`.
- `execute` takes `ctx: *zcli.Context`. The `command_registry` import is gone.
- `shared_modules` is gone. Use relative imports.
- Plugins are a struct with `init`, `resolve`, `before`, `after`, and `deinit`, reached with `ctx.plugin(T)`.
- `context.ui()` is `ctx.liveUi(.{})`, and `context.uiFullScreen()` is `ctx.fullScreenUi(.{})`.
- The app theme is `pub const theme` in `src/theme.zig`.
- In-process tests use `zcli.testing.run`. The `zcli_testing_unit` module is gone, and `testing_e2e` is now `zcli_testing_terminal`.
- `--version` prints `myapp 1.2.3`, without a `v`.
- Config files are JSON only. `zig build docs` writes Markdown only.
- App-wide exit codes and failure policies are gone. Use `ctx.failWith` in the command.
- `zcli mv`, `rm`, `tree`, and `add arg`, `option`, `group`, and `plugin` are gone, and so is the `init` wizard.

### Added

- Commands that return a value get `--json`, including for errors.
- `--explain` shows where each value came from without running the command.
- `--schema` prints every command as JSON.
- All input mistakes are reported at once.
- Apps can run `<name>-<command>` from PATH with `.external_commands = true`.
- Enum lists work as options, including from the environment with `.delimiter`.

### Fixed

- The Linux PTY testing harness compiles when libc is linked.

## v0.26.0 — 2026-10-02

### Breaking

- Repeatable options now preserve each supplied argument as one element. Declare
  `.delimiter = ','` in option metadata to accept comma-delimited values. Shell
  quoting no longer loses literal commas in repeatable free-text fields.
- Invocation failures retain their status independently of how they are rendered.
  Plugin informational handling, input loading, and operational preparation have
  distinct lifecycle stages. Application failures are described and rendered
  through the same path as framework diagnostics; `context.fail()` records its
  explanation for rendering during invocation finalization.
- Editor operations report unsuccessful editor termination instead of returning
  the original document, and preserve successful content without stripping trailing
  newlines.

### Added

- Owned, non-exiting invocation results and an invocation testing harness share the
  production lifecycle. Applications can configure framework exit statuses and
  describe, map, and render application failures without calling `context.exit()`.
- Project-local plugins receive the same `shared_modules` imports as commands and
  command tests.
- Opted-in text options can read stdin when explicitly passed `-`, preserving empty
  input and trailing newlines. Parsing itself remains free of stream reads.
- A reusable immediate editor operation supports explicit argv, quoted editor
  environment commands, terminal attachment with redirected stdout, and recovery
  details for failed edits.
- Static tables support terminal-aware widths, alignment, and overflow while
  preserving full content in redirected output.
- Plugins can declare typed per-command configuration with defaults. Commands
  override it by plugin namespace; aliases retain their target's configuration.

### Fixed

- Command moves preserve user source content and reject invalid source before
  creating destination directories. Atomic writes preserve existing permissions,
  honor umask for new files, and refuse occupied move destinations.
- Interactive test expectations recognize output already captured by a previous
  step, avoiding false timeouts when multiple expected messages arrive together.
- Invalid array option values and empty delimited segments produce structured
  usage diagnostics and honor the configured usage exit status, without a Zig
  error trace.

## v0.25.0 — 2026-08-24

### Added
- **`runCommand` can inject stdin.** Pass `.stdin = "Ada\n\n"` and the command
  reads exactly those bytes through `context.stdin()` and `context.prompts()`,
  reaching EOF afterwards instead of blocking on the real terminal — so a
  command that asks questions is drivable in a plain in-process test, one line
  per answer. Prompts take their line-based path because the streams the command
  was *handed* decide, not the process's descriptors: `context.prompts()` now
  reports non-interactive whenever an in-memory override has replaced stdout or
  stdin (see below), so a test binary started from a terminal can no longer
  enter raw mode and read the developer's real keyboard. Raw-mode keystrokes —
  arrows through a `select`, hidden `password` input, Ctrl-C — are not modeled
  by a byte stream and remain the PTY-backed E2E tier's job. Omitting `.stdin`
  leaves the process's own stdin in place, as before.
- **`runCommand` can set app metadata.** `.app_name`, `.app_version` and
  `.app_description` fill the context fields a real run gets from the registry's
  `Config`, so version-bearing output can be asserted against a real string
  rather than the `"unknown"` placeholder. They are applied *before* plugin
  `initContextData` hooks run, so a plugin that captures app metadata into its
  `ContextData` sees the configured values too — the bundled secrets plugin
  captures `app_name` there, and it is what namespaces stored secrets. Each
  field left unset keeps the context default.
- **`zcli.Paths` — platform-standard application directories** (ADR-0035, #820). `context.paths()` answers "where does this app put its config / cache / data on this platform?" from the **threaded `environ`**, never ambient `getenv` (which `std.fs.getAppDataDir` used before it was removed in Zig 0.16, and which pulls libc into a stack kept deliberately libc-free for static musl). `dir(kind)`, `file(kind, sub_path)`, `base(kind)`, `resolve(kind, segments)` and `home()` are **pure string functions** — no filesystem, no `io`; only `ensureDir`/`ensureFile`/`ensureParent` touch disk, and they create directories only, never the file. Locations: `$XDG_CONFIG_HOME` else `~/.config`, `$XDG_DATA_HOME` else `~/.local/share`, and `$XDG_CACHE_HOME` else `~/.cache` on Linux/BSD; the same on macOS except `cache`, which falls back to `~/Library/Caches` (macOS excludes it from Time Machine and targets it for reclamation, so a purgeable cache belongs there); `%APPDATA%\{app}` for config and `%LOCALAPPDATA%\{app}\{data,cache}` on Windows. macOS uses XDG for config and data rather than `~/Library/Application Support` — a stated CLI-ecosystem-compatibility policy, matching `gh`, `git`, `aws`, `cargo` and every other CLI a terminal user already runs, not the Apple platform convention. Two orthogonal knobs, `convention` (which variables and fallback tails — a *policy*) and `syntax` (separators and absoluteness — a property of the *filesystem*), let a caller pin a tool's own contract while still doing native host I/O; both are runtime fields, so the whole resolution matrix is testable on any host without cross-compilation. Newly created directories are `0700` on POSIX; existing directories are never re-`chmod`ed. See the new [Application paths](https://zcli.sh/docs/paths/) guide and `zcli guide paths`.
- **`addCommandTests` runs your shared modules' tests too.** Every module in
  the `shared_modules` list is now compiled as a test root of its own, so the
  `test` blocks inside a helper like `src/store.zig` run under `zig build test`
  alongside the command tests — no second `addTest` target to hand-wire, and
  no shared logic silently uncovered because only command files were tested.
  The test compile is rooted on a mirror of each module, so its tests see the
  same imports and build configuration the commands do while the module the
  project created is left untouched — one without a `target`/`optimize` (legal,
  and usually deliberate: an imported-only module inherits both from whatever
  compilation pulls it in) keeps inheriting for every other consumer, and only
  the mirror takes the pair `addCommandTests` was given. The mirror is a
  snapshot: imports, macros, include/library paths, rpaths, frameworks, and
  link objects are copied into storage of their own, so neither module can
  disturb the other's later — configure a shared module before wiring the
  tests, since what you add afterwards reaches the commands but not that
  module's own tests. Two names for one module still produce one test root.
  The one list you already pass to both `generate()` and `addCommandTests` is
  all it takes.
- **`zcli guide storage` now covers safe concurrent appending.** The topic gained
  an append-log recipe — shared locks for readers, an exclusive lock for writers,
  one record flushed inside the lock, bounded reads, and a torn trailing record
  repaired rather than propagated — with its corruption policy spelled out, the
  difference between flushing and `fsync` stated, and the line where a log stops
  being a substitute for a database. The worked example is the new
  `examples/notes/src/log.zig`; `zig build test` races appending threads, replays
  a half-written final record, and repeats both against real child processes.

- **`zcli_testing.HttpFixture` — a scripted loopback HTTP server for adapter
  tests.** Commands that talk to an API have a layer none of the three testing
  tiers reaches directly: the adapter that builds the request and parses the
  response. `HttpFixture.init` binds an ephemeral `127.0.0.1` port and starts
  serving; queue responses with `respondWith(.{ .status, .headers, .body })`,
  point the code under test at `baseUrl()` or `url("/path")`, then assert on
  `requests()` — each recording carries the method, target, headers, and a
  bounded copy of the request body. It is a real socket, so the whole client
  path runs for real with no network access and nothing stubbed. Startup,
  concurrent serving, and teardown are deterministic, and one `deinit()`
  releases the socket, the serving tasks, and every byte the fixture handed out.
- **Searchable `select` and `multiSelect`.** Set `.search = true` on either
  canonical list prompt for case-insensitive filtering. Printable characters
  other than ASCII Space filter, Backspace edits, Up/Down navigate, and the
  Space key selects or toggles while Enter selects or commits. Plain `select`
  also accepts Space like Enter; filtered-out multi-select choices remain
  selected.
- **`zcli.process` — running an external program, safely** (ADR-0034). Every real
  CLI shells out, and hand-rolling it reproduces the same four bugs: a deadlock
  once the payload outgrows a pipe buffer, unbounded capture, an ambient
  environment, and a termination value that cannot tell `exit 1` from a SIGSEGV.
  `context.process()` hands back a `Runner` wired to the command's allocator,
  `io`, and — the part that matters — the threaded `environ`; there is no
  constructor that omits it and no `getenv` inside. The stdin write and both
  output drains make independent progress, so any payload size is safe and stdin
  closes the instant the last byte is handed over; capture is per-stream bounded
  with an explicit overflow policy (`.fail` stdout, `.truncate` stderr); and
  `Program` has no implicit-PATH variant — all four variants resolve to an
  absolute path *in the parent*, so PATH never chooses the binary. On Windows the
  runner emits an explicit supported extension, refuses `.bat`/`.cmd` without an
  opt-in, and refuses a target with a supported-extension sibling, closing the
  `CreateProcessW` PATHEXT fallback. It reaps its own children by polling and
  never calls `Child.wait`/`Child.kill`, which makes stopping race-free and lets
  Windows report a full `NTSTATUS` instead of std's truncation to `u8`.
  `std.process.run` could not serve: it hard-codes `.stdin = .ignore`, so it
  cannot feed a child at all. Guide: [Running external
  programs](https://zcli.sh/docs/subprocess/).

### Changed
- **`zcli_secrets`' Linux backends now shell out through `zcli.process`.** The
  plugin carried the strongest of the framework's three hand-rolled subprocess
  runners; it is now policy on top of the shared one — which trusted directories
  a helper may come from, that the payload is a secret, and that the captured
  output is too. Behaviour is unchanged for callers, and the helper is still
  pinned to an absolute path in a trusted directory (now via `Program.in_dirs`)
  so the inherited PATH cannot choose who receives a decrypted credential on
  stdin. Internal to the plugin: `subprocess.resolveHelper` is gone, replaced by
  `subprocess.helperAvailable`, and the `pass` argv builders no longer carry an
  `argv[0]` — the runner supplies the path it resolved.

- **An interactive-only prompt guard.** `try p.requireInteractive()` before a
  prompt sequence fails with `error.NotInteractive` — before anything is asked —
  unless stdin and stdout are both terminals, which is what a command whose
  whole job is the conversation wants instead of a line-based fallback that
  answers questions the user never saw. `p.isInteractive()` asks the same
  question without erroring, for commands that branch rather than fail, and
  setting `.interactive` on a `Prompts` instance overrides the detection for
  every prompt made through it — `false` forces line mode (the prompts still
  print and still read stdin; it is not a `--no-input` switch, which has to skip
  the sequence itself). The guard reads the same decision the prompts themselves
  make, so its verdict is exactly what the next prompt would have done. Prompts
  without the guard are unchanged: the line fallback — taken whenever *either*
  stdin or stdout is redirected — stays the default.
- **`completions install` / `uninstall` now print the resolved destination, shell-quoted** (#820). The enable/disable instructions re-hard-coded the same literals as the installer, so a custom-XDG or `BASH_COMPLETION_USER_DIR` user was told to edit a `.bashrc` line pointing at a file that is not there. Both printers now take the path actually written and quote it per shell (bash/zsh `'…'` with `'\''`, fish with `\\` and `\'`, PowerShell with `''`), so a path containing a space, quote, `$`, or backtick produces a correct command rather than a broken — or executable — one. `install` also warns when a script is still present at the pre-consolidation location and would shadow the new one, and `uninstall` removes both.
- **Directories created by the `ensure*` family are `0700` on POSIX** (#820), including non-app-scoped ancestors such as `~/.local/share/bash-completion`, `~/.config/fish`, and `~/.zsh` — those usually already exist, and an existing directory's mode is never changed. There is no retroactive `chmod`: only directories newly created from now on are private.

### Changed (breaking)
- **`Stdio.stdinReader()` has been removed.** It handed out the raw
  `std.Io.File.Reader` behind stdin, which bypasses the new `stdin_override`
  and so would silently defeat injected input. Nothing in the framework or the
  bundled plugins called it, but it was public API: **migrate any external
  caller to `context.stdin()`** (or `Stdio.stdin()` directly), which returns the
  same `*std.Io.Reader` interface and honours the override. Code that reached
  past the interface for `std.Io.File.Reader`-specific state has no replacement
  by design — that state is exactly what an injected stream does not have.
- **The standalone `search` prompt has been removed.** Replace
  `p.search(.{ ... })` with `p.select(.{ .search = true, ... })` and
  `SearchConfig` with `SelectConfig`. Searchable single and multi-selection now
  share the canonical `select` and `multiSelect` APIs. Non-TTY searchable select
  output now uses `select`'s existing CRLF header instead of `search`'s LF-only
  header.
- **A relative, empty, or control-bearing `HOME` now errors instead of silently producing a CWD-relative destination** (#820). Previously the config plugin, the upgrade cache, and `completions install` all joined onto whatever `HOME` held, so a stripped environment (a systemd unit, a container, `su` without `-`, cron) yielded a config dir, cache file, and completion install path resolved against the *working directory*. Now the user-config tier is skipped, the upgrade cache is disabled, and `completions install` fails loudly rather than writing into the working directory. Set an absolute `HOME`.
- **Windows: the `%USERPROFILE%\.config\{app}\` config fallback is removed** (#820). `%APPDATA%` is now required for user-level config; when it is unset that tier is skipped. Deriving a location from `%USERPROFILE%` is a guess — `FOLDERID_RoamingAppData` can be redirected by group policy or roaming-profile configuration, and in exactly those managed environments writing to the un-redirected literal scatters data outside the profile. Move existing config to `%APPDATA%\{app}\config.*`.
- **A relative, empty, or malformed `XDG_*` value is now ignored rather than used verbatim** (#820). The XDG spec's own disposition for an invalid value is to ignore it and use the default, so resolution falls back to `~/.config`, `~/.local/share`, or `~/.cache`. A relative value previously resolved against the process CWD, which was already CWD-dependent and unintended. If you relied on one, set an absolute path or move the file.
- **A relative, empty, or malformed `%APPDATA%` / `%LOCALAPPDATA%` is now an error rather than used verbatim** (#820). Unlike XDG there is no second-choice location, so a defect in a terminal source is fatal: the config tier is skipped and the upgrade cache is disabled. Set absolute, fully-qualified values.
- **The upgrade plugin's update-check cache moves** (#820). On Windows it is now `%LOCALAPPDATA%\{app}\cache\last-update-check`, and an unset `%LOCALAPPDATA%` means no cache. **On macOS it moves for anyone with a valid, absolute `XDG_CACHE_HOME`** — the plugin previously hard-coded `~/Library/Caches` and ignored that variable entirely; users whose value is relative or empty are unaffected and stay at `~/Library/Caches`. On Linux/BSD it moves for anyone whose `XDG_CACHE_HOME` is relative, empty, or control-bearing, which was previously used verbatim. Every case self-heals with one extra update probe; the ~20-byte file at the old path is orphaned, not cleaned up.
- **bash and fish completions now install under `$XDG_DATA_HOME` / `$XDG_CONFIG_HOME` when set, and bash honours `$BASH_COMPLETION_USER_DIR` first** (#820). Those tools document XDG-rooted user completion directories and zcli previously ignored them, hard-coding `~/.local/share` and `~/.config` — so a user with a custom XDG setup got the script installed where their shell does not look. `BASH_COMPLETION_USER_DIR` takes precedence over the XDG default and is treated as a search list (`:`-separated under POSIX syntax, `;`-separated under Windows syntax, which is the form MSYS produces when it rewrites a POSIX path list for a native child); the script is written to its first entry.
- **PowerShell completions move** (#820). On POSIX the script follows `$XDG_CONFIG_HOME` when set; on Windows it moves from a `/`-joined `~/.config/powershell/…` — which was not even a well-formed Windows path — to `%APPDATA%\powershell\completions\{app}.ps1`. A `$PROFILE` line dot-sourcing the old hard-coded path will error on every shell start once the old file is gone, so update it to the path `completions install` prints.
- **Completions emit native Windows paths; a POSIX-style `HOME` is rejected rather than translated** (#820). `getInstallPath` previously joined with `/` even on Windows. MSYS2 and Cygwin convert path-like environment values to Win32 form when launching a native child, so the **ordinary Git Bash setup works**; the failure is narrow — conversion suppressed for a variable via `MSYS2_ENV_CONV_EXCL`, or a mount with no drive-letter equivalent — and yields `error.HomeNotAbsolute` with a diagnostic naming both remedies. Translating `/c/…` ourselves would mean guessing at a mount table zcli cannot read, and a wrong guess installs where the shell never looks.
- **An `app_name` that is all dots or ends in a dot is now a compile error** (#820). `app_name` scopes every `Paths` location, and Win32 strips a trailing dot from a component before the path reaches the filesystem, so `myapp.` would have resolved *outside* the app subtree. The registry now calls the same `Paths.isValidSegment` predicate the runtime uses, so the two can no longer disagree — previously such a name compiled cleanly and then failed every `Paths` call at runtime. Rename the app.

### Fixed
- **`context.prompts()` no longer trusts the process descriptors over its own
  streams.** Prompts decided interactivity by probing the real stdin/stdout
  descriptors, which say nothing about where a given Context's bytes actually
  go. With stdout captured into a buffer (or stdin injected) the probe still saw
  the terminal a test binary was launched from, so a prompt would enter raw
  mode, read the developer's real keyboard, and paint frames into a buffer
  nobody sees. `context.prompts()` now sets `.interactive = false` whenever an
  in-memory override has replaced stdout or stdin, so the streams the prompt was
  handed are the ones that decide. Captured stderr does not disqualify anything
  — a full-frame prompt paints on stdout and reads stdin. Normal runs, which
  have no overrides, still probe exactly as before.
- **A request that completed as its timeout fired no longer leaks the response.** `http.Client.request` raced the request against a timer and then called `Select.cancelDiscard`, but cancelation is delivered at the next I/O cancelation point — so a request that finished just as the timer dequeued still handed back a fully-allocated `Response`, which was then dropped without `deinit`. Every such race leaked the body and headers under a tracking allocator or any GPA-backed consumer. The race is now drained with `Select.cancel` until it returns null, deiniting any successful `Response` nobody will see, and the drain is installed as an `errdefer` immediately after the first spawn so a failed timer spawn or a canceled `await` cannot strand the in-flight request either.
- **Long `select` and `multiSelect` lists no longer re-scroll when you reverse direction.** The visible window was recomputed from the cursor on every frame, growing upward first, so pressing Up after scrolling down moved the *list* instead of the highlight: the highlighted row stayed pinned near the bottom of the window and the choices slid under it, one row per keypress, in both directions. The window is now anchored between frames and only moves when the highlight crosses its top or bottom edge, which is how every other list navigates. Wrapped choices still measure in physical rows, so a window holds whole choices that fit the terminal, and the anchor is re-clamped whenever filtering shortens the list or the terminal resizes — the highlight stays on screen either way. A terminal too short for the whole frame now gives up *chrome* instead of the answer: the highlighted choice's rows are reserved first, then the header and query rows are clipped to what is left (dropped entirely when nothing is left). Previously a three-row terminal, or a narrow one whose header wrapped, spent the whole live region on the header and query and the live region clipped the highlighted choice away — you could not see what you were about to pick. The render seams the emulator tests drive (`select_prompt.frameNode`/`frameNodeFiltered`, `multi_select_prompt.frameNode`/`frameNodeFiltered`) take the anchor as a new `*list_render.Viewport` argument; pass one per prompt, not one per frame. `list_render.viewport` is replaced by `list_render.Viewport.window`.
- **A value parsed by `zcli.http.Response.json` no longer dangles when the response is released** (#814). `std.json`'s slice-input default is `.alloc_if_needed`, so any string that needed no unescaping — which is most of them — came back as a slice *into* `Response.body` rather than into the parse's own arena. The `Parsed(T)` looked self-contained and the API said the arena owned it, but `response.deinit()` (or, under the per-command arena, the command returning) freed the bytes out from under `parsed.value`, and the payloads that happened to contain an escape hid it in testing. `json` now parses with `.allocate = .alloc_always`, so everything reachable from `.value` is genuinely owned by the parse and outlives the response it came from; the two lifetimes are independent, and the ownership contract in the module doc and the HTTP guide now says so. Unknown-field handling is unchanged. Callers that defensively copied strings out of a parse before the body went away (the `oauth-device` example did) can drop the copies.
- **Release version policy is now one checked-in, executable contract instead of duplicated workflow snippets.** `scripts/validate-version.sh` compares the root, CLI, and core umbrella manifests; README and ROADMAP release URLs/metadata; the newest dated CHANGELOG release; an expected version or either tag shape when supplied; and an actual built `zcli --version` when supplied. CI tests that public seam against deterministic drift fixtures and runs it on a locally built CLI; the release workflow runs the same file after the staged bump and against each executable release build. The post-release phase now closes the remaining publication joins too: both tags must resolve to one commit, both source archives must download and contain the same version-consistent tree, the exact eight assets and all six signed checksums must verify, a downloaded host binary must report the release version, both site installers must match the tag, and the live shell installer must resolve the just-published CLI release.
- **`scripts/release.sh` no longer reports a complete release as INCOMPLETE.** Its final verification sampled the live site exactly once, but Cloudflare Pages propagates assets independently and eventually — for a minute or so after a deploy the homepage and `/install.sh` routinely disagree about which build they are on, in *either* direction. The 0.24.0 deploy logged `version_ok=false install_ok=true` on its first attempt; a minute later the script caught the reverse skew and failed the installer check on a release that was in fact fine. The site checks now poll both together for up to two minutes, the same way `deploy-docs.yml`'s verify step already did — a single sample is a race, not a verdict. A failure to fetch the reference `install.sh` from the release tag is also reported as its own error now, instead of being indistinguishable from a genuine mismatch.
- **Dependency hardening** — Nightwatch now includes its Linux raw-errno remediation, and serde.zig includes its YAML quoted-key fix. Renovate proposes review-gated dependency updates; Zig package hashes and downloaded-release checksums remain manually verified before merge.

## v0.24.0 — 2026-07-29

### Added
- **`scripts/release.sh` — one command cuts a release, end to end** (ADR-0033). Preflight, dispatch the Release workflow, surface the single approval when the gate opens (terminal bell included), sign the draft, wait for the docs deploy, then independently verify the result: the site serves the new version, `zcli.sh/install.sh` is byte-identical to the repo's, the release carries all 8 assets, the published signature verifies against the pinned key *and* binds the tag, and the library release exists. It exits non-zero if any of that is untrue, so "the release is done" stops being a thing you assume. ADR-0023's offline key means one step of every release is irreducibly local, which is exactly why the orchestrator is a local script rather than a GitHub button: the laptop is the only participant present for the whole transaction. Re-running is always safe — every phase reads remote state (is there a tag, a draft, a published release, what does the site serve) rather than local bookkeeping, so it resumes from wherever it stopped. `--sign-only` covers the recovery path, and `--verify-only` answers "did that release actually land?" read-only, without a secret key.
- `scripts/sign-release.sh` is **removed**; its ceremony — including the `trusted_comment_binds_tag` check that `scripts/test-install-signature.sh` extracts and holds to the same matrix as the installers — now lives in `scripts/release.sh` unchanged. Two scripts is how the ceremony became a thing to remember.

### Changed (breaking)
- **Releases are cut by workflow dispatch only; the `push: tags` trigger is gone** (ADR-0033). Pushing `zcli-vX.Y.Z` or `vX.Y.Z` by hand no longer starts a release — run the Release workflow with a version instead, and CI bumps the manifests, stages them on a scratch branch, gates on the full cross-platform test + build matrix, then promotes to main and cuts both tags. The tag path was documented as a fallback and had quietly become the path in use, which is where the process problems came from: it needed the version bump merged to main *first*, which then made dispatch unusable for that version; it let the tag point at a commit the CHANGELOG did not describe (0.23.0 did, caught by eye); and two tags meant two runs and two approvals. Promoting `## Unreleased` and cutting both tags in one commit means the tag and the release notes can no longer describe different trees. A failed dispatch touches neither main nor the tag namespace, so re-running it is the recovery path.
- **A release now takes one approval instead of two.** `finalize` — the point of no return, where main is pushed and both tags are cut — is the only job carrying `environment: release`. Gating all three publishing jobs was an artifact of the two entry paths, since the tag path skipped `finalize` and left no always-present job to hold the gate. `release` publishes a *draft*, which is not public, so gating it protected nothing and cost 0.23.0 an eight-hour stall between a green build and the draft appearing; `library-release` publishes for real but cannot run without the tag `finalize` cuts. The approval also now lands *after* test and build are green. The #397 assertion that refuses to publish through an environment that has lost its required-reviewers rule is kept, in one place instead of three.

### Fixed
- **A docs deploy can no longer fail silently, and the website is built on every PR that can break it**. zcli.sh served 0.20.0 for three weeks while 0.21.0, 0.22.0 and 0.23.0 shipped, because nothing asserted that a deploy reached the site. Root cause: the `cloudflare-pages` concurrency group used `cancel-in-progress: false`, which permits only *one* pending run per group — so each newly queued deploy displaced the pending one, five in a row, each ending `cancelled` with zero jobs. One run held the group for 13.9 days waiting on a since-removed environment approval; deleting the `environment:` key did not release it, because a queued run is pinned to the workflow file at its own commit. The group is gone (serialisation was only ever a proxy for the real invariant), and the deploy now ends by asserting the live site actually serves the version just built and that `zcli.sh/install.sh` is byte-identical to the repo's — content comparisons, not status codes, since the site answers HTTP 200 for missing paths. Separately, `CHANGELOG.md` is a *website build input* (it generates the changelog page), so a repo-relative markdown link in a release entry breaks the deploy — which is how the 0.23.0 deploy died (#805). CI now builds the site on any PR touching the inputs, using the same pinned Zine as the deploy via a shared composite action, so that failure is a red check instead of a post-release incident. `version consistency` also covers `ROADMAP.md` now: the release workflow rewrites its two version lines and nothing verified them afterwards.

## v0.23.0 — 2026-07-28

Two whole-repo hardening passes (the thirteenth grade and its follow-up), closing 56 issues across correctness, security, and the build's own gates. The headline fixes: a registry that could not compile past 27 commands, write failures that exited 0 having written nothing, a terminal left stranded by segfaults and Ctrl-Z, signed-downgrade replay in both installers, and a benchmark harness that had not compiled since the Zig 0.16 migration. Several parsing and API changes are breaking — see below. Requires Zig 0.16.0.

### Added
- **A layout/render benchmark, and two size-and-speed wins it justified** (#776, #777, #778). `zig build benchmark` now covers the render path (`Layout Table 50x4`, `Render Table 50x4`), not just the parser, so the `performance budgets` CI job can gate frame cost. Acting on what it measured: the per-parse option-occurrence map was a `StringHashMap` hashing keys the compiler already knew (every lookup sits inside an `inline for` over the fields) and is now a `[fields.len]u32` — which also removes the only allocation on the duplicate-detection path, and the `error.OutOfMemory` callers had to thread through for bookkeeping that cannot fail; and the two suggestion sorts moved from `std.sort.pdq` to `std.sort.insertion`, correct for their few-dozen elements and *stable*, so equal-distance suggestions now come back in a deterministic order. Together: **18.5 KB smaller** and **`Parse Options` 0.42 µs → 0.33 µs**. The memoisation #776 proposed was built, measured at ~10% *slower* (the redundant `measure` calls are leaf text nodes where hashing a key costs more than recomputing a `displayWidth`), and dropped — the benchmark that disproved it is what shipped.
- **`meta.options.<field>.no_config` — lock a field against config files** (#788, ADR-0032). `zcli_config` discovers project-local config from the working directory, so a cloned repo or extracted archive can set the *default* for any option. For fields whose value is a trust decision — skipping a verification step, naming a trusted URL or repo — declare `.no_config = true` and the field is never filled from a config file; the CLI flag, the `env` fallback and the struct default are unaffected. The marker is comptime-checked (a typo or a non-bool value is a build error) and enforced in the registry rather than in the plugin, so no `applyConfigDefaults` hook — bundled or third-party — can populate a marked field. A marked *required* option is not satisfied by a config file naming it: the user gets "missing required option", which is the safe answer. This replaces guidance that previously lived only in a doc comment.

### Changed (breaking)
- **Every `ui.App` now also requires `pub const debug = zcli.ui.debug;` in your root source file** (#759). Zig does not route hardware faults through `root.panic` — SIGSEGV/SIGILL/SIGBUS/SIGFPE go to `root.debug.handleSegfault` instead — so the existing panic hook never covered the crash a TUI is most likely to hit. A segfault printed its stack trace *into the alternate screen*, which is then discarded: the user saw a wedged terminal and no diagnosis. The fix is one more line next to the panic hook (`Prompts.debug` / `Progress.debug` for standalone users), and the compile-time check now enforces it. `zcli init` scaffolds pick the hook up in the first release that carries it: `init` pins generated projects to a *published* zcli, and naming `zcli.ui.debug` against one that predates it would not compile — so the scaffold stays in step with its pin rather than ahead of it. In ReleaseFast, where std installs no fault handler at all, `terminal.guard` catches the four signals itself and restores before dying by the signal, so the core dump and `WTERMSIG` are preserved.

- **`zcli_secrets.get` returns a `Secret`, not a `[]const u8`** (#769). The retrieved plaintext was the one hop in the package nobody scrubbed: the backends zero every intermediate copy they make (subprocess stdin/stdout buffers, the base64 form, the Windows OS-heap blob), but the value handed back was arena-owned — and an arena is *released*, not wiped, so a decrypted token stayed legible in reclaimable pages for the rest of the process. `get` now returns a scoped `Secret` whose `deinit` zeroes the bytes before releasing them. Migration is two lines: `const token = (try …get("token")) orelse …;` becomes `var token = (try …get("token")) orelse …;` plus `defer token.deinit();`, and uses of `token` become `token.bytes`. `set` and `delete` are unchanged.
- **`-o=value` now means `value`, not `=value`** (#767). Exactly one leading `=` is stripped from a short option's attached value, so `-c=out.txt` writes `out.txt` — it used to write a file literally named `=out.txt`. GNU getopt keeps the `=`; docker (pflag) and cargo (clap) strip it, and so did zcli's own long form (`--config=out.txt`), which is the inconsistency this removes. `-cV`, `-c=V`, and `-c V` are now one spelling, in bundles too (`-vqf=archive.tgz`). A value that genuinely starts with `=` is written by doubling (`-c==V`) or as a separate token (`-c =V`). Affects any CLI whose users had come to rely on the getopt reading.
- **Numbers are decimal-only on every numeric field, not just integers** (#767). Integer options already forced base 10; floats delegated to `std.fmt.parseFloat`, a Zig *literal* parser, so `--count 0x10` errored while `--scale 0x10` quietly meant 16. Both now screen the spelling first: `0x10`, `0b101`, `0o17` and hex floats (`0x1p4`) are errors for every numeric field, `--port 010` is ten (never octal), and `_` digit separators (`--count 1_000`) are rejected — that was Zig literal syntax leaking onto the command line, and no other CLI takes it. Positional arguments moved onto the same grammar, so a `f64` positional that used to accept `1_000` no longer does. Floats keep `1.5e3` exponents and the case-insensitive `inf`/`infinity`/`nan`. The grammar is now written down in `docs/DESIGN.md` ("Numeric value grammar") and the website options guide, and it is the same predicate that decides whether a `-`-leading token is a negative number rather than a flag — previously the classifier was decimal-only while the parser was not.
- **Environment-variable values go through that same numeric grammar** (#767). An `.env`-bound `u32`/`f64` option resolved from the environment used to be parsed by `std.fmt` directly, so `MYAPP_COUNT=1_000` or `MYAPP_SCALE=0x10` could set a value no command line could. A value outside the grammar is now ignored the way any other unparseable env value is (the field keeps its default), which changes the resolved value for apps that had been feeding it non-decimal input.
- **`zcli.http.Client` is HTTPS-only for *every* request, not just credentialed ones** (#745). A plain `http://` URL now fails with `error.InsecureTransport` before a connection is opened — the same rule the client already enforced on redirect targets (`error.InsecureRedirect`), and the one its module doc already promised. A request that also carried an `Authorization`/`Cookie`/`Proxy-Authorization` header still reports the more specific `error.InsecureCredentialTransport`. Loopback (`127.0.0.0/8`, `::1`, `localhost`) remains the sole carve-out, so local servers and test fixtures are unaffected.

- **`@file` response-file expansion is now opt-in, and off by default** (#764). A leading-`@` argv token is an ordinary argument again unless the app sets `.response_files = true` in its `generate()` config. Two reasons to flip the default. Functionally, `@` is a perfectly normal argument character — `myapp install @scope/pkg`, an `@handle`, a `user@host` — and unconditional expansion turned all of them into `error.ResponseFileUnreadable` and exit 2 for every zcli app, with no switch for the author to turn off. Security-wise, expansion is an arbitrary-file-read primitive: `myapp @/etc/passwd` injects any readable file's lines as arguments, and they resurface through value-rejection diagnostics — so any app with an attacker-influenced argv token carried a file-disclosure gadget it never asked for. Apps that genuinely want compiler-style argument files opt in and lose nothing; `--` remains the per-invocation escape for a literal `@` value. When enabled, the unreadable-file error now names `--` as that escape, and an oversize file reports `is too large (limit N bytes)` (the new `error.ResponseFileTooLarge`) instead of sharing the missing-file wording.

### Fixed
- **`zig build docs` no longer clobbers a shared log file** (#763) — `zcli_docs`'s progress writer was *positional*, so `zig build docs 2>>build.log` pwrote from byte 0 and overwrote whatever preceded it instead of appending. Same class as the original ADR-0014 shared-offset P0 (#205): an inherited stderr is frequently a shared regular-file fd, and only a streaming writer honours the kernel's shared offset. This site, the matching (pipe-only, benign) one in `zcli_secrets`, and the benchmark runners now all use `writerStreaming`, and CI greps for the positional spelling so it cannot come back.
- **`zcli.http.Client` no longer risks a panic on a body read that failed without a recorded cause** (#765) — `bodyErr().?` asserted a `std` internal that nothing enforces, on the network-facing path the upgrade plugin uses. It now falls back to propagating `error.ReadFailed`.
- **The "Unknown command" diagnostic truncates a huge command path** (#790) — `myapp x x x …` ×500 joined and echoed all 500 tokens back; the echo is now capped (cut on a UTF-8 boundary) with an ellipsis, while suggestion matching still sees the full string. Also in #790: the examples dropped a dead `error.CommandNotFound => std.process.exit(1)` arm that contradicted the documented exit-code contract (`run()` already exits 3 and never returns that error), and the EPIPE-handling comment in the registry now describes the actual mechanism — `std.Io.Threaded.init` installs the no-op `SIGPIPE` handler, not Zig's start code — including the caveat that an app handing `run()` an io built with `Threaded.init_single_threaded` gets no such handler and dies by signal mid-write.
- **A guard restore mid-repaint no longer leaves the terminal with autowrap off** (#760). The diff renderer disables DECAWM (`?7l`) and opens synchronized output (`?2026h`) for the duration of a paint, and the writer buffer drains mid-frame — so a `kill -TERM`, a panic, or a Ctrl-Z during a repaint reached the terminal after the "off" and before the "on". Long shell lines then overwrote the last column instead of wrapping. Both sequences are now part of every registered restore blob and of `paint`'s error path, and the guard's blob bound is checked at compile time at the one site that composes a blob (it was previously an `std.debug.assert` with ~2 bytes of headroom — which compiles out in ReleaseFast, where an oversized blob would have been a silent `@memcpy` overrun).
- **A prompt opened inside a full-screen app no longer poisons the restore guard** (#761). The guard held a single registration slot, so the inner (hybrid) session overwrote the outer (full-screen) one: the alt-screen leave was dropped from the restore blob, the saved termios became the *already-raw* mode captured inside raw mode — a restore-to-raw, strictly worse than doing nothing — and the inner session's teardown disarmed the guard entirely, leaving the still-live outer app unguarded. Registrations are now a stack: a signal replays every live takeover outward (so the outermost, pre-raw termios wins), and closing the inner one hands the outer its own blob back.
- **Ctrl-Z during a spinner no longer returns you to an invisible cursor** (#762). Raw mode clears `ISIG`, so prompts and full-screen apps never see SIGTSTP/SIGQUIT — but progress indicators run in cooked mode, where Ctrl-Z suspended the process with `?25l` still in effect and Ctrl-\ dumped core the same way. The guard now installs both, *only* while every live takeover is cooked: SIGTSTP restores the terminal, stops by the signal, and re-enters on SIGCONT; SIGQUIT restores before the core dump.
- **`zcli_secrets` no longer lets `PATH` choose which binary receives a secret** (#768) — the Linux backends spawned the bare names `pass` / `secret-tool`, and `std.process.spawn` resolves a bare `argv[0]` against the *parent* environment's `PATH`, so an attacker-controlled entry ahead of the real install got the credential on stdin plus the whole forwarded environment. Both helpers are now resolved to an absolute path in a fixed list of standard directories (`/usr/bin`, `/bin`, `/usr/local/bin`, the NixOS system profile, Linux Homebrew, then `~/.nix-profile/bin`, `~/.local/bin`) and spawned by that path; the availability probes use the same lookup, so they no longer fork a process just to answer "is it installed". A helper installed outside those directories is now reported as unavailable — symlink it into `/usr/local/bin` — and `ZCLI_SECRETS_BACKEND` runs through the same lookup, so forcing a backend whose helper is missing gives that actionable line rather than an opaque `BackendFailure` at the first operation (the store's own readiness — session bus, initialized `pass`, locked keyring — is still never second-guessed on the override path). The ambient environment is still forwarded whole, deliberately: `pass` is a shell script that needs `PATH` to find its own `gpg`/`tree`/interpreter, so trimming would break it without closing anything (`spawn` never consults the forwarded map to resolve `argv[0]` in the first place).
- **`zcli_secrets` validates the app name, not just the secret name** (#770) — `validateName` (no NUL, no `/`, no `..`, no leading `-`) was applied to every `name` and to no `service`, leaving half of the `zcli/{app}/{name}` key namespace structurally unguarded. Both halves now go through one rule; a bad app name fails with the new `InvalidAppName` so the message points at the app rather than at the caller's key. Not exploitable before — the app name is developer-controlled — but an unguarded half is a hole waiting for the day it isn't.
- **An unknown multibyte short option no longer emits invalid UTF-8** (#766) — `myapp -é` reported the lone byte `0xC3` as the option name, because the bundle walk advanced one *byte* per step. It now advances a whole codepoint, so the diagnostic reads `Unknown option '-é'`. The rendering boundary is hardened to match: `writeSanitized` stripped only C0/DEL and forwarded everything ≥ 0x80 unchecked, so any byte that is not part of a well-formed sequence — argv is a byte string on POSIX — reached the terminal raw. Such bytes now render as U+FFFD, which also closes an overlong-encoding path (`0xC0 0x9B` for ESC) that the control-byte filter did not see.
- **`docs/DESIGN.md` no longer contradicts the parser on bundled value-taking options** (#785) — it claimed `-abf file` was rejected as ambiguous. It never was: bundling is GNU getopt, the first value-taking char ends the bundle and takes the rest of the token (or the next one) as its value, which is what makes `tar -czf archive.tgz` work. The doc now describes the shipped behavior, including the consequences authors trip on (chars after a value-taker are its value, and a following flag is never swallowed as one), and the website options guide says the same.
- **`zcli_config` no longer echoes a rejected config value** (#736) — a value that fails to parse is now reported by size, not content (`config 'app.json' has an invalid value (22 bytes) for 'api_key' — ignoring`). A config file is where a user puts a secret precisely to keep it off the command line, so a typo or a field's type changing must not print the token into CI logs or scrollback. Every config path the plugin prints — the apply-pass warnings, the project-local `note:`, the unreadable/unrecognized-file warnings, the not-found error — now renders through the diagnostic control-byte sanitizer.
- **`zcli_config` no longer leaks a multi-value option's buffer on a lenient skip** (#750) — a config list with one element that fails to coerce (`tags = ["ok", "!!bad"]` for a `[]SomeEnum`) skipped the option without freeing the buffer it had already allocated. Masked by the arena-per-command in framework use; real on any path that supplies a plain allocator.

## v0.22.0 — 2026-07-22

### Changed (breaking)
- **Doc generation is now a plugin; `generateDocs()`/`DocsConfig` are removed** (ADR-0030). The documentation generator moved out of the core build API into `zcli_docs`, the first **build-only** plugin: it wires the `zig build docs` step and ships nothing in your binary. Migration is one line — delete the `zcli.generateDocs(b, cmd_registry, zcli_dep, .{...})` call and add `zcli.builtin(.docs, .{ .formats = ..., .output_dir = ... })` to the `generate()` plugins list (same formats, same output layout, byte-identical output). Under the hood this ships a general capability: any plugin (built-in or external package) can declare a build-time tool via `PluginConfig.tool` — a host-compiled executable with comptime access to the generated registry, registered as a named build step and never linked into the shipped binary. Two smaller API notes: `PluginConfig.init` (a raw code-string field) is replaced by `PluginConfig.config`, filled via the new `zcli.config(...)` helper (`zcli.builtin(...)` callers are unaffected), and man-page `.TH` dates are now stamped when the tool runs — still honoring `SOURCE_DATE_EPOCH` — instead of being injected as a build option.
- **`upgrade` shows live progress via spinners** — the `zcli_github_upgrade` plugin now renders its phases (checking for updates, download + verify, smoke test, install) as `context.progress()` spinners instead of buffered prints that only appeared when the command finished. Progress narrative moves to **stderr** (the progress convention — piped stdout stays clean); answers (`--check` output, "already on the latest version", the completion line) stay on stdout. Breaking: spinners run on the ui engine, so an app wiring in this plugin must declare `pub const panic = zcli.ui.panic;` in its root source file (enforced at compile time; `zcli init` scaffolds already do).

## v0.21.0 — 2026-07-18

First-class single-command CLIs (ADR-0029), the `zcli init` wizard (ADR-0028), and five whole-repo hardening passes. Requires Zig 0.16.0.

### Added
- **Single-command CLIs — the root is a group** (ADR-0029). A top-level `src/commands/index.zig` is the root group's index, and an executable root index with no sibling commands *is* a single-command CLI — the `rg`/`fd`/`jq` shape. The root index gets everything a subcommand gets: typed `Args`/`Options`, `meta` validation, help (a single-command app's usage leads with `myapp [OPTIONS] <ARGS>`), completions in all four shells, `zcli tree`, and `addCommandTests`. Routing gains one rule at every depth: when path matching stops short at a group whose executable `index.zig` declares at least one positional, the remaining argv routes to it as values — `myapp World` runs the root index with `name="World"`, `app users 123` runs `users/index.zig` with `123`. Real command names always win, `--` forces a colliding word to be a value, and a group with no declared positionals keeps full "did you mean?" suggestions. A metadata-only root index is a build error (that slot belongs to `app_description`). Scaffold the shape with `zcli init --template single`.
- **The `zcli init` wizard** (ADR-0028) — everything around the skeleton, decided up front in a few keystrokes: a description prompt; the CLI-shape prompt (`--template multi|single`); the plugin picker, where selecting `github_upgrade` gets a follow-up prompt for its `OWNER/REPO` (defaulted from the git remote) instead of a `TODO` placeholder (`--upgrade-repo`); an extras step covering git (default on: `git init`, a Zig `.gitignore`, an initial commit; `--no-git`) and GitHub Actions workflows (`--github ci,release`, release preselected when `github_upgrade` was chosen — it feeds the self-updater); and one summary + confirm before anything touches disk. The scaffold now includes a README stub, and init **verifies its own output** with a real `zig build` (`--no-build` opts out), so the first command you type runs your CLI, not the compiler. The agent contract is a hard invariant: every prompt has a flag, `--defaults` answers every remaining prompt with its default (implied when stdin is not a TTY), `--yes` additionally skips the confirm, and `--dry-run` prints the plan and file list without writing.
- **`zcli gh add workflow ci`** — scaffolds a build + test GitHub Actions workflow (SHA-pinned actions), the sibling of `gh add workflow release`; both are also offered from init's extras step.
- **Global options accept `--name=value` and attached short values**, matching command options.
- **zcli_secrets hardening** — the macOS backend migrated from the deprecated SecKeychain API to SecItem, and both the macOS and Windows backends now zero plaintext copies after use.

### Changed (breaking)
- **`root.zig` is gone** (ADR-0029): the `["root"]` pseudo-path machinery is removed with no compatibility shim — a `src/commands/root.zig` is now an ordinary command named `root`. Move the file to `src/commands/index.zig` to keep single-command behavior (and gain the bare-positional routing `root.zig` never had).
- **Short options are explicit-only** (#439): a short flag now exists only when declared via `meta.options.<field>.short`. The undocumented first-letter fallback — the parser silently accepting `-v` for a `verbose` field that never declared it — is removed; help and completions only ever advertised explicit shorts. A comptime guard rejects two fields declaring the same short or resolving to the same long name.
- **`zcli init --version` is now `--app-version`** (#565): the old spelling was unreachable — the `zcli_version` plugin's global `--version` consumed it before routing ever reached init.
- Removed dead public API: both `PluginEntry` types and `parseOptionsAndArgs` (zero instantiations existed).

### Fixed
Five whole-repo audit passes (grades 8–12) closed roughly 150 issues since 0.20.0; highlights by area:
- **Parsing** — bundled short options with a separated value mis-parsed (#427), and a bundle could drop its trailing value-taker; global options now honor the `--` terminator; an optional positional no longer steals a required token, and a non-trailing defaulted positional falls through on parse failure; a boolean's `--no-X` negation colliding with a real field is rejected at comptime.
- **Plugin lifecycle** — `onStartup` was never dispatched (#428); `postExecute` now also runs on the unhandled-error path; an `onError` hook that itself fails keeps the original error; a mistyped subcommand's CommandNotFound routes through `onError` hooks; command options shadowed by plugin globals are a comptime error.
- **Help & friends** — `--version` on a command group prints the version instead of group help; hidden groups no longer leak into help or completions; "did you mean?" suggestions are relevance-gated; completions escape short-option characters and skip value-taking global options' values.
- **Terminal & UI** — SS3 arrow decoding, CSI desync on modified arrows, wide-grapheme tears at clip and scroll boundaries, grapheme-cluster-granular text editing, Spinner/MultiBar lifecycle races, prompts double-free and SIGWINCH handling, the editor prompt restoring raw mode on error, Windows console code pages restored in `context.exit`, and a console resize can no longer wedge Windows input.
- **Robustness** — a broken pipe at the final buffered flush exits 141, not 0; scaffolder edits are atomic and reject splices that would produce non-compiling Zig; generated-code injection is closed for plugin config strings, scaffolded descriptions, and plugin names; the release command's commit/tag/push sequence is recoverable and idempotent.

## v0.20.0 — 2026-07-15

The terminal-native layout engine (ADR-0013), the migration of the interactive packages onto it, and its growth into a full-screen TUI toolkit (ADRs 0015–0020). Requires Zig 0.16.0.

### Added
- **Required options** — a non-`bool`, non-optional, non-array `Options` field with no default (e.g. `region: []const u8`) is now a **required option**: the type says a value must be provided. "Required" means absent after *every* source — the CLI flag, a declared `.env` variable, and `zcli_config`'s config file all satisfy it; only if none did does the command fail with `Missing required option '--region'.` plus a usage hint. Help marks these `(required)`, shows them in the usage line (`app cmd --region <value> [OPTIONS]`), and lists enum choices for both options and positional args (`one of: dev, staging, prod`). (This shape was previously a compile error — see the breaking note below.) The `zcli add option <cmd> <name> --type T` scaffolder (and the interactive wizard) create a required option when no `--default`/`--nullable` is given.
- **Enum value suggestions** — a mistyped enum value (positional arg or option) now gets a `Did you mean 'staging'?` hint alongside the `one of: …` choice list, using the same edit-distance engine as unknown-command/option suggestions.
- **`zcli.ui`** — a terminal-native layout engine for CLI/TUI hybrid apps: a static stream flowing into scrollback plus a diffed live region (`app.emit()` / `app.frame(node)`). Immediate-mode node trees (box/text/spacer/custom, `fit`/`len`/`fill` sizing), viewport clamping, resize re-layout including reflow of the visible static tail, real-cursor placement for line editors, and plain-line degradation when piped. `context.ui(.{})` returns a pre-wired `ui.App`.
- **Full-screen TUI mode** — `context.uiFullScreen(.{})` / `App.initFullScreen` run the same layout engine on the alternate screen with raw input and an `App.run` event loop (`view` builds the tree, `update` handles a key/resize/mouse/focus/paste event or a deadline-scheduled `null` tick, an optional post-frame hook places the hardware cursor). The screen and scrollback are restored on exit; requires a `pub const panic = zcli.ui.panic` hook (checked at compile time). (ADR-0015)
- **Focusable widgets** — `ui.widgets.TextInput`, `Select`, `Checkbox`, and `Button`: immediate-mode structs with a `view`/`handle` contract where `handle` returns whether it consumed the key (the whole routing model), caller-owned focus via `focusNext`/`focusPrev`, hardware-cursor placement, and click-to-focus. `Select` supports multi-line / wrapped options. (ADRs 0018–0019)
- **`ui.widgets.Table`** — a read-only data grid: `Dim`-sized columns (`.fit`/`.len`/`.fill`, distributed by the layout engine), a themed header band, a selectable/scrolling body with PgUp/PgDn paging, cell truncation, and overflow arrows. Adds `.pageup`/`.pagedown` to the terminal key parser (`CSI 5~`/`6~`). (ADR-0021)
- **`ui.widgets.Tabs`** — a stateless tab-bar row (the chrome only; the caller owns the content panes): a strip of labels with the active one themed apart from the muted rest, ←/→ moving the active tab with wrap-around and number keys `1`-`9` jumping directly, over a caller-owned active index. `Tab` is never consumed, so it stays reserved for focus navigation. (ADR-0021)
- **`ui.widgets.TextArea`** — a multi-line text field over a caller-owned buffer, sharing `TextInput`'s codepoint-granular editing over a buffer with embedded `\n`s. Soft-wraps at the granted width (the same grapheme/ANSI-aware wrap machinery `Select` uses), ↑/↓ move by *visual* row and Home/End to the row's ends, Enter inserts a newline, PgUp/PgDn page by the field height, and the view scrolls to keep the caret visible. The caret is the real hardware cursor via `cursor_out` (a reverse block is the fallback). Renders through a `custom` leaf so wrap sees the granted width and the caret's absolute cell is reported. (ADR-0021)
- **`ui.widgets.FocusRing(State)`** — a comptime focus-routing helper that derives the ring from `State`'s widget fields (any field whose type has a `handle` method) in declaration order: a reified `Focus` enum, wrapping `next`/`prev`, and `dispatch(state, focus, key, extras)` that routes a key to the focused widget and returns *consumed* (`extras` supplies each multi-arg widget's extra args, and must cover every multi-arg widget since dispatch compiles all arms). Sugar over the ADR-0018 switch — no framework loop, no registry, fully bypassable; generalizes `focusNext`/`focusPrev`. `examples/form.zig` drops its hand-written `Field` enum and dispatch switch for it. (ADR-0021)
- **Scrollbar indicator** — an opt-in `scrollbar: bool` on `viewport` `ViewportOpts` and `Select`/`Table` `ViewOpts`. Off by default (so content width stays stable as data grows); when on, it reserves a 1-cell right gutter and paints a proportional thumb — a dim track (`prompts.hint`) with a brighter thumb (`surface.border`), length ∝ visible/total (min 1 cell) and position ∝ scroll/(total−visible), touching the top at the first row and the bottom at the last. On `Select`/`Table` the scrollbar replaces the overflow arrows in the same gutter (the richer indicator for the column). No new theme tokens; the thumb math is a shared, unit-tested pure function. Closes the ADR-0021 widget-catalog arc. (ADR-0021)
- **Overlays, viewports, and popups** — a `stack` z-layer direction with `center` for modals, `viewport` for content taller than its window, and `probe`/`positioned`/`anchored` for popups that flip above and clamp on screen; plus opt-in `mouse`/`focus`/`paste` events. (ADRs 0016–0019)
- **Theme-derived style defaults** — every styling default derives from the root `zcli_theme` at compile time: a new `surface` token group (`border`, `panel`) styles full-screen chrome, `ui.panel` and bordered boxes need no call-site `Style`, and `ui.role(r)` resolves a palette role in one word. (ADR-0020)
- **`progress.MultiBar`** — stacked labeled bars for parallel work with thread-safe updates.
- vterm supports DECAWM (private mode 7).
- `zcli.FieldInfo` gained a `complete` field carrying a field's `.complete` completion source, unifying the framework's per-field metadata behind a single comptime projection that both help and completions render from.
- **`initContextData` plugin hook** — an optional `pub fn initContextData(data: *ContextData, context: anytype) !void` that runs once per invocation, after the framework fills the core context fields and before any lifecycle hook, so a plugin can capture borrowed references off the context (allocator, io, app_name, environ, streams) into its `ContextData`. Its `context.plugins.<id>` methods then serve calls without the command re-threading `context`. Pairs with `deinitContextData` (both require `ContextData`; declaring either without one is a compile error). Cleanup on a failed init is the caller's `deinit`, so `deinitContextData` must be safe on default-valued data.

### Changed (breaking)
- **Options contract**: a non-`bool`, non-optional, non-array `Options` field with no default used to be a *compile error* ("required values belong in `Args`"). It now compiles and means **required option** (see Added). Pre-1.0 this only affects code that was relying on that shape being rejected — no runnable app could have shipped one. `Args` positionals are still the right home for a value that must appear on the command line in a fixed position.
- **progress**: rebuilt as an instance API (ADR-0014, mirroring Prompts): `@import("progress")` is the `Progress` type bundling writer/`io`/allocator/theme, with `.spinner()`/`.progressBar()`/`.multiBar()` constructors — in commands, `context.progress()`. Indicator types are no longer writer-generic and gained idempotent `deinit()`; `setText` → `setMessage`, `stopAndPersist` → `persist`; `SpinnerConfig.hide_cursor` removed (the engine owns the cursor); piped bars print one finish summary line instead of a line per update.
- **prompts**: the `text` Preview callback returns one line of plain text from the prompt's frame arena (was: writes raw styled bytes) and is styled with the theme's hint token; `number`'s range errors render inside the prompt frame instead of scrolling past it. Rendering is engine-based throughout — navigation repaints only changed cells, long input wraps correctly, and answered lines persist as static output.
- **`zcli_secrets` method signatures**: `get`/`set`/`delete` on `context.plugins.zcli_secrets` no longer take `context` — the plugin now captures what it needs via `initContextData`. `context.plugins.zcli_secrets.get(context, "token")` becomes `context.plugins.zcli_secrets.get("token")` (same for `set`/`delete`).
- **The `ui.panic` hook is now required for *every* `ui.App`, not just full-screen.** A hybrid `App` — the substrate under every `prompts` prompt and `progress` indicator — hides the cursor and rides the caller's raw mode, so a panic mid-frame (an `unreachable`, an OOM, a caller's `validate`/`preview` callback) that skips `deinit` would strand the terminal. `App.init` now compile-time-enforces `pub const panic = zcli.ui.panic;` in the root source file, the same check `initFullScreen` already carried. Standalone `prompts`/`progress` users add `pub const panic = Prompts.panic;` / `Progress.panic;` (both re-export it); zcli apps use `zcli.ui.panic`. A missing hook is now a build error, not a runtime wedge.

### Fixed
- **A panic mid-prompt stranded the terminal in raw mode** (#288) — a panic inside a hybrid prompt/progress frame (or a caller callback reached from one) ran neither `defer app.deinit()` nor a signal handler, so the guard's raw/cursor restore never fired and the shell was left raw with the cursor hidden until `reset`. The `ui.panic` hook that fixes this is now compile-time-required for every `App` (see Changed), closing the gap that made it "recommended" for hybrid.
- **A signal in the gap before a prompt's first frame left the terminal raw** (#322) — a prompt enables raw mode before building its `App`, but the restore guard was only armed on the first frame, so an external `SIGTERM` in the few allocations between the two skipped restoration. `App.init` now arms the guard the moment it is handed the caller's raw mode (`hybrid_raw`), covering the window.
- **Broken pipe** — `yourcli cmd | head` (a downstream reader closing the pipe early) now exits quietly with status 141 like a well-mannered unix program, instead of printing `error: WriteFailed` and a return trace; cross-platform (no SIGPIPE handling), so Windows behaves identically.
- **A signal mid-prompt left the terminal in raw mode** — an external `SIGTERM`/`SIGINT`/`SIGHUP` (a `kill` from another shell) while a prompt was active skipped the prompt's `defer raw.disable()`, so the async-signal-safe restore guard re-showed the cursor but never put termios back — the shell was stuck with no echo/line-editing until `reset`. Prompts now register their raw mode with the guard (`App.init`'s new hybrid `hybrid_raw`, the single arm/disarm site), so the signal handler restores termios too; and `select`/`search` no longer fabricate index 0 when raw mode fails to enable (they surface the error instead of "choosing" an item the user never saw).
- **HTTP client refuses `https→http` redirects to non-loopback hosts** — a redirect whose target URL is plain `http://` and not loopback now fails with `error.InsecureRedirect` instead of following it; minisign + checksum already protect integrity, but this closes the downgrade path belt-and-suspenders.
- **Help blank line after COMMANDS** — for a command that is both executable and a group (exec+group), the blank line separating the COMMANDS list from the follow-up "run --help for more" hint was dropped; `showSubcommands` was writing the trailing `"\n"` through the markdown formatter, which swallowed it (same root cause as the OPTIONS/ARGUMENTS row fix in #263).
- **`examples/fullscreen.zig` keyboard selection clipped on a short terminal** — walking the process table's selection down parked it *one row below the view*: pressing ↓ past the last visible row scrolled the window but kept the highlight off screen (it only reappeared on ↑). The example hand-counted a fixed `visible_rows = 8` and passed it to both `Table.view` and `Table.handle`; on a terminal too short to fit the header + 8-row window plus the demo's chrome (title, tab bar, blank, status, padding — ~6 rows), the surrounding box clipped the table's bottom body rows while the widget still believed it owned all 8, so `scrollFor` happily parked the selection on a row the layout never painted. The example now measures instead of counting: the table node fills the vertical gap, `ui.probe` reports how many rows it actually got, and each frame derives the window as `probed.h − header_rows` (shared by `view` and `handle`, so they never drift) — the idiom to reach for over a chrome-counting constant. Widget-level golden tests reproduce the demo's shape at a short height and assert the highlighted row stays painted while the selection walks to the bottom. (ADR-0021)
- **`ui.widgets.Table` click-to-select off-by-one** — clicking a table row selected the row *below* the cursor in the full-screen demo. Two things stacked: mouse reports are 1-based cells while surfaces are 0-based, and `Table.view` paints its column header as the table's first row inside the same rect `probe` reports — so a hand-rolled `row = click_y - rect.y` was off by one on both counts. Added `Table.rowAt(rect, y) ?usize`, which maps a 0-based click row through the header offset and the scroll window (and rejects clicks on the header or below the table), so click-to-select is one call with no layout magic numbers. `examples/fullscreen.zig` now uses `ui.probe` + `rowAt` (the same click-hit-test idiom `form.zig`/`popup.zig` already use). (ADR-0021)

## v0.19.0 — 2026-07-05

Hardening and tooling release. Requires Zig 0.16.0.

### Added
- **Command-authoring tools in the meta-CLI**: `zcli add option/arg/group/plugin` and `zcli mv`/`zcli rm` restructure command files in place via an AST splice engine — no JSON blobs, no regeneration.
- **`zcli guide`** — version-matched, topic-based reference for the framework's idioms; `zcli init` scaffolds an `AGENTS.md` that points AI agents at it.
- **`zcli_secrets` plugin** — opt-in credential storage in the OS keychain (macOS Keychain, Linux Secret Service, Windows Credential Manager), no plaintext fallback.
- **HTTP client** with safe defaults over `std.http.Client` (credential headers stripped on cross-origin redirects), plus a canonical `ghauth` example showing the secrets + auth idiom.
- **Arena-per-command allocator** for `execute()` and `context.fail()` for friendly, stack-trace-free command errors.
- Windows joins the first tier: unit tests and the full e2e suite (interactive tier via a ConPTY backend) run on Windows CI, `upgrade` self-replaces correctly on Windows, and the console is put into UTF-8 mode so multibyte I/O round-trips.

### Fixed
- Two full-repo audit passes burned down 50+ findings: memory leaks in the parse pipeline, a PTY-harness deadlock, vterm out-of-bounds on resize, comptime build errors that now name the offending command, config command-scoping applied to TOML/YAML (was JSON-only), and legible errors instead of `exit(1)` throughout the build API.

### Changed
- `generate()`/`generateDocs()`/`addCommandTests()` take typed configs and derive the zcli module themselves.
- The 2,460-line registry was split into focused submodules; zcli no longer re-exports all of serde.
- Releases are gated on the full test suite (including native Windows), and CI actions are pinned to SHAs.

## v0.18.0 — 2026-06-30

The Zig 0.16 release — the largest since the project started. **Breaking: requires Zig 0.16.0** (the new `std.Io` model).

### Added
- **`zcli dev`** — watches your source and rebuilds on change, with restart-on-change for a running binary (native fs events via kqueue/inotify/FSEvents).
- **`zcli tree`** — prints the command hierarchy, sharing the framework's own discovery logic.
- **Interactive wizard** for `zcli add command`, plus declarative flags for scripted use.
- **Interactive prompts** (text, confirm, select, multi-select, password, search, number, editor), config file support for TOML and YAML with per-command scoping, and command aliases.
- Apps can name their generated `Context` type for full editor autocomplete in commands.
- End-to-end test suite for the meta-CLI; docs website; Windows console backend and a libc-free terminal stack (fully static musl builds on Linux).

### Changed
- The monolithic interactive package was split into focused, standalone packages: `zinput`, `terminal`, `vterm`, `zprogress`, `ztheme`.
- `vterm` was removed from zcli's public re-exports — it's a testing tool, available directly.
- `zcli.builtin(.help, .{})` shortcut for enabling built-in plugins.

## v0.14.0 – v0.17.0 — 2025-10-23 to 2025-11-21

Zig 0.15.1 era. Windows support landed (v0.15.0), `std.posix.getenv` was dropped for portability, repeated short options for array types were fixed, commands gained support for C dependencies and command-specific imports (v0.16.0), and a completions memory leak was fixed.

## v0.1.0 – v0.13.1 — 2025-10-09 to 2025-10-19

The foundation, built in ten days: build-time command discovery and routing, the plugin system (help, version, not-found, completions, config, upgrade), shell completions, hidden commands, shared modules, the `zcli` meta-CLI with `init`/`release`/`upgrade`, and the `curl | sh` install script. The dual-tag release scheme (`v*` library / `zcli-v*` CLI) was established during the 0.11–0.14 series.
