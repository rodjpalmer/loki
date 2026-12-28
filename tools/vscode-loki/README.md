# Loki for Visual Studio Code

Syntax highlighting, `.loki` file icon, editing support and snippets for **Loki**, the scripting language in this repository.

- Highlighting for keywords (`class`, `struct`, `with`, `const`, `defer`, `try`, `catch`, `switch!`, `test "..." { ... }`), sized scalars (`i8`..`i64`, `u8`..`u64`, `f32`/`f64`), `sizeof`/`from_bytes`, result types (`T!`), `@tag` annotations, `?.` / `??` null-safety, `|>` pipes and `from ... |> ...` query pipelines, comprehensions, raw backtick strings, `0b` binary and `0x` hex literals, `#!` shebangs, enums (`Tile.Empty` and `.Empty`), strings with escapes (`\u00e9`, `\U0001F600`, `\x41`), rune literals, and glob patterns inside `like` / `ilike` strings (`*`, `?`, `[a-z]`)
- `.loki` dark and light SVG file icons
- `//` and `/* */` comment toggling, bracket matching, auto-closing quotes/backticks/brackets, indentation after `{` and `case ...:`
- Snippets: `class`, `struct`, `with`, `interface`, `enum`, `func`, `funcerr`, `fn`, `for`, `forrange`, `foreach`, `formap`, `while`, `if`, `defer`, `trycatch`, `switch`, `switch!`, `typeswitch`, `switchlike`, `test`, `query`, `comp`, `spawn`, `sdlgame`, `audioinit`, `audioinst`, `audiopat`, `import`, `importas`
