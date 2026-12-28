// Memory: a mark and sweep heap per thread.
//
// Part of the runtime that loki-tp copies into the programs it writes: all of
// it below the marker line. To check it by itself:
//     odin check tools/loki-tp/rt -no-entry-point
package rt

import "base:intrinsics"
import "base:runtime"
import "core:c/libc"
import "core:mem"
import "core:mem/virtual"

//---
// Everything a program makes comes from this allocator. It is conservative: any
// word on the stack, in a global or in a live block that could point into a block
// keeps that block alive. So nothing in the generated code has to say what it
// uses, and what nobody can reach is reclaimed, cycles too.

LOKI_PAGE :: 64 << 10
LOKI_SMALL_MAX :: 2048

Loki_Page_Kind :: enum u8 { Free, Small, Large, Tail }

Loki_Page :: struct {
	kind:   Loki_Page_Kind,
	class:  u8,
	size:   int,     // Small: of a block. Large: in bytes
	pages:  int,     // Large: how many. Tail: how far back the first one is
	count:  int,     // Small: blocks in the page
	used:   [64]u64, // Small: a bit per block. Large: only the first bit
	marked: [64]u64,
}

Loki_Run :: struct { // free blocks next to each other, ready to hand out
	at, end: uintptr,
	clean:   bool, // still zero
}

Loki_Heap :: struct {
	base:      uintptr,
	reserved:  uint,
	committed: uint,
	pages:     []Loki_Page, // reserved for the whole heap, committed as it grows
	mem:       []u8,
	pages_mem: []u8,
	top:       int, // pages in use or free below this one
	runs:      [len(LOKI_CLASSES)]Loki_Run,
	partial:   [len(LOKI_CLASSES)][dynamic]int, // pages with free blocks
	spans:     [dynamic][2]int, // free pages: first, how many
	stack:     [dynamic][2]uintptr, // marking: blocks still to scan
	stack_hi:  uintptr,
	allocated: int, // bytes since the last collection
	live:      int, // bytes after it
}

LOKI_CLASSES :: [?]int{
	16, 32, 48, 64, 80, 96, 112, 128, 160, 192, 256, 320, 384, 448, 512, 640, 768, 1024, 1280, 1536, 2048,
}
@(rodata) _loki_classes := LOKI_CLASSES
_loki_class_of: [LOKI_SMALL_MAX / 16 + 1]u8

LOKI_GC_MIN :: 64 << 20 // never collects by itself before this many new bytes

_loki_heap_init :: proc(h: ^Loki_Heap, reserve: uint, stack_hi: rawptr) {
	c := 0
	for i in 0 ..= LOKI_SMALL_MAX / 16 {
		if i * 16 > _loki_classes[c] do c += 1
		_loki_class_of[i] = u8(c)
	}
	h.stack_hi = uintptr(stack_hi)
	// Ask for less when the system is short of address space.
	for size := reserve; size >= 1 << 28; size /= 2 {
		mem_, err := virtual.reserve(size + LOKI_PAGE)
		if err != nil do continue
		h.pages_mem, err = virtual.reserve((size / LOKI_PAGE) * size_of(Loki_Page))
		if err != nil {
			virtual.release(raw_data(mem_), len(mem_))
			continue
		}
		h.mem = mem_
		h.base = (uintptr(raw_data(mem_)) + LOKI_PAGE - 1) &~ (LOKI_PAGE - 1)
		h.reserved = size
		h.pages = ([^]Loki_Page)(raw_data(h.pages_mem))[:size / LOKI_PAGE]
		break
	}
	if h.reserved == 0 do _loki_out_of_memory()
	heap := runtime.heap_allocator()
	h.spans = make([dynamic][2]int, heap)
	h.stack = make([dynamic][2]uintptr, heap)
	for &p in h.partial do p = make([dynamic]int, heap)
}

_loki_heap_destroy :: proc(h: ^Loki_Heap) {
	virtual.release(raw_data(h.mem), len(h.mem))
	virtual.release(raw_data(h.pages_mem), len(h.pages_mem))
	delete(h.spans)
	delete(h.stack)
	for p in h.partial do delete(p)
}

_loki_out_of_memory :: proc() -> ! {
	runtime.print_string("runtime error: out of memory\n")
	intrinsics.trap()
}

// `n` pages next to each other. clean: they are zero.
_loki_pages_take :: proc(h: ^Loki_Heap, n: int) -> (first: int, clean: bool) {
	for &s, i in h.spans {
		if s[1] < n do continue
		first = s[0]
		s[0] += n
		s[1] -= n
		if s[1] == 0 do unordered_remove(&h.spans, i)
		return first, false
	}
	first = h.top
	need := uint(first + n) * LOKI_PAGE
	if need > h.reserved do _loki_out_of_memory()
	if need > h.committed {
		grow := max(need - h.committed, min(max(h.committed / 4, 1 << 20), 64 << 20))
		grow = min((grow + LOKI_PAGE - 1) &~ (LOKI_PAGE - 1), h.reserved - h.committed)
		if virtual.commit(rawptr(h.base + uintptr(h.committed)), grow) != nil do _loki_out_of_memory()
		h.committed += grow
		meta := (h.committed / LOKI_PAGE) * size_of(Loki_Page)
		if virtual.commit(raw_data(h.pages_mem), meta) != nil do _loki_out_of_memory()
	}
	h.top += n
	return first, true
}

_loki_pages_give :: proc(h: ^Loki_Heap, first, n: int) {
	for i in first ..< first + n do h.pages[i].kind = .Free
	// Join it to a free neighbour, so big blocks find room again.
	for &s in h.spans {
		if s[0] + s[1] == first {
			s[1] += n
			return
		}
		if first + n == s[0] {
			s[0] = first
			s[1] += n
			return
		}
	}
	append(&h.spans, [2]int{first, n})
}

// Finds the next free blocks of a class.
_loki_refill :: #force_no_inline proc(h: ^Loki_Heap, c: int) {
	if h.allocated > max(LOKI_GC_MIN, h.live) do _loki_collect(h)
	size := _loki_classes[c]
	r := &h.runs[c]
	for len(h.partial[c]) > 0 {
		pi := h.partial[c][len(h.partial[c]) - 1]
		pg := &h.pages[pi]
		i := pg.count
		for w := 0; w * 64 < pg.count; w += 1 {
			if pg.used[w] == max(u64) do continue
			i = w * 64 + int(intrinsics.count_trailing_zeros(~pg.used[w]))
			break
		}
		if i >= pg.count {
			pop(&h.partial[c]) // full
			continue
		}
		n := 0
		for i + n < pg.count && pg.used[(i + n) / 64] & (1 << uint((i + n) % 64)) == 0 {
			pg.used[(i + n) / 64] |= 1 << uint((i + n) % 64)
			n += 1
		}
		start := h.base + uintptr(pi) * LOKI_PAGE + uintptr(i * size)
		r^ = {start, start + uintptr(n * size), false}
		h.allocated += n * size
		return
	}
	pi, clean := _loki_pages_take(h, 1)
	pg := &h.pages[pi]
	pg^ = {kind = .Small, class = u8(c), size = size, count = LOKI_PAGE / size}
	for i in 0 ..< pg.count do pg.used[i / 64] |= 1 << uint(i % 64)
	start := h.base + uintptr(pi) * LOKI_PAGE
	r^ = {start, start + uintptr(pg.count * size), clean}
	h.allocated += LOKI_PAGE
}

_loki_alloc :: #force_inline proc(h: ^Loki_Heap, size, align: int, zero: bool) -> rawptr {
	if size > LOKI_SMALL_MAX || align > 64 do return _loki_alloc_large(h, size)
	c := int(_loki_class_of[(size + 15) >> 4])
	if align > 16 {
		for c < len(_loki_classes) && _loki_classes[c] % align != 0 do c += 1
	}
	r := &h.runs[c]
	if r.at >= r.end do _loki_refill(h, c)
	p := r.at
	r.at += uintptr(_loki_classes[c])
	if zero && !r.clean do mem.zero(rawptr(p), size)
	return rawptr(p)
}

_loki_alloc_large :: proc(h: ^Loki_Heap, size: int) -> rawptr {
	if h.allocated > max(LOKI_GC_MIN, h.live) do _loki_collect(h)
	n := (size + LOKI_PAGE - 1) / LOKI_PAGE
	pi, clean := _loki_pages_take(h, n)
	h.pages[pi].kind = .Large
	h.pages[pi].size = size
	h.pages[pi].pages = n
	h.pages[pi].used[0] = 1
	h.pages[pi].marked[0] = 0
	for i in 1 ..< n {
		h.pages[pi + i].kind = .Tail
		h.pages[pi + i].pages = i
	}
	h.allocated += size
	p := rawptr(h.base + uintptr(pi) * LOKI_PAGE)
	if !clean do mem.zero(p, size)
	return p
}

// The block that `p` points into.
_loki_find :: #force_inline proc(h: ^Loki_Heap, p: uintptr) -> (pg: ^Loki_Page, i: int, start: uintptr, size: int) {
	if p < h.base do return
	pi := int((p - h.base) / LOKI_PAGE)
	if pi >= h.top do return
	pg = &h.pages[pi]
	switch pg.kind {
	case .Free:
		return nil, 0, 0, 0
	case .Small:
		page := h.base + uintptr(pi) * LOKI_PAGE
		i = int(p - page) / pg.size
		if i >= pg.count || pg.used[i / 64] & (1 << uint(i % 64)) == 0 do return nil, 0, 0, 0
		return pg, i, page + uintptr(i * pg.size), pg.size
	case .Tail:
		pi -= pg.pages
		pg = &h.pages[pi]
		fallthrough
	case .Large:
		return pg, 0, h.base + uintptr(pi) * LOKI_PAGE, pg.size
	}
	return
}

_loki_free :: proc(h: ^Loki_Heap, p: rawptr) {
	pg, i, start, _ := _loki_find(h, uintptr(p))
	if pg == nil || start != uintptr(p) do return
	if pg.kind == .Large {
		_loki_pages_give(h, int((start - h.base) / LOKI_PAGE), pg.pages)
		return
	}
	pg.used[i / 64] &~= 1 << uint(i % 64) // the next collection hands it out again
}

_loki_heap_proc :: proc(
	data: rawptr, mode: mem.Allocator_Mode, size, align: int, old: rawptr, old_size: int, loc := #caller_location,
) -> ([]u8, mem.Allocator_Error) {
	h := (^Loki_Heap)(data)
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed:
		return ([^]u8)(_loki_alloc(h, size, align, mode == .Alloc))[:size], nil
	case .Free:
		if old != nil do _loki_free(h, old)
		return nil, nil
	case .Resize, .Resize_Non_Zeroed:
		if old == nil do return ([^]u8)(_loki_alloc(h, size, align, mode == .Resize))[:size], nil
		if size == 0 {
			_loki_free(h, old)
			return nil, nil
		}
		pg, _, start, _ := _loki_find(h, uintptr(old))
		if pg != nil && start == uintptr(old) {
			room := pg.size if pg.kind == .Small else pg.pages * LOKI_PAGE
			if size <= room {
				if pg.kind == .Large do pg.size = size
				if mode == .Resize && size > old_size do mem.zero(rawptr(uintptr(old) + uintptr(old_size)), size - old_size)
				return ([^]u8)(old)[:size], nil
			}
		}
		p := _loki_alloc(h, size, align, mode == .Resize)
		mem.copy_non_overlapping(p, old, min(size, old_size))
		_loki_free(h, old)
		return ([^]u8)(p)[:size], nil
	case .Query_Features:
		if set := (^mem.Allocator_Mode_Set)(old); set != nil {
			set^ = {.Alloc, .Alloc_Non_Zeroed, .Free, .Resize, .Resize_Non_Zeroed, .Query_Features}
		}
		return nil, nil
	case .Free_All, .Query_Info:
		return nil, .Mode_Not_Implemented
	}
	return nil, .Mode_Not_Implemented
}

_loki_mark :: #force_inline proc(h: ^Loki_Heap, p: uintptr) {
	pg, i, start, size := _loki_find(h, p)
	if pg == nil do return
	bit := u64(1) << uint(i % 64)
	if pg.marked[i / 64] & bit != 0 do return
	pg.marked[i / 64] |= bit
	append(&h.stack, [2]uintptr{start, start + uintptr(size)})
}

// Marks everything reachable from the words in [lo, hi).
_loki_scan :: proc(h: ^Loki_Heap, lo, hi: uintptr) {
	for at := (lo + 7) &~ 7; at + 8 <= hi; at += 8 do _loki_mark(h, (^uintptr)(at)^)
	for len(h.stack) > 0 {
		b := pop(&h.stack)
		for at := b[0]; at + 8 <= b[1]; at += 8 do _loki_mark(h, (^uintptr)(at)^)
	}
}

// Frees every block nothing points to. Returns how many.
_loki_collect :: #force_inline proc(h: ^Loki_Heap) -> int {
	// Calls that returned left pointers behind where the mark phase will keep its
	// own variables: wipe that part of the stack.
	_loki_wipe_stack()
	return _loki_collect_from_here(h)
}
// Only the stack above this small frame is searched, not the collector's own.
_loki_collect_from_here :: #force_no_inline proc(h: ^Loki_Heap) -> int {
	here: uintptr
	return _loki_mark_and_sweep(h, uintptr(&here))
}
_loki_wipe_stack :: #force_no_inline proc "contextless" () {
	old: [4096]u8 = ---
	intrinsics.mem_zero_volatile(&old, size_of(old))
}
_loki_mark_and_sweep :: #force_no_inline proc(h: ^Loki_Heap, stack_lo: uintptr) -> (freed: int) {
	regs: libc.jmp_buf // the registers too: a pointer may be nowhere else
	libc.setjmp(&regs)
	// What was handed out in runs but not used yet isn't in use.
	for &r in h.runs {
		if r.at >= r.end do continue
		pi := int((r.at - h.base) / LOKI_PAGE)
		pg := &h.pages[pi]
		page := h.base + uintptr(pi) * LOKI_PAGE
		for i in int(r.at - page) / pg.size ..< int(r.end - page) / pg.size {
			pg.used[i / 64] &~= 1 << uint(i % 64)
		}
		r = {}
	}
	for &pg in h.pages[:h.top] do pg.marked = {}
	_loki_scan(h, uintptr(&regs), uintptr(&regs) + size_of(regs))
	_loki_scan(h, stack_lo, h.stack_hi)
	_loki_scan_globals(h)
	when LOKI_THREADS do _loki_drop_queues(h)

	h.live = 0
	for &p in h.partial do clear(&p)
	for pi := 0; pi < h.top; pi += 1 {
		pg := &h.pages[pi]
		#partial switch pg.kind {
		case .Small:
			left := 0
			for &w, i in pg.used {
				freed += int(intrinsics.count_ones(w &~ pg.marked[i]))
				w &= pg.marked[i]
				left += int(intrinsics.count_ones(w))
			}
			h.live += left * pg.size
			if left == 0 {
				_loki_pages_give(h, pi, 1)
			} else if left < pg.count {
				append(&h.partial[pg.class], pi)
			}
		case .Large:
			if pg.marked[0] == 0 {
				freed += 1
				n := pg.pages
				_loki_pages_give(h, pi, n)
				pi += n - 1
			} else {
				h.live += pg.size
			}
		}
	}
	h.allocated = 0
	return
}

_loki_is_marked :: proc(h: ^Loki_Heap, p: rawptr) -> bool {
	pg, i, _, _ := _loki_find(h, uintptr(p))
	return pg != nil && pg.marked[i / 64] & (1 << uint(i % 64)) != 0
}
