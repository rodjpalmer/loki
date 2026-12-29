# API — `loki:regex`

Regular expressions backed by Odin's `core:text/regex`. Zero extra DLLs, thread-safe, registered in every VM. Source of truth: [`loki/regex.odin`](../../../loki/regex.odin).

```c
import "loki:regex";

void! main() {
    regex.Regex re = try regex.compile(`([a-z]+)=([0-9]+)`, "i");
    regex.Match m = re.find("HP=42 MP=18");
    if (m != null) print(m.groups[1], m.groups[2]);
}
```

## Flags

Pass a string containing any combination of:
- `i` — case-insensitive
- `m` — multiline (`^` and `$` match line boundaries)
- `u` — Unicode rune matching
- `x` — ignore unescaped whitespace and `#` comments

## Types

| Class | Fields |
|---|---|
| `regex.Match` | `string text`, `int start`, `int end`, `string[] groups` (`groups[0]` is the full match; `groups[1..]` are capture groups) |
| `regex.Regex` | `string pattern`, `string flags` (copyable across `spawn` workers; compiled bytecode is cached automatically) |

## `regex.Regex` Methods

| Signature | Notes |
|---|---|
| `bool is_match(string text)` | `true` if the pattern matches anywhere in `text` |
| `Match find(string text)` | first match, or `null` |
| `Match[] find_all(string text)` | all non-overlapping matches |
| `string replace(string text, string replacement)` | replace first match (`$0`..`$9` substitute capture groups, `$$` writes literal `$`) |
| `string replace_all(string text, string replacement)` | replace all matches |
| `string[] split(string text)` | split `text` around matches |

## Top-Level Functions

| Signature | Notes |
|---|---|
| `Regex! compile(string pattern, string flags = "")` | validates pattern & flags; returns `.Invalid` on bad syntax or unknown flag |
| `bool! is_match(string pattern, string text, string flags = "")` | one-shot match test |
| `Match! find(string pattern, string text, string flags = "")` | one-shot first match (or `null` on no match) |
| `Match[]! find_all(string pattern, string text, string flags = "")` | one-shot find all |
| `string! replace(string pattern, string text, string replacement, string flags = "")` | one-shot replace first |
| `string! replace_all(string pattern, string text, string replacement, string flags = "")` | one-shot replace all |
| `string[]! split(string pattern, string text, string flags = "")` | one-shot split |
