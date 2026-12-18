# zArgParser

An argument parser for Zig with a spec opinionated enough to document in
five lines. `argv` in, typed buckets out: `exe`, `shortOptions`,
`longOptions`, `argv`.

Exists because I was about to port a bash script and realized I'd written
an arg parser for the hundredth time. So I wrote it once, properly, with
tests, and now nobody has to.

## The spec

- `--Name=Value` or `--Name="Value with spaces"` is the **only** value
  syntax. `--key val` does not exist. Everything right of `=` is the
  value, everything else is positional — zero ambiguity, ever.
- `-x` clusters are **bit flags only**. `-xfv` means x, f, and v are all
  present. Shorts never carry values.
- `--` ends option parsing; everything after it is positional `argv`.
- Keys are case-sensitive: `--Name` ≠ `--name`.
- `--key` gives `value = null`, `--key=` gives `value = ""`.
- Duplicates append: `--Key=val --Key=ballz` is two `LongOption` entries,
  `getLongOption` returns the first.
- A bare `-` is silently dropped. Not a flag, not positional, just gone.

Yeah, `-f` could mean freudian, fileout, or fuse — that's the whole point.
`--fileout=` can only mean fileout. Verbose beats cryptic.

Want `-x value` anyway? You can, by matching the flag's index in the
`shortOptions` blob to the same index in `argv` — see
`Partner.parseIter` in `main.zig` for a live demo, including why it's
fragile (every short char eats a slot, booleans included).

## Usage

```zig
const std = @import("std");
const ArgParser = @import("zargparser").ArgParser;

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator(); // Result slices live in the arena
    const rawArgs = try init.minimal.args.toSlice(allocator);

    const parser = try ArgParser.init(init.arena);
    const args = try parser.parse(rawArgs);

    if (args.isEmpty() or args.doesShortOptionExists('h')) {
        // ... print help
        return;
    }

    const nameOpt = args.getLongOption("Name");   // ?LongOption
    const name = if (nameOpt) |o| o.value else null; // ?[]const u8

    for (args.longOptions orelse &.{}) |opt| { /* raw iteration also fine */ }
    for (args.argv orelse &.{}) |pos| { /* positionals */ }
}
```

`Result` helpers: `isEmpty()`, `doesShortOptionExists(u8)`,
`getLongOption([]const u8)`, `doesArgvExists([]const u8)`.
Or skip the helpers and `for` over the slices yourself — your call.

## Layout

- `src/zArgParser.zig` — the library (`ArgParser`, `Result`, `LongOption`)
- `src/main.zig` — "Partner Creator" demo: same `Result` consumed two
  ways (helper methods vs raw iteration), plus the `-x value`
  index-matching trick behind `--iter`

Not a getopt. Not trying to be. Fork it and implement your own spec if
this one offends you.
