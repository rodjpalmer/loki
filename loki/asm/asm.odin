// loki:asm - Loki script API for the x86-64 assembler, W^X JIT runner, and
// standalone ELF64/PE64 executable emitters.
package loki_asm

import "core:sync"
import loki ".."

ASM_MODULE :: `
// loki:asm - x86-64 assembler, W^X JIT execution, and ELF64/PE64 emitters.

// Reusable W^X executable code buffer allocated in memory (.text RX + optional .data RW).
class CodeBuf {
    int id;
    int size;

    int! call() { return __buf_call_i64(this.id, make(int[], 0)); }
    int! call_args(int[] args) { return __buf_call_i64(this.id, args); }
    float! call_f64(float[] args) { return __buf_call_f64(this.id, args); }
    void free() {
        int old = this.id;
        this.id = 0;
        if (old != 0) __buf_free(old);
    }
}

// Host architecture and native C calling convention ("x86_64", "win64" / "sysv").
extern string host_arch();
extern string host_abi();
extern bool   jit_supported();

// Assemble single-section Intel-syntax x86-64 source into raw machine code bytes.
extern binary! assemble(string source);

// One-shot W^X JIT execution (returns rax as int, or xmm0 as float).
extern int!   run(binary code);
extern int!   run_args(binary code, int[] args);
extern float! run_f64(binary code, float[] args);

// Allocate a reusable W^X executable CodeBuf (compile() also supports section .data).
extern CodeBuf! compile(string source);
extern CodeBuf! load(binary code);

// Standalone executable emitters (Linux ELF64 & Windows PE64).
// *_src variants assemble source directly and support writable section .data.
extern binary  elf64(binary code);
extern binary  pe64(binary code);
extern void!   write_elf64(binary code, string path);
extern void!   write_pe64(binary code, string path);
extern binary! elf64_src(string source);
extern binary! pe64_src(string source);
extern void!   write_elf64_src(string source, string path);
extern void!   write_pe64_src(string source, string path);

// Internal CodeBuf hooks
extern int!   __buf_call_i64(int id, int[] args);
extern float! __buf_call_f64(int id, float[] args);
extern void   __buf_free(int id);
`

// Monotonic non-reused handle IDs prevent freed CodeBufs from aliasing newer buffers.
@(private)
buf_mu: sync.Mutex
@(private)
buf_map: map[i64]Jit_Buf
@(private)
next_buf_id: i64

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
		prog, err := assemble_program(loki.as_string(a[0]), context.temp_allocator)
		if err != "" do return loki.vm_fail(vm, .Invalid, "asm.compile: %s", err)
		buf, jerr := jit_alloc_prog(&prog)
		if jerr != "" do return loki.vm_fail(vm, .Failed, "asm.compile: %s", jerr)
		return wrap_code_buf(vm, buf)
	})

	loki.vm_bind(vm, "asm.load", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		buf, jerr := jit_alloc(loki.as_bytes(a[0]))
		if jerr != "" do return loki.vm_fail(vm, .Failed, "asm.load: %s", jerr)
		return wrap_code_buf(vm, buf)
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

	loki.vm_bind(vm, "asm.elf64_src", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		prog, err := assemble_program(loki.as_string(a[0]), context.temp_allocator)
		if err != "" do return loki.vm_fail(vm, .Invalid, "asm.elf64_src: %s", err)
		out, berr := build_elf64_prog(&prog, context.temp_allocator)
		if berr != "" do return loki.vm_fail(vm, .Failed, "asm.elf64_src: %s", berr)
		return loki.vm_binary(vm, out)
	})

	loki.vm_bind(vm, "asm.pe64_src", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		prog, err := assemble_program(loki.as_string(a[0]), context.temp_allocator)
		if err != "" do return loki.vm_fail(vm, .Invalid, "asm.pe64_src: %s", err)
		out, berr := build_pe64_prog(&prog, context.temp_allocator)
		if berr != "" do return loki.vm_fail(vm, .Failed, "asm.pe64_src: %s", berr)
		return loki.vm_binary(vm, out)
	})

	loki.vm_bind(vm, "asm.write_elf64_src", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		prog, err := assemble_program(loki.as_string(a[0]), context.temp_allocator)
		if err != "" do return loki.vm_fail(vm, .Invalid, "asm.write_elf64_src: %s", err)
		path := loki.as_string(a[1])
		ok, werr := write_elf64_prog(&prog, path)
		if !ok do return loki.vm_fail(vm, .Failed, "asm.write_elf64_src: %s", werr)
		return {}
	})

	loki.vm_bind(vm, "asm.write_pe64_src", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		prog, err := assemble_program(loki.as_string(a[0]), context.temp_allocator)
		if err != "" do return loki.vm_fail(vm, .Invalid, "asm.write_pe64_src: %s", err)
		path := loki.as_string(a[1])
		ok, werr := write_pe64_prog(&prog, path)
		if !ok do return loki.vm_fail(vm, .Failed, "asm.write_pe64_src: %s", werr)
		return {}
	})

	loki.vm_bind(vm, "asm.__buf_call_i64", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		buf, ok := lookup_buf(a[0].i)
		if !ok do return loki.vm_fail(vm, .Invalid, "asm.CodeBuf: invalid or freed buffer")
		res, err := jit_call_i64(buf, ints_of(a[1]))
		if err != "" do return loki.vm_fail(vm, .Failed, "asm.CodeBuf.call: %s", err)
		return loki.int_value(res)
	})

	loki.vm_bind(vm, "asm.__buf_call_f64", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		buf, ok := lookup_buf(a[0].i)
		if !ok do return loki.vm_fail(vm, .Invalid, "asm.CodeBuf: invalid or freed buffer")
		res, err := jit_call_f64(buf, floats_of(a[1]))
		if err != "" do return loki.vm_fail(vm, .Failed, "asm.CodeBuf.call_f64: %s", err)
		return loki.float_value(res)
	})

	loki.vm_bind(vm, "asm.__buf_free", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		free_buf(a[0].i)
		return {}
	})

	loki.vm_guard(vm, .Jit_Asm, -1, "asm.run", "asm.run_args", "asm.run_f64", "asm.compile", "asm.load", "asm.__buf_call_i64", "asm.__buf_call_f64", "asm.__buf_free")
	for name in ([]string{"asm.write_elf64", "asm.write_pe64", "asm.write_elf64_src", "asm.write_pe64_src"}) do loki.vm_guard_path(vm, name, .Fs_Mutate, 1)
}

shutdown :: proc() {
	sync.mutex_lock(&buf_mu)
	defer sync.mutex_unlock(&buf_mu)
	for _, &b in buf_map {
		jit_free(&b)
	}
	delete(buf_map)
	buf_map = nil
}

@(private)
wrap_code_buf :: proc(vm: ^loki.VM, buf: Jit_Buf) -> loki.Value {
	sync.mutex_lock(&buf_mu)
	next_buf_id += 1
	id := next_buf_id
	buf_map[id] = buf
	sync.mutex_unlock(&buf_mu)

	v := loki.vm_new_struct(vm, "asm.CodeBuf")
	loki.struct_set(v, "id", loki.int_value(id))
	loki.struct_set(v, "size", loki.int_value(i64(buf.size)))
	return v
}

@(private)
lookup_buf :: proc(id: i64) -> (Jit_Buf, bool) {
	if id <= 0 do return {}, false
	sync.mutex_lock(&buf_mu)
	defer sync.mutex_unlock(&buf_mu)
	b, ok := buf_map[id]
	if !ok || b.ptr == nil do return {}, false
	return b, true
}

@(private)
free_buf :: proc(id: i64) {
	if id <= 0 do return
	sync.mutex_lock(&buf_mu)
	defer sync.mutex_unlock(&buf_mu)
	if b, ok := buf_map[id]; ok {
		tmp := b
		jit_free(&tmp)
		delete_key(&buf_map, id)
	}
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
