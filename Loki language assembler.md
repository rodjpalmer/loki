# Loki language: bytecode assembler (`.lasm`)

Dec 19, 2026 (note updated Dec 28, 2026) · design exploration companion to [Loki language design and handover.md](Loki%20language%20design%20and%20handover.md)

> **Status note:** This document explores a symbolic `.lasm` **VM bytecode** assembler (still unimplemented / optional). Separately, Loki now includes a **native x86-64** assembler, W^X JIT runner, and ELF64/PE64 emitter ([`loki:asm`](doc/API/asm.md) in `loki/asm/`), an automatic x86-64 numeric VM JIT ([`doc/JIT.md`](doc/JIT.md) in `loki/jit.odin`), and a standalone binary + direct x86-64 AOT compiler ([`loki-c`](doc/API/loki_c.md) in `tools/loki-c/`).

## Should Loki expose its bytecode as an assembler?

**Short answer: not inherently a bad idea — it depends on what you want it for.**

As a **public, stable, sandboxed scripting target** (the way Parrot tried to be with PASM/PIR), it is mostly a trap. As an **explicitly unstable dev / compiler-target / learning tool**, it is a clean, small, fun project.

### Why Parrot-style stability hurts here
Based on Loki's current bytecode in [program.odin](loki/program.odin):
- **The VM trusts the compiler.** There is no bytecode verifier. Hand-written assembly can pass an `int` to `Field`, use an out-of-range index into `types`/`funcs`/`consts`, mis-pack bitfield operands (`Call_Field`, `Glob_Match`, `Slice`), or underflow the stack.
- **Refcounting invariants live in the bytecode.** Instructions like `Take_Local`, `Clear_Local`, `Mark`/`Drop_To`, and `Own_Slice` exist so ownership and early `try`/error unwinding do not leak or double-free. Getting those wrong breaks memory safety in ways a high-level `.loki` script never can.
- **The `Op` set is still evolving.** Recent additions (`T!`, `binary`, `Type` reflection) added `Jmp_Ok`, `To_Err`, `From_Err`, `Mark`, `Drop_To`, `Own_Slice`, `To_Bin`, and `Type_Of`. Treating the opcode layer as a stable public contract is exactly what bogged Parrot down.
- **Stack machine vs. register machine.** Loki is a compact 12-byte stack VM (`Instr{op, a, b}`), not a register VM like Parrot. A PIR-style high-level register assembler would fight the VM.

### When it *is* a good idea
A **thin 1:1 symbolic assembler (`.lasm`)** — roughly the inverse of `vm_disassemble` — is only a few hundred lines of Odin and is genuinely useful for:
- **Testing VM opcodes and edge cases directly** (especially `T!`, `Mark`/`Drop_To`, refcounts, and cycle collection).
- **Experimenting with tiny alternate frontends** (a mini-Lisp, BASIC, Forth, or rule DSL) that target Loki.
- **Debugging / inspecting compiler output** by disassembling, tweaking, and re-running.
- **Exploring how the VM works** as a language-craft exercise.

### Guardrails
1. **Mark it explicitly unstable and trusted** (like Lua's bytecode disclaimer): no backwards-compatibility promise across versions, and not for untrusted mods.
2. **Keep it symbolic, not numeric:** labels (`loop:`), named locals/globals/fields/types/functions, and readable syntax for packed operands (`Call_Field`, `Glob_Match`, `Slice`) instead of raw `i32` indices. Automatically record source line numbers so `vm_raise` stack traces stay accurate.
3. **Add a small optional verifier** if anyone besides you will write `.lasm` (see [Verifier](#verifier-sketch) below).
4. **Alternative for multi-language targeting:** if the main goal becomes supporting a second full language frontend, targeting Loki's **AST** instead of bytecode gives you type checking, `T!`, refcounting, `Mark`/`Drop_To`, and hot reload for free.

---

## Design goals for `.lasm`

- **1:1 with `Op` and `Program`:** no hidden register allocator, no optimizer, no extra IR layer.
- **Round-trippable with `vm_disassemble`:** ideally `loki -dis:fn` (or `-dis-all`) can emit valid `.lasm` that assembles straight back into an equivalent `Program`.
- **Symbolic tables:** the assembler builds `consts`, `str_consts`, `names`, `types`, `slice_types`, `map_types`, `func_types`, `result_types`, `globals`, and `funcs` automatically from names and type syntax.
- **Loki-flavored lexical style:** `//` line comments (and `/* ... */` block comments), `"..."` strings with Loki's escape rules, `0x` hex and `_` digit separators.

---

## Suggested syntax

### File structure

A `.lasm` file lists declarations in any order (resolved in two passes, just like Loki). The top-level items mirror `Program`:

```lasm
// Optional metadata for stack traces (defaults to the .lasm file path)
.file "math.lasm"

// Extern native declarations (binds to host natives by qualified, then plain name)
extern fn sqrt(float) -> float
extern fn parse_int(string) -> int!

// Types (`struct` for value types, `class` for reference types)
struct Vec2 {
    float x
    float y
}

class Player {
    string name
    Vec2 pos
}

enum Mode {
    Title = 0
    Playing = 1
    GameOver = 2
}

interface Drawable {
    void draw()
}

// Globals (referenced by name in load_global / store_global / init_check)
global int score
global Vec2 player_pos

// Optional global initializer (__init). If omitted, an empty __init is generated.
fn __init() -> void {
    init_check score, @after_score
    const 0
    store_global score
@after_score:
    ret_void
}
```

### Type syntax
Reuses Loki's exact type spellings so `program_add_type`, `slice_of`, `map_of`, `func_type_of`, and `result_of` build identical `^Type` entries:
- Primitives: `void`, `null`, `int`/`i64`, `i8`, `i16`, `i32`, `u8`, `u16`, `u32`, `u64`, `float`/`f64`, `f32`, `bool`, `string`, `binary`, `rune`, `Type`, `MessageQueue`, `Any`
- Named types: `Vec2`, `enemies.Orc`, `Mode`, and monomorphized generic instantiations (`Pair<int, string>`, `Pool<int>` — generics are monomorphized at compile time with zero new VM opcodes)
- Parameterized types: `int[]`, `f32[4]`, `u8[16]`, `map[string]int`, `int!`, `void!`, `fn(int, float) -> bool`

### Functions, locals, captures, and labels

- **Parameters** occupy the first local slots (`0 ..< len(params)`).
- **Additional locals** are declared with `local <name>` (or optionally `local <type> <name>` to feed the verifier).
- **Labels** use a leading `@` (e.g. `@loop:`) or plain identifier with colon (`loop:`). A leading `@` keeps labels visually distinct from instructions and avoids collisions with opcode mnemonics:
  - `@loop:` to define
  - `jmp @loop` to jump
- **Methods** use qualified names like `Vec2.length(Vec2 this)` (sets `Func.owner` to `Vec2`).
- **Lambdas / closures** declare `captures <N>` on the header (sets `Func.n_captures` and `Func.is_lambda`).
- **Slot references** accept either a declared local name or a numeric index (`$0`, `$1`, ...) for quick disassembly round-trips.

```lasm
fn fact(int n) -> int {
    local int acc

    const 1
    store_local acc

@loop:
    load_local n
    const 1
    le_i
    jmp_true @done

    load_local acc
    load_local n
    mul_i
    store_local acc

    load_local n
    const 1
    sub_i
    store_local n
    jmp @loop

@done:
    load_local acc
    ret
}
```

### Constants
`const` accepts literals and automatically deduplicates them into `prog.consts` (and `prog.str_consts` for strings):
- `const 42` (`int`)
- `const 3.14` (`float`)
- `const true` / `const false` (`bool`)
- `const "hello\n"` (`string`)
- `const b"PK\x03\x04"` (`binary`)
- `const fn fact` (immortal plain function reference via `func_ref`)

(`push_nil` handles `null` directly, matching the VM opcode.)

### Readable sugar for packed operands

Several opcodes in `loki/program.odin` pack multiple fields into `a` or `b`. The assembler should accept readable arguments and pack them automatically:

| Opcode | `.lasm` syntax | Packed encoding |
|---|---|---|
| `Slice` | `slice` / `slice lo` / `slice hi` / `slice lo hi` | `a = (has_lo ? 1 : 0) \| (has_hi ? 2 : 0)` |
| `Cmp_S` | `cmp_s ==` \| `!=` \| `<` \| `<=` \| `>` \| `>=` | `a = 0..5` |
| `I2F` | `i2f` (defaults to `0`) or `i2f <depth>` | `a = depth` |
| `Drop_To` | `drop_to <slot>` or `drop_to frame` | `a = slot` or `-1` |
| `Glob_Match` | `glob_match "pat" <slot> <count>` `[ci]` | `a = const`, `b = slot \| count<<16 \| ci<<30` |
| `Call_Field` | `call_field <Type.field> <argc>` `[self]` | `a = field idx`, `b = argc \| self<<16` |
| `Queue_Recv` | `queue_recv` / `queue_recv nowait` | `a = 0` / `1` |
| `Init_Check` | `init_check <global> @label` | `a = global idx`, `b = target ip` |
| `Set_Val_Field` | `set_val_field <Type.field>` | `a = field idx` (CoW value struct field write, pushes updated struct) |
| `Copy_Struct` | `copy_struct` | shallow copy of struct/class on top of stack (null-checked) |
| `Eq_Val` / `Ne_Val` | `eq_val` / `ne_val` | recursive structural equality for value structs |
| `Div_U` / `Mod_U` / `Shr_U` | `div_u` / `mod_u` / `shr_u` | unsigned 64-bit arithmetic & logical right shift |
| `Lt_U` / `Le_U` / `Gt_U` / `Ge_U` | `lt_u` / `le_u` / `gt_u` / `ge_u` | unsigned 64-bit comparisons |
| `U2F` / `F2U` | `u2f [depth]` / `f2u` | unsigned integer ↔ float conversions |
| `Narrow` | `narrow <scalar>` | `a = Scalar_Kind` (masks/sign-extends/rounds scalar & sets `Value_Kind`) |
| `Make_Fixed_Array` | `make_fixed_array <T[N]> <count>` | `a = fixed array type idx`, `b = pushed count <= N` |
| `Set_Val_Index` | `set_val_index` | `s i v -> s'` (CoW fixed array element write) |
| `Fixed_To_Slice` | `fixed_to_slice <T[]> [lo] [hi]` | `a = slice type idx`, `b = bit0 lo \| bit1 hi` |

### Worked examples

#### 1. Struct, field access, and `T!` result handling

```lasm
struct Pair {
    int a
    int b
}

extern fn parse_int(string) -> int!

// Parses s and returns n * 2, or propagates the Error.
fn double_parsed(string s) -> int! {
    local mark_depth

    mark mark_depth
    load_local s
    call parse_int 1
    jmp_ok @ok
    // stack top is Error result; unwind anything left above mark
    from_err
    drop_to mark_depth
    to_err
    ret

@ok:
    const 2
    mul_i
    ret
}
```

#### 2. Method and interface call

```lasm
fn Vec2.dot(Vec2 this, Vec2 other) -> float {
    load_local this
    field Vec2.x
    load_local other
    field Vec2.x
    mul_f
    load_local this
    field Vec2.y
    load_local other
    field Vec2.y
    mul_f
    add_f
    ret
}

fn draw_one(Drawable d) -> void {
    load_local d
    call_iface draw 1
    pop          // discard void return slot pushed by Call_Iface
    ret_void
}
```

#### 3. Pattern matching with `glob_match`

```lasm
fn handle_cmd(string line) -> void {
    local item
    local who

    load_local line
    glob_match "give * to *" item 2 ci
    jmp_false @other

    load_local item
    load_local who
    print 2
    clear_local item
    clear_local who
    ret_void

@other:
    const "unknown"
    print 1
    ret_void
}
```

---

## Opcode mnemonic reference

Every `Op` in [program.odin](loki/program.odin) maps 1:1 to its lowercase name:

| Group | Mnemonics |
|---|---|
| Stack / const | `nop`, `const <lit>`, `const_val <lit>`, `push_nil`, `pop`, `dup [1\|2]` |
| Locals / globals | `load_local <slot>`, `load_local_val <slot>`, `store_local <slot>`, `store_local_val <slot>`, `inc_local_i <slot> <delta>`, `take_local <slot>`, `clear_local <slot>`, `load_global <name>`, `store_global <name>`, `init_check <global> @lbl` |
| Fields / indexing | `field <Type.f>`, `set_field <Type.f>`, `index`, `set_index`, `index_local <slot> [prim]`, `set_index_local <slot> [prim]`, `str_index`, `slice [lo] [hi]`, `len` |
| Arithmetic / bits | `add_i`, `sub_i`, `mul_i`, `div_i`, `mod_i`, `and_i`, `or_i`, `xor_i`, `shl_i`, `shr_i`, `add_f`, `sub_f`, `mul_f`, `div_f`, `mod_f`, `neg_i`, `neg_f`, `not`, `bnot` |
| Compare / concat | `eq_i`, `ne_i`, `lt_i`, `le_i`, `gt_i`, `ge_i`, `eq_f`, `ne_f`, `lt_f`, `le_f`, `gt_f`, `ge_f`, `eq_b`, `ne_b`, `eq_ref`, `ne_ref`, `cmp_s <op>`, `concat` |
| Conversions | `i2f [depth]`, `f2i`, `b2i`, `to_str`, `to_bin`, `enum_str <Enum>`, `rune_str` |
| Control flow | `jmp @lbl`, `jmp_false @lbl`, `jmp_true @lbl`, `jmp_ok @lbl` |
| Calls / returns | `call <fn> <argc>`, `call_method <Type.m> <argc>`, `call_iface <name> <argc>`, `call_value <argc>`, `call_field <Type.f> <argc> [self]`, `ret`, `ret_void`, `missing_ret` |
| Results (`T!`) | `to_err`, `from_err`, `mark <slot>`, `drop_to <slot\|frame>` |
| Construction / misc | `make_struct <Type>`, `make_array <T[]> <count>`, `make_slice <T[]>`, `zero <Type>`, `clone`, `collect`, `print <argc>`, `format <argc>`, `assert [msg]`, `type_of`, `own_slice <T[]>` |
| Interfaces / casts | `iface_field <name>`, `iface_set_field <name>`, `is <Type>`, `cast <Type>` |
| Iteration / globs | `str_next <cursor>`, `str_next_char <cursor>`, `glob_match "pat" <slot> <count> [ci]` |
| Slices | `slice_push <T[]>`, `slice_pop`, `slice_clear`, `slice_remove <T[]>`, `slice_sort [cmp]` |
| Maps | `make_map <map[K]V> <pairs>`, `map_get`, `map_get_or`, `map_set`, `map_has`, `map_remove`, `map_clear`, `map_keys <K[]>`, `map_values <V[]>`, `map_next <cursor>` |
| Function values | `make_bound <fn>`, `make_bound_iface <name>`, `make_closure <fn> <captures>`, `load_capture <idx>` |
| Concurrency | `spawn`, `queue_send`, `queue_recv [nowait]`, `queue_pending`, `queue_close`, `queue_closed` |
| Data queries | `run_query <plan> <n_sources> <n_params>` |

*(Check `loki/vm.odin` for exact stack effects on `Call_Iface`, `Ret`, and `Slice_*` when implementing the assembler and verifier.)*

---

## Verifier sketch

Because the VM trusts the compiler, an optional post-assemble verification pass (`verify_program(prog) -> string`) would catch most footguns cleanly at load time:
1. **Bounds & targets:** every `jmp*` / `init_check` target is in `0 ..< len(code)`; every index into `consts`, `types`, `funcs`, `names`, `globals`, `fields`, and `locals`/`captures` is valid.
2. **Packed operand sanity:** `dup` is `1` or `2`; `cmp_s` is `0..5`; `glob_match` capture slots fit in `n_locals` and `count <= MAX_CAPTURES`.
3. **Stack depth balance:** abstract walk over each basic block ensuring no underflow, no overflow, and consistent stack depth at every merge label.
4. **Coarse value kind tracking:** distinguish at least `Inline` (`int`/`float`/`bool`), `Ref` (heap/refcounted), `Err` (result error tag), and `Unknown` so instructions cannot treat an `int` as a heap pointer or leave dangling refs on return.
5. **Control-flow termination:** every path ends in `ret`, `ret_void`, or `missing_ret` (or jumps to a verified block).

---

## Implementation plan & open questions

- [ ] **Phase 1:** Write `loki/asm.odin` implementing lexer/parser/assembler directly into a `^Program` arena, plus host API `vm_load_asm(vm, source, file)`.
- [ ] **Phase 2:** Add a `-dis-asm` flag (or update `vm_disassemble`) in `tools/loki/main.odin` so any compiled `.loki` script can dump valid `.lasm` for round-trip testing.
- [ ] **Phase 3:** Add the lightweight verifier (`verify_program`) and a small suite of `.lasm` tests covering loops, structs, `T!` unwinding (`mark`/`drop_to`), closures, maps, and `spawn`.

**Open questions to decide before implementing:**
- Should `.lasm` files be able to **import** `.loki` modules (or vice versa), or stay standalone single-file units?
- Should local types be **optional** (untyped by default for brevity, typed when you want verifier checks) or **required**?
- Do we want **`struct` field names** written bare (`field x` when inferred) or always qualified (`field Vec2.x`) to keep the assembler strictly 1-pass per function?
- Should the syntax stay strictly **1:1 with `Op`** or allow tiny pseudo-ops (like `load_int 5` or inline comments on stack effects)?
