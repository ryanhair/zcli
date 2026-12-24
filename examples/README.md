# Examples

Every directory here is a small, complete zcli app that depends on this repository the way your project would. `zig build test` at the root builds and tests them all, and `zig build test-vault` runs one.

| Example | Shows |
|---------|-------|
| [**tasks**](tasks) | The app in the README's demo: nested commands and aliases, prompts, progress, a theme, JSON storage, config files, completions, and generated docs |
| [**ghauth**](ghauth) | An API token in the system's credential store, then `zcli.http` to use it |
| [**oauth-device**](oauth-device) | Signing in with GitHub's OAuth device flow |
| [**notes**](notes) | JSON storage, a log several processes can append to, and a local plugin |
| [**repostat**](repostat) | Calling an HTTP API and reading typed JSON |
| [**ext-plugin**](ext-plugin) | A plugin from another package |
| [**vault**](vault) | Secrets, config defaults, computed completions, and password prompts together |
| [**options-features**](options-features) | Required, repeatable, validated, and mutually exclusive options, and custom types |
| [**prompts-features**](prompts-features) | The `password` and `multiSelect` prompts |
| [**testing-demo**](testing-demo) | Tests of commands, of a helper, and of the built program |
| [**upgrade-demo**](upgrade-demo) | An `upgrade` command backed by GitHub releases |

Building something with zcli? Open a PR to add it here.
