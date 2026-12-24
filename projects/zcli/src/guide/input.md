# input

A field's type decides how it is parsed:

  name: []const u8            required
  name: ?[]const u8 = null    optional
  count: u32 = 1              has a default
  force: bool = false         --force and --no-force
  level: enum { low, high }   one of the names, with "did you mean"
  tag: []const []const u8     repeatable; as the last argument, takes the rest
  wait: Duration              any type with `pub fn parse(text: []const u8) !T`

A field `dry_run` is the option `--dry-run`. Every problem with the input is
reported at once, and execute only runs when there are none.

Metadata, under `meta.args.<field>` or `meta.options.<field>`. A plain string is
short for `.description`:

  .description   help text
  .validate      fn (value) ?[]const u8, returning what is wrong
  .complete      .file, .dir, or fn (ctx, partial) ![]const zcli.Candidate
  .secret        never print the value

Options also take:

  .short         .short = 'f'
  .name          a different long name
  .env           an environment variable to fall back to
  .delimiter     split each value, .delimiter = ','
  .requires      .requires = .{.output}, options that must come with this one
  .stdin         `--body -` reads the value from stdin
  .no_config     never fill this from a config file

`meta.exclusive = .{.{ .json, .yaml }}` allows at most one of a set.

A value comes from the command line, then the environment, then the config
file, then the default. `app <command> --explain` shows which one each value
came from, without running the command.
