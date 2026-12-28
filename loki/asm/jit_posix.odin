#+build !windows
package loki_asm

import "core:c"
import "core:mem"
import "core:strings"
import "core:sys/posix"

@(private) PROT_READ  :: c.int(0x1)
@(private) PROT_WRITE :: c.int(0x2)
@(private) PROT_EXEC  :: c.int(0x4)

when ODIN_OS == .Darwin {
	@(private) MAP_PRIVATE :: c.int(0x0002)
	@(private) MAP_ANON    :: c.int(0x1000)
} else {
	@(private) MAP_PRIVATE :: c.int(0x0002)
	@(private) MAP_ANON    :: c.int(0x0020)
}

foreign import libc "system:c"
@(default_calling_convention = "c")
foreign libc {
	mmap     :: proc(addr: rawptr, length: c.size_t, prot, flags, fd: c.int, offset: c.long) -> rawptr ---
	mprotect :: proc(addr: rawptr, length: c.size_t, prot: c.int) -> c.int ---
	munmap   :: proc(addr: rawptr, length: c.size_t) -> c.int ---
}

@(private)
platform_jit_alloc :: proc(code: []u8, data: []u8) -> (Jit_Buf, string) {
	text_aligned := int(align_up(u64(len(code)), JIT_PAGE_SIZE))
	data_aligned := int(align_up(u64(len(data)), JIT_PAGE_SIZE)) if len(data) > 0 else 0
	total := text_aligned + data_aligned

	ptr := mmap(nil, c.size_t(total), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
	if ptr == nil || uintptr(ptr) == ~uintptr(0) do return {}, "mmap failed"

	mem.copy(ptr, raw_data(code), len(code))
	if len(data) > 0 {
		dst := rawptr(uintptr(ptr) + uintptr(text_aligned))
		mem.copy(dst, raw_data(data), len(data))
	}

	// Mark only the .text page range as RX; any trailing .data pages remain RW.
	if mprotect(ptr, c.size_t(text_aligned), PROT_READ | PROT_EXEC) != 0 {
		_ = munmap(ptr, c.size_t(total))
		return {}, "mprotect(PROT_READ|PROT_EXEC) failed"
	}
	return Jit_Buf{ptr = ptr, size = len(code), alloc_size = total}, ""
}

@(private)
platform_jit_free :: proc(buf: Jit_Buf) {
	if buf.ptr != nil {
		sz := buf.alloc_size if buf.alloc_size > 0 else buf.size
		_ = munmap(buf.ptr, c.size_t(sz))
	}
}

@(private)
platform_make_executable :: proc(path: string) {
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	_ = posix.chmod(cpath, {.IRUSR, .IWUSR, .IXUSR, .IRGRP, .IXGRP, .IROTH, .IXOTH})
}
