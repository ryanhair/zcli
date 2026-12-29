## What & why

<!-- One or two sentences: what changed, and why. Keep the PR to one logical change. -->
<!-- Routine PRs squash-merge. Use a conventional, imperative squash-commit subject (for example, "docs: clarify release policy"). -->

## Testing

- [ ] `zig build test` passes
- [ ] If this touches the build system, `zig build build-examples` still passes (examples are drift detectors — update them in the same PR if they break)
- [ ] If this changes the zcli command or `zcli.app`, `zig build e2e` passes
- [ ] Added or updated tests covering the change

## Docs

- [ ] Updated `zcli guide` (`projects/zcli/src/guide/`), the website, and the READMEs if user-facing behavior changed
- [ ] Added an ADR under `docs/adr/` if this is a significant design decision
