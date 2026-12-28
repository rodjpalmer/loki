// Platform-independent JIT code buffer & Win64/SysV native ABI dispatch.
package loki_asm

Jit_Buf :: struct {
	ptr:        rawptr,
	size:       int, // user code length (bytes)
	alloc_size: int, // total mapped region size (page-aligned, includes .data if present)
}

JIT_PAGE_SIZE :: 4096

host_arch :: proc() -> string {
	when ODIN_ARCH == .amd64 {
		return "x86_64"
	} else when ODIN_ARCH == .arm64 {
		return "arm64"
	} else {
		return "unknown"
	}
}

host_abi :: proc() -> string {
	when ODIN_OS == .Windows {
		return "win64"
	} else {
		return "sysv"
	}
}

jit_supported :: proc() -> bool {
	return ODIN_ARCH == .amd64
}

// Allocates W^X executable memory (RW -> copy -> RX) holding single-section `code`.
jit_alloc :: proc(code: []u8) -> (buf: Jit_Buf, err: string) {
	when ODIN_ARCH != .amd64 {
		return {}, "JIT execution requires an x86-64 host"
	} else {
		if len(code) == 0 do return {}, "cannot execute empty machine code"
		return platform_jit_alloc(code, nil)
	}
}

// Allocates W^X memory for a Program: `.text` pages are RX, optional `.data`
// pages immediately following `.text` are RW (non-executable), with all
// cross-section RIP-relative fixups resolved to the exact page offset.
jit_alloc_prog :: proc(p: ^Program) -> (buf: Jit_Buf, err: string) {
	when ODIN_ARCH != .amd64 {
		return {}, "JIT execution requires an x86-64 host"
	} else {
		if len(p.text) == 0 do return {}, "cannot execute empty machine code"
		if !p.has_data || len(p.data) == 0 {
			resolved, rerr := program_resolve_text(p, 0, 0, context.temp_allocator)
			if rerr != "" do return {}, rerr
			return platform_jit_alloc(resolved, nil)
		}
		text_aligned := align_up(u64(len(p.text)), JIT_PAGE_SIZE)
		resolved, rerr := program_resolve_text(p, 0, text_aligned, context.temp_allocator)
		if rerr != "" do return {}, rerr
		return platform_jit_alloc(resolved, p.data[:])
	}
}

// The address of a .data label in a buffer made by jit_alloc_prog from `p`.
jit_data_ptr :: proc(buf: Jit_Buf, p: ^Program, label: string) -> rawptr {
	def, ok := p.labels[label]
	if !ok || def.section != .Data || buf.ptr == nil do return nil
	return rawptr(uintptr(buf.ptr) + uintptr(align_up(u64(buf.size), JIT_PAGE_SIZE)) + uintptr(def.offset))
}

jit_free :: proc(buf: ^Jit_Buf) {
	if buf.ptr == nil do return
	platform_jit_free(buf^)
	buf^ = {}
}

// Invokes a JIT buffer using the host C ABI (Win64: rcx, rdx, r8, r9, stack;
// SysV AMD64: rdi, rsi, rdx, rcx, r8, r9), returning rax as i64.
jit_call_i64 :: proc(buf: Jit_Buf, args: []i64) -> (res: i64, err: string) {
	when ODIN_ARCH != .amd64 {
		return 0, "JIT execution requires an x86-64 host"
	} else {
		if buf.ptr == nil do return 0, "cannot call freed or empty JIT buffer"
		switch len(args) {
		case 0:
			fn := cast(proc "c" () -> i64)(buf.ptr)
			return fn(), ""
		case 1:
			fn := cast(proc "c" (i64) -> i64)(buf.ptr)
			return fn(args[0]), ""
		case 2:
			fn := cast(proc "c" (i64, i64) -> i64)(buf.ptr)
			return fn(args[0], args[1]), ""
		case 3:
			fn := cast(proc "c" (i64, i64, i64) -> i64)(buf.ptr)
			return fn(args[0], args[1], args[2]), ""
		case 4:
			fn := cast(proc "c" (i64, i64, i64, i64) -> i64)(buf.ptr)
			return fn(args[0], args[1], args[2], args[3]), ""
		case 5:
			fn := cast(proc "c" (i64, i64, i64, i64, i64) -> i64)(buf.ptr)
			return fn(args[0], args[1], args[2], args[3], args[4]), ""
		case 6:
			fn := cast(proc "c" (i64, i64, i64, i64, i64, i64) -> i64)(buf.ptr)
			return fn(args[0], args[1], args[2], args[3], args[4], args[5]), ""
		case:
			return 0, "jit_call_i64 supports at most 6 integer arguments"
		}
	}
}

// Invokes a JIT buffer passing up to 4 f64 arguments in xmm0..xmm3 and
// returning f64 in xmm0 (identical on both Win64 and SysV AMD64).
jit_call_f64 :: proc(buf: Jit_Buf, args: []f64) -> (res: f64, err: string) {
	when ODIN_ARCH != .amd64 {
		return 0, "JIT execution requires an x86-64 host"
	} else {
		if buf.ptr == nil do return 0, "cannot call freed or empty JIT buffer"
		switch len(args) {
		case 0:
			fn := cast(proc "c" () -> f64)(buf.ptr)
			return fn(), ""
		case 1:
			fn := cast(proc "c" (f64) -> f64)(buf.ptr)
			return fn(args[0]), ""
		case 2:
			fn := cast(proc "c" (f64, f64) -> f64)(buf.ptr)
			return fn(args[0], args[1]), ""
		case 3:
			fn := cast(proc "c" (f64, f64, f64) -> f64)(buf.ptr)
			return fn(args[0], args[1], args[2]), ""
		case 4:
			fn := cast(proc "c" (f64, f64, f64, f64) -> f64)(buf.ptr)
			return fn(args[0], args[1], args[2], args[3]), ""
		case:
			return 0, "jit_call_f64 supports at most 4 float arguments"
		}
	}
}

// One-shot execute helpers matching asm.py's run(code).
run :: proc(code: []u8, args: []i64 = nil) -> (res: i64, err: string) {
	buf, aerr := jit_alloc(code)
	if aerr != "" do return 0, aerr
	defer jit_free(&buf)
	return jit_call_i64(buf, args)
}

run_f64 :: proc(code: []u8, args: []f64 = nil) -> (res: f64, err: string) {
	buf, aerr := jit_alloc(code)
	if aerr != "" do return 0, aerr
	defer jit_free(&buf)
	return jit_call_f64(buf, args)
}
