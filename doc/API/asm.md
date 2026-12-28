# API — `loki:asm`

An x86-64 Intel-syntax assembler, W^X in-memory JIT runner (with native Win64/SysV ABI argument passing), and standalone Linux ELF64 / Windows PE64 executable emitter. Registered in both `loki.exe` and headless zero-DLL `loki-cli.exe` (and reusable directly from Odin via `package loki_asm` in [`loki/asm/`](../../loki/asm/)).

```c
import "loki:asm";
```

Example: [`examples/asm/jit_demo.loki`](../../examples/asm/jit_demo.loki).

---

## Functions & Types

| Signature | Notes |
|---|---|
| `string host_arch()` | `"x86_64"`, `"arm64"`, or `"unknown"` |
| `string host_abi()` | `"win64"` on Windows, `"sysv"` on Linux/macOS |
| `bool jit_supported()` | `true` on x86-64 hosts |
| `binary! assemble(string source)` | Assembles single-section `.text` Intel-syntax x86-64 source into raw machine code bytes; returns `.Invalid` on syntax/range/label error (or if `section .data` is used — use `compile()` / `*_src()` instead) |
| `int! run(binary code)` | One-shot W^X JIT execution (0 args), returning `rax` as `int` |
| `int! run_args(binary code, int[] args)` | One-shot W^X JIT execution passing up to 6 integer args via host C ABI (`rcx, rdx, r8, r9, stack` on Win64; `rdi, rsi, rdx, rcx, r8, r9` on SysV), returning `rax` |
| `float! run_f64(binary code, float[] args)` | One-shot W^X JIT execution passing up to 4 `float` args in `xmm0`..`xmm3`, returning `xmm0` (identical on Win64 & SysV) |
| `CodeBuf! compile(string source)` | Assembles and allocates a reusable W^X executable buffer (`.text` RX + optional writable `.data` RW pages) |
| `CodeBuf! load(binary code)` | Allocates a reusable W^X (RX) executable buffer from pre-assembled bytes |
| `binary elf64(binary code)` | Wraps `code` in a minimal Linux ELF64 executable (`sys_exit(rax)`); user code starts 16-byte aligned |
| `binary pe64(binary code)` | Wraps `code` in a minimal Windows PE64 `.exe` (`kernel32!ExitProcess(rax)`); user code starts 16-byte aligned |
| `void! write_elf64(binary code, string path)` | Writes the ELF64 binary to disk (`chmod 0755` on POSIX) |
| `void! write_pe64(binary code, string path)` | Writes the PE64 `.exe` to disk |
| `binary! elf64_src(string source)` | Assembles `source` (including optional writable `section .data`) directly into a Linux ELF64 binary |
| `binary! pe64_src(string source)` | Assembles `source` (including optional writable `section .data`) directly into a Windows PE64 `.exe` |
| `void! write_elf64_src(string source, string path)` | Writes a multi-section ELF64 binary (`chmod 0755` on POSIX) |
| `void! write_pe64_src(string source, string path)` | Writes a multi-section PE64 `.exe` |

### `asm.CodeBuf`

| Member | Notes |
|---|---|
| `int size` | Size in bytes of the assembled code |
| `int! call()` | Calls with 0 args, returning `rax` |
| `int! call_args(int[] args)` | Calls with up to 6 `int` args via host C ABI |
| `float! call_f64(float[] args)` | Calls with up to 4 `float` args in `xmm0`..`xmm3`, returning `xmm0` |
| `void free()` | Releases the executable pages (pair with `defer buf.free();`) |

---

## Supported x86-64 Syntax & ISA

- **Comments & labels:** `;` line comments, `label:` definitions (forward/backward 32-bit relative fixups).
- **Registers:**
  - 64-bit GPRs: `rax`..`r15`
  - 32-bit GPRs: `eax`..`r15d`
  - 16-bit GPRs: `ax`..`r15w`
  - 8-bit GPRs: `al`..`r15b` (including `spl`, `bpl`, `sil`, `dil` and legacy `ah`, `ch`, `dh`, `bh`)
  - SSE2 XMM registers: `xmm0`..`xmm15`
- **Memory operands:** `[base ± disp]`, SIB scaled-index `[base + index*scale ± disp]` (`scale` in `1, 2, 4, 8`), and RIP-relative `[rip + label]`, with optional Intel/NASM size prefixes (`byte`, `word`, `dword`, `qword` + optional `ptr`).
- **Integer instructions:** `mov`, `lea`, `movzx`, `movsx`, `movsxd`, `push`, `pop`, `add`, `sub`, `and`, `or`, `xor`, `cmp`, `test`, `neg`, `not`, `inc`, `dec`, `imul` (2- and 3-operand), `idiv`, `div`, `shl`/`sal`, `shr`, `sar` (imm or `cl`), `cdq`, `cqo`, `ret`, `nop`, `syscall`, `int3`, `ud2`.
- **Control flow & conditionals:** `jmp`, `call` (direct label or indirect `reg`/`[mem]`), signed & unsigned `jcc` (`je`/`jz`, `jne`/`jnz`, `jl`, `jle`, `jg`, `jge`, `jb`/`jc`, `jbe`, `ja`, `jae`/`jnc`, `jo`, `jno`, `js`, `jns`, `jp`, `jnp`), `setcc`, and `cmovcc`.
- **SSE2 floating-point:** `movsd`, `movss`, `movapd`, `movupd`, `movq`, `movd`, `addsd`/`addss`, `subsd`/`subss`, `mulsd`/`mulss`, `divsd`/`divss`, `sqrtsd`/`sqrtss`, `minsd`/`minss`, `maxsd`/`maxss`, `ucomisd`/`ucomiss`, `comisd`/`comiss`, `xorpd`/`xorps`, `andpd`/`andps`, `orpd`/`orps`, `cvtsi2sd`/`cvtsi2ss`, `cvtsd2si`/`cvttsd2si`, `cvtss2si`/`cvttss2si`, `cvtsd2ss`, `cvtss2sd`.
- **Sections & W^X memory:** Code starts in `.text` (read+execute only — embedded `db`/`dw`/`dd`/`dq`/`resb` in `.text` are **read-only constants**). Switch to `section .data` (or `.data`) for **writable, non-executable** data buffers (`resb`, mutable globals) referenced via `[rip + label]` in `compile()`, `elf64_src()`, `pe64_src()`, `write_elf64_src()`, and `write_pe64_src()`. Switch back with `section .text` (or `.text`).
- **Windows imports:** in `pe64_src()` and `write_pe64_src()`, a `.data` label `_imp_Name: dq 0` gets the address of kernel32's `Name`; call it with `call qword [rip + _imp_Name]`.
- **Data directives:** `db` (bytes + UTF-8 string literals with `\n`, `\r`, `\t`, `\0`, `\\`, `\"`), `dw` (16-bit), `dd` (32-bit ints or `f32` floats), `dq` (64-bit ints or `f64` floats), `resb N`, `align N [, pad]` (power of 2 up to `4096`).
