# Loki for Visual Studio Code

Full editor support for **Loki** (`.loki`) and **Loki VM bytecode assembly** (`.lasm`), powered directly by the `loki` CLI with zero Node.js dependencies.

## Features

- **Formatting (`loki -format -`)**: Format Document, Format on Save, and Format Workspace. Never modifies your buffer on syntax error; reports errors in Problems and the status bar.
- **Live diagnostics (`loki -check -stdin`)**: Checks on open, on save, and debounced while typing (including untitled buffers and `.lasm` verifier checks). Surfaces compiler errors, warnings, and `meta.toml` notes directly in the editor.
- **Compiler-backed intelligence (`loki -symbols -stdin`)**:
  - **Document Outline**: hierarchical `struct`/`class` (fields & methods), `enum` members, functions (with JIT badge), globals, and `test` blocks (with regex fallback when a file doesn't compile yet).
  - **Hover**: signatures, struct/class layout (`inline` / `pod` / `heap` + byte size), enum values and descriptions, JIT status (`⚡ JIT compiled` or reason interpreted), plus built-in **`.lasm` opcode reference**.
  - **Go to Definition & clickable `import "..."` links**: resolves modules, aliases, types, methods, functions, and globals across files.
  - **Completions**: `import "..."` paths (`loki:*`, `sdl:*`, and discovered `std:*` modules), `alias.` / `Enum.` / `var.` members, globals, functions with snippet placeholders, and `.lasm` opcodes/directives/`@labels`.
  - **Signature Help**: active parameter highlighting inside function and method calls.
- **CodeLens**:
  - `▶ Run` and `🛡 Bastion` above `main()` / `frame()`.
  - `▶ Run Tests` above `test "..."` blocks.
  - `⚡ JIT` / `Interpreted` and `.lasm` lenses above functions to inspect bytecode or disassemble side-by-side.
- **Disassembly previews**: read-only side-by-side tabs via `loki -dis:<fn> -stdin` and `loki -dis-asm[:<fn>] -stdin` (with `.lasm` syntax highlighting).
- **Commands & Terminal Integration**: Run File, Run Tests, Run in Bastion, Check File, Format File/Workspace, Disassemble Function, Disassemble to `.lasm`, Open REPL, Bundle Project (`.fenrir`), New Project (`-init` / `-init -game`), Transpile with `loki-tp`, and Show Output.
- **Tasks & Problem Matcher**: built-in `loki` task provider bound to the `$loki` problem matcher.
- **`.lasm` language support**: TextMate grammar, language config, opcode hover/completion, verifier diagnostics, and outline.
- **Syntax highlighting, icons & snippets**: full Loki grammar, dark/light `.loki` SVG icons, and 40+ snippets.
- **Workspace Trust**: untrusted workspaces get syntax highlighting and snippets only; running workspace-local `bin/loki` or workspace `loki.path` requires trust.

## Format on Save

Add to your VS Code `settings.json`:

```json
{
  "[loki]": {
    "editor.formatOnSave": true,
    "editor.defaultFormatter": "loki-lang.loki-language"
  }
}
```

## Settings

| Setting | Default | Description |
|---|---|---|
| `loki.path` | `""` | Path to `loki` (empty: workspace `bin/loki(.exe)` then `PATH`) |
| `loki.tpPath` | `""` | Path to `loki-tp` |
| `loki.collections` | `{}` | Extra `-collection:name=dir` mappings |
| `loki.checkOnType` | `true` | Run `loki -check -stdin` while editing |
| `loki.checkOnSave` | `true` | Run `loki -check -stdin` and refresh symbols on save |
| `loki.checkDebounceMs` | `450` | Debounce delay for check-on-type (ms) |
| `loki.formatTimeoutMs` | `5000` | Timeout for `loki -format -` (ms) |
| `loki.showTestCodeLens` | `true` | Show Run Tests CodeLens above `test` blocks |
| `loki.showRunCodeLens` | `true` | Show Run / Bastion CodeLens above `main()` and `frame()` |
| `loki.showJitCodeLens` | `true` | Show JIT status and `.lasm` CodeLens above functions |

## Building & Installing

Rebuild the `.vsix` package on Windows without needing Node.js or `vsce`:

```powershell
powershell -ExecutionPolicy Bypass -File tools\vscode-loki\build-vsix.ps1
```

Install the generated `.vsix` in VS Code via **Extensions → `...` → Install from VSIX...**, or:

```bash
code --install-extension tools/vscode-loki/loki-language-0.5.2.vsix
```
