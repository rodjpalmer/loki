#+build !windows
package loki_asm

import "core:c"
import "core:mem"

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
platform_jit_alloc :: proc(code: []u8) -> (Jit_Buf, string) {
	sz := c.size_t(len(code))
	ptr := mmap(nil, sz, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
	if ptr == nil || uintptr(ptr) == ~uintptr(0) do return {}, "mmap failed"

	mem.copy(ptr, raw_data(code), len(code))

	if mprotect(ptr, sz, PROT_READ | PROT_EXEC) != 0 {
		_ = munmap(ptr, sz)
		return {}, "mprotect(PROT_READ|PROT_EXEC) failed"
	}
	return Jit_Buf{ptr = ptr, size = len(code)}, ""
}

@(private)
platform_jit_free :: proc(buf: Jit_Buf) {
	if buf.ptr != nil {
		_ = munmap(buf.ptr, c.size_t(buf.size))
	}
}
