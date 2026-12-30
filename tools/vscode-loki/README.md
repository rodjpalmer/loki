# Loki for Visual Studio Code

Syntax highlighting, `.loki` file icon, editing support and snippets for **Loki**, the statically typed scripting language in this repository.

## Features

- **Syntax highlighting**:
  - Keywords: `class`, `struct`, `with`, `interface`, `enum`, `const`, `defer`, `yield`, `try`, `catch`, `switch!`, `test "..." { ... }`, `spawn`, `signature`, `alias`, `extern`
  - Types: sized scalars (`i8`..`i64`, `u8`..`u64`, `f32`/`f64`), fixed-size inline arrays (`T[N]`), slices (`T[]`), maps (`map[K]V`), result types (`T!`), and compile-time generics (`Pool<T>`, `Box<Pair<int, string>>`)
  - Built-ins & reflection: `sizeof`, `from_bytes`, `type_of`, `find_type`, `items_of`, `keys_of`, `@tag` annotations
  - Null safety & operators: `?.`, `??`, `..` range/spread, `|>` function & query pipes
  - Unified queries & comprehensions: `from ... as ... |> where | [left] join ... on | derive | group ... aggregate | distinct [by] | order ... asc|desc | skip | take | select | union [all] | intersect | except | to_batch`, plus `count`/`sum`/`avg`/`bucket` and `[x for x in xs if ...]`
  - Literals: raw multiline backtick strings, `0b` binary / `0x` hex / `_` numeric separators, `#!` shebangs, enums (`Tile.Empty` and `.Empty`), UTF-8 escapes (`\u00e9`, `\U0001F600`, `\x41`), rune literals, and glob patterns inside `like` / `ilike` strings (`*`, `?`, `[a-z]`)
- **`.loki` dark and light SVG file icons**
- **Editor ergonomics**: `//` and `/* */` comment toggling, bracket matching, auto-closing quotes/backticks/brackets, indentation after `{` and `case ...:`
- **Snippets**: `class`, `struct`, `with`, `genericclass`, `genericstruct`, `podstruct`, `interface`, `enum`, `func`, `funcerr`, `lambda`, `signature`, `alias`, `for`, `forrange`, `foreach`, `formap`, `while`, `if`, `defer`, `generator`, `script`, `trycatch`, `switch`, `switch!`, `typeswitch`, `switchlike`, `test`, `query`, `coltable`, `comp`, `spawn`, `sdlgame`, `sdl3d`, `uiapp`, `audioinit`, `audioinst`, `audiopat`, `asmjit`, `noisegrid`, `markdown`, `import`, `importas`

## Building & Installing

Rebuild the `.vsix` package on Windows without needing Node.js or `vsce`:

```powershell
powershell -ExecutionPolicy Bypass -File tools\vscode-loki\build-vsix.ps1
```

Install the generated `.vsix` in VS Code via **Extensions → `...` → Install from VSIX...**, or:

```bash
code --install-extension tools/vscode-loki/loki-language-0.4.5.vsix
```
