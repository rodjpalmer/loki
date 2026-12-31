# API — `.lasm` Bytecode Assembler, Verifier & Disassembler

A 1:1 symbolic assembler, bytecode verifier, and round-trip disassembler for the Loki stack VM's instruction set ([`loki/program.odin`](../../../loki/program.odin)). Source of truth: [`loki/asm_bytecode.odin`](../../../loki/asm_bytecode.odin), [`loki/verify.odin`](../../../loki/verify.odin), [`loki/dis_asm.odin`](../../../loki/dis_asm.odin), and [`std/lasm.loki`](../../../std/lasm.loki).

> **Unstable & trusted code only:** The VM trusts its bytecode invariants and the `Op` set evolves with Loki. `.lasm` is refused under `-bastion`, `.fenrir` bundles, and `vm.Options{ .isolated = true }`.

---

## CLI Usage

```text
loki script.lasm                 assemble, verify, and run (uses -jit by default)
loki -test bench/tests/lasm.lasm run all test "..." { ... } blocks
loki -no-verify script.lasm      skip verify_program (for raw VM experiments)
loki -dis-asm script.loki        emit re-assemblable .lasm for the whole program
loki -dis-asm:fn script.loki     emit .lasm for a single function
```

## `loki:vm` & `std:lasm`

- **`vm.load_asm(string source)`** — assembles and verifies `.lasm` into a child VM (returns `.Denied` if isolated or under `-bastion`).
- **`vm.exec_asm(string source, Options options = Options{})`** — one-shot assemble, verify, and run `main()`.
- **`vm.disassemble_asm(string name = "")`** — emits valid `.lasm` for the loaded program (or one function).
- **`std:lasm`** — programmatic emitter (`lasm.module()`, `Module`, `Fn`, `quote()`, `num_f()`) used by the Mini-Go compiler in [`examples/lang/minigo/`](../../../examples/lang/minigo/).

## Top-Level Syntax

- `.file "name.lasm"` — source filename for stack traces.
- `.line N` (inside functions) — overrides recorded line numbers for frontend source mapping.
- `extern fn <name>(<types...>) -> <ret>` — binds against registered host natives.
- `struct Name { <type> <field> ... }` (value) / `class Name { ... }` (reference).
- `enum Name { Member [= int] ["description"] ... }`. `enum_str Name` turns a value into the name, `enum_text Name` into the description, and `box Name` (or `box rune`) lets it keep its type in an `Any`.
- `interface Name { <ret> <method>(<types...>) ... }`.
- `global [const] <type> <name>`.
- `fn <Name>(<type> <param>, ...) -> <ret> [captures N] [this] { ... }` — `Owner.Method` links as a method; `fn __init()` is synthesized if omitted.
- `test "<desc>" { ... }` — runs under `loki -test` (auto-appends `ret_void` if omitted).
- Inside bodies: `local [type] name`, `@label:` / `@label`, `$0..$N` numeric slots, `#idx` raw field indices, `const` / `const_val` (`int`, `42u`, `float`, `bool`, `"str"`, `b"bytes"`, `fn Name`).

## Packed Operand Sugar

| Opcode | `.lasm` syntax | Encoding |
|---|---|---|
| `cmp_s` | `cmp_s == \| != \| < \| <= \| > \| >=` | `a = 0..5` |
| `slice` / `fixed_to_slice` | `slice [lo] [hi]` / `fixed_to_slice T[] [lo] [hi]` | `bit0 lo \| bit1 hi` |
| `drop_to` | `drop_to <slot \| frame>` | `slot` or `-1` |
| `glob_match` | `glob_match "pat" <slot> <count> [ci]` | `slot \| count<<16 \| ci<<30` |
| `call_field` | `call_field <Type.f \| #idx> <argc> [self]` | `argc \| self<<16` |
| `narrow` | `narrow i8\|i16\|i32\|i64\|u8\|u16\|u32\|u64\|f32\|f64\|bool` | `Scalar_Kind` |
| `dup` / `i2f` / `u2f` | `dup [1\|2]`, `i2f [depth]`, `u2f [depth]` | `a` |
| `assert` / `slice_sort` / `queue_recv` | `assert [msg]`, `slice_sort [cmp]`, `queue_recv [nowait]` | `a = 0 \| 1` |
| `index_local` / `set_index_local` | `index_local <slot> [prim]` | `b = 0 \| 1` |

*(All other `Op`s use their lowercase name from `loki/program.odin`. `run_query` requires a compiled `Query_Plan` AST and is rejected by the assembler.)*

## Verifier (`loki/verify.odin`)

Enabled by default in `vm_load_asm` (opt out with `-no-verify`):
1. **Bounds & targets:** jump IPs, constants, types, funcs, names, globals, locals, captures, and `glob_match` capture slots.
2. **Packed operand sanity:** `dup` ∈ `{1, 2}`, `cmp_s` ∈ `0..5`, `slice` flags ∈ `0..3`, valid `Scalar_Kind`, `call`/`make_closure` arities.
3. **Stack balance & control flow:** abstract worklist verifying no underflow/overflow, matching stack depths at merge points, `Str_Next`/`Str_Next_Char`/`Map_Next` loop shapes, and no fall-through past the end of a function.
4. **Coarse value kinds:** tracks `Scalar`, `Pod_Inline`, `Ref`, `Err`, and `Unknown` to catch scalar field/index/error ops, ref arithmetic, `to_err`/`from_err` misuse, and `ret`/`ret_void` mismatches.
