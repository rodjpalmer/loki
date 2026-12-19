# API — `loki:argparse`

Python-style CLI argument parser written in Loki and embedded in every VM (zero DLLs). Source of truth: [`loki/argparse.odin`](../../loki/argparse.odin).

```c
#!/usr/bin/env loki-cli
import "loki:argparse";
import "loki:sys";

int! main() {
    auto p = argparse.parser("assettool", "Process game assets", "1.0.0");
    p.flag("verbose", "v", "Verbose output");
    p.int_option("jobs", "j", 4, "Worker count");
    p.option("format", "f", "json", "Output format", false, ["json", "pack"]);
    p.positional("input", "Input file path");

    auto args = try p.parse(sys.args());
    if (args.help_requested || args.version_requested) {
        print(args.help_text);
        return 0;
    }
    print(args.get_string("input"), args.get_int("jobs"), args.get_bool("verbose"));
    return 0;
}
```

## Creating a Parser

| Signature | Notes |
|---|---|
| `Parser parser(string prog, string description = "", string version = "")` | creates a new parser (sets up `-h`/`--help`, and `-V`/`--version` when `version` is non-empty) |

## Defining Arguments (`argparse.Parser`)

| Method | Notes |
|---|---|
| `void flag(string name, string short_opt = "", string help = "")` | boolean flag (`-v`, `--verbose`, `--no-verbose`, bundled `-vf`) |
| `void count(string name, string short_opt = "", string help = "")` | counting flag (`-vvv` → `get_int(name) == 3`) |
| `void option(string name, string short_opt = "", string def_val = "", string help = "", bool required = false, string[] choices = [], string metavar = "")` | string option (`--opt val`, `--opt=val`, `-o val`, `-oval`) |
| `void int_option(string name, string short_opt = "", int def_val = 0, string help = "", bool required = false, string metavar = "")` | integer-validated option |
| `void float_option(string name, string short_opt = "", float def_val = 0.0, string help = "", bool required = false, string metavar = "")` | float-validated option |
| `void multi_option(string name, string short_opt = "", string help = "", string metavar = "")` | repeatable option (`-I a -I b` → `get_list(name)`) |
| `void positional(string name, string help = "", bool required = true, string def_val = "", string[] choices = [])` | positional argument |
| `void rest(string name, string help = "", bool required = false)` | variadic remaining positional arguments (`get_list(name)`) |
| `Parser subcommand(string name, string desc = "")` | registers a nested subcommand parser (e.g. `mytool build --release`) |

## Parsing & Help

| Method | Notes |
|---|---|
| `Parsed! parse(string[] argv)` | parses `argv`; supports `--` end-of-options separator; returns `.Invalid` with usage on bad flags/types/choices/missing args |
| `string format_usage()` | one-line usage string |
| `string format_help()` | full formatted help text with aligned columns, defaults, and choices |

## Reading Results (`argparse.Parsed`)

| Field / Method | Notes |
|---|---|
| `bool help_requested`, `bool version_requested`, `string help_text` | populated when `-h`/`--help` or `-V`/`--version` is passed |
| `string command`, `Parsed sub` | matched subcommand name and its parsed result |
| `bool has(string name)` | `true` if explicitly provided on the command line |
| `bool get_bool(string name)` | boolean flag value |
| `string get_string(string name)` | string option or positional value |
| `int get_int(string name)` | `int_option` or `count` value |
| `float get_float(string name)` | `float_option` value |
| `string[] get_list(string name)` | `multi_option` or `rest` values |
