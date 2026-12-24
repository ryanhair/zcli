# options-features

A small `options-features` CLI whose only job is to exercise option-parsing features
that had no example anywhere in the repo:

- **`deploy`** — a required option (`--region`, satisfiable by `--region`,
  `$DEPLOY_REGION`, or config), a multi-value/array option (`--tag`,
  repeatable), enum arrays (`--zone primary,canary`, also `$DEPLOY_ZONES`), a per-field `validate` hook (`--replicas`, range-checked), and a
  custom `parse` type (`--timeout`, `"30s"`/`"5m"`/`"1h"`).
- **`export`** — `meta.exclusive` (`--json`/`--yaml` are mutually exclusive)
  and a directional `meta.options.<field>.requires` (`--format` only makes
  sense alongside `--output`).

```
options-features deploy api --region us-east-1 --tag env=prod --replicas 5 --timeout 2m
options-features export --json
options-features export --output state.txt --format text
```

Each `--tag` occurrence is one literal value: `--tag "owner=a,b" --tag env=prod`
produces two entries. Array options only split values when their metadata declares
an explicit `.delimiter` (for example, `.delimiter = ','`); it is not the default.

## Build

```
zig build
./zig-out/bin/options-features --help
```

## Shared command helpers

`deploy` and `export` both import the `Duration` type from
`src/commands/_deployment.zig`. The underscore keeps the file from being a
command, and its tests run with everything else.

```sh
zig build test
./zig-out/bin/options-features deploy api --region us-east-1 --zone primary,canary
./zig-out/bin/options-features export --timeout 2m
```
