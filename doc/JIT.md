# The JIT

On x86-64, Loki runs functions that only compute with numbers as native code. It is on by default and needs nothing from the script. Everything else is interpreted, and so is everything on other CPUs. Results and error messages are the same either way.

| | |
|---|---|
| `loki -no-jit script.loki` | interpret everything |
| `loki -jit script.loki` | the default |
| `loki -dis:name script.loki` | ends with whether `name` is compiled, or what rules it out |
| `vm.use_jit = false` | from a host, before `vm_load`; later it stops native code being used |

## What is compiled

A function is compiled when all of this holds:

- its parameters, locals and result are `int`, `float`, `bool`, sized scalars (`u8`, `i32`, `f32`, ...), `rune` or enums (or it returns nothing);
- it uses only arithmetic (including `%` on floats), comparisons, conditions, loops, conversions between those types, `assert` without a message, and reads of globals of those types;
- it calls only pure math built-ins (`sqrt`, `abs`, `min`, `max`, `clamp`, `sign`, `imin`, `imax`, `iabs`) and other compiled functions.

So a function stays interpreted if it touches a string, array, map, struct or class, writes a global, prints, is a method or a lambda with captures, or calls any other built-in function. A function is compiled whole or not at all, so move a hot numeric loop out of `main()` into its own function:

```c
int count_primes(int n) {          // native
    int count = 0;
    for (int i = 2; i < n; i++) {
        bool prime = true;
        for (int d = 2; d * d <= i; d++) {
            if (i % d == 0) { prime = false; break; }
        }
        if (prime) count++;
    }
    return count;
}

void main() { print(count_primes(200000)); }   // interpreted: it prints
```

Very small functions without a loop or call are compiled, but only used when native code calls them: from the interpreter, getting into native code would cost more than it saves.

## Errors

Compiled functions change nothing outside themselves. When one divides by zero, fails an `assert` or recurses too deeply, the VM drops the native call and runs it again in the interpreter, which reports the error. A long computation that ends in an error therefore takes the interpreter's time as well.

The implementation is [`loki/jit.odin`](../loki/jit.odin), whose code generator [`loki-c -native`](API/runtime/loki_c.md) extends to the whole language, ahead of time. It is separate from [`loki:asm`](API/runtime/asm.md), the assembler for scripts.
