// loki:asm - Loki script API for the x86-64 assembler, W^X JIT runner, and
// standalone ELF64/PE64 executable emitters.
//
//     import "loki:asm";
//
//     binary code = try asm.assemble("mov rax, 42\nret");
//     int r = try asm.run(code);                // 42
//     try asm.write_pe64(code, "answer.exe");   // standalone Win64 executable
//
//     asm.CodeBuf fn_add = try asm.compile(`
//         addsd xmm0, xmm1
//         ret
//     `);
//     defer fn_add.free();
//     float sum = try fn_add.call_f64([1.5, 2.75]); // 4.25
package loki_asm

import "core:sync"
import loki ".."

ASM_MODULE :: `
// loki:asm - x86-64 assembler, W^X JIT execution, and ELF64/PE64 emitters.

// Reusable W^X executable code buffer allocated in memory.
class CodeBuf {
    int id;
    int size;

    int! call() { return __buf_call_i64(this.id, make(int[], 0)); }
    int! call_args(int[] args) { return __buf_call_i64(this.id, args); }
    float! call_f64(float[] args) { return __buf_call_f64(this.id, args); }
    void free() { __buf_free(this.id); }
}

// Host architecture and native C calling convention ("x86_64", "win64" / "sysv").
extern string host_arch();
extern string host_abi();
extern bool   jit_supported();

// Assemble Intel-syntax x86-64 assembly text into raw machine code bytes.
extern binary! assemble(string source);

// One-shot W^X JIT execution (returns rax as int, or xmm0 as float).
extern int!   run(binary code);
extern int!   run_args(binary code, int[] args);
extern float! run_f64(binary code, float[] args);

// Allocate a reusable W^X executable CodeBuf from assembly text or raw machine code.
extern CodeBuf! compile(string source);
extern CodeBuf! load(binary code);

// Standalone executable emitters (Linux ELF64 & Windows PE64).
extern binary elf64(binary code);
extern binary pe64(binary code);
extern void!  write_elf64(binary code, string path);
extern void!  write_pe64(binary code, string path);

// Internal CodeBuf hooks
extern int!   __buf_call_i64(int id, int[] args);
extern float! __buf_call_f64(int id, float[] args);
extern void   __buf_free(int id);
`

@(private)
buf_mu: sync.Mutex
@(private)
buf_slots: [dynamic]Jit_Buf

register :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:asm", ASM_MODULE)

	loki.vm_bind(vm, "asm.host_arch", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.vm_string(vm, host_arch())
	})
	loki.vm_bind(vm, "asm.host_abi", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.vm_string(vm, host_abi())
	})
	loki.vm_bind(vm, "asm.jit_supported", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(jit_supported())
	})

	loki.vm_bind(vm, "asm.assemble", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		code, err := assemble(loki.as_string(a[0]), context.temp_allocator)
		if err != "" do return loki.vm_fail(vm, .Invalid, "asm.assemble: %s", err)
		return loki.vm_binary(vm, code)
	})

	loki.vm_bind(vm, "asm.run", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		res, err := run(loki.as_bytes(a[0]))
		if err != "" do return loki.vm_fail(vm, .Failed, "asm.run: %s", err)
		return loki.int_value(res)
	})

	loki.vm_bind(vm, "asm.run_args", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		iargs := ints_of(a[1])
		res, err := run(loki.as_bytes(a[0]), iargs)
		if err != "" do return loki.vm_fail(vm, .Failed, "asm.run_args: %s", err)
		return loki.int_value(res)
	})

	loki.vm_bind(vm, "asm.run_f64", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		fargs := floats_of(a[1])
		res, err := run_f64(loki.as_bytes(a[0]), fargs)
		if err != "" do return loki.vm_fail(vm, .Failed, "asm.run_f64: %s", err)
		return loki.float_value(res)
	})

	loki.vm_bind(vm, "asm.compile", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		code, err := assemble(loki.as_string(a[0]), context.temp_allocator)
		if err != "" do return loki.vm_fail(vm, .Invalid, "asm.compile: %s", err)
		return alloc_code_buf(vm, code)
	})

	loki.vm_bind(vm, "asm.load", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return alloc_code_buf(vm, loki.as_bytes(a[0]))
	})

	loki.vm_bind(vm, "asm.elf64", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		out := build_elf64(loki.as_bytes(a[0]), context.temp_allocator)
		return loki.vm_binary(vm, out)
	})

	loki.vm_bind(vm, "asm.pe64", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		out := build_pe64(loki.as_bytes(a[0]), context.temp_allocator)
		return loki.vm_binary(vm, out)
	})

	loki.vm_bind(vm, "asm.write_elf64", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		path := loki.as_string(a[1])
		if !write_elf64(loki.as_bytes(a[0]), path) {
			return loki.vm_fail(vm, .Failed, "asm.write_elf64: failed to write '%s'", path)
		}
		return {}
	})

	loki.vm_bind(vm, "asm.write_pe64", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		path := loki.as_string(a[1])
		if !write_pe64(loki.as_bytes(a[0]), path) {
			return loki.vm_fail(vm, .Failed, "asm.write_pe64: failed to write '%s'", path)
		}
		return {}
	})

	loki.vm_bind(vm, "asm.__buf_call_i64", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		buf, ok := lookup_buf(int(a[0].i))
		if !ok do return loki.vm_fail(vm, .Invalid, "asm.CodeBuf: invalid or freed buffer")
		res, err := jit_call_i64(buf, ints_of(a[1]))
		if err != "" do return loki.vm_fail(vm, .Failed, "asm.CodeBuf.call: %s", err)
		return loki.int_value(res)
	})

	loki.vm_bind(vm, "asm.__buf_call_f64", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		buf, ok := lookup_buf(int(a[0].i))
		if !ok do return loki.vm_fail(vm, .Invalid, "asm.CodeBuf: invalid or freed buffer")
		res, err := jit_call_f64(buf, floats_of(a[1]))
		if err != "" do return loki.vm_fail(vm, .Failed, "asm.CodeBuf.call_f64: %s", err)
		return loki.float_value(res)
	})

	loki.vm_bind(vm, "asm.__buf_free", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		free_buf(int(a[0].i))
		return {}
	})
}

shutdown :: proc() {
	sync.mutex_lock(&buf_mu)
	defer sync.mutex_unlock(&buf_mu)
	for &b in buf_slots {
		jit_free(&b)
	}
	delete(buf_slots)
	buf_slots = nil
}

@(private)
alloc_code_buf :: proc(vm: ^loki.VM, code: []u8) -> loki.Value {
	buf, err := jit_alloc(code)
	if err != "" do return loki.vm_fail(vm, .Failed, "asm.load: %s", err)

	sync.mutex_lock(&buf_mu)
	id := 0
	for &slot, i in buf_slots {
		if slot.ptr == nil {
			slot = buf
			id = i + 1
			break
		}
	}
	if id == 0 {
		append(&buf_slots, buf)
		id = len(buf_slots)
	}
	sync.mutex_unlock(&buf_mu)

	v := loki.vm_new_struct(vm, "asm.CodeBuf")
	loki.struct_set(v, "id", loki.int_value(i64(id)))
	loki.struct_set(v, "size", loki.int_value(i64(buf.size)))
	return v
}

@(private)
lookup_buf :: proc(id: int) -> (Jit_Buf, bool) {
	sync.mutex_lock(&buf_mu)
	defer sync.mutex_unlock(&buf_mu)
	if id < 1 || id > len(buf_slots) || buf_slots[id - 1].ptr == nil do return {}, false
	return buf_slots[id - 1], true
}

@(private)
free_buf :: proc(id: int) {
	sync.mutex_lock(&buf_mu)
	defer sync.mutex_unlock(&buf_mu)
	if id < 1 || id > len(buf_slots) || buf_slots[id - 1].ptr == nil do return
	jit_free(&buf_slots[id - 1])
}

@(private)
ints_of :: proc(v: loki.Value) -> []i64 {
	xs := loki.as_slice(v)
	out := make([]i64, len(xs), context.temp_allocator)
	for x, i in xs do out[i] = loki.as_int(x)
	return out
}

@(private)
floats_of :: proc(v: loki.Value) -> []f64 {
	xs := loki.as_slice(v)
	out := make([]f64, len(xs), context.temp_allocator)
	for x, i in xs do out[i] = loki.as_float(x)
	return out
}
