// Host functions that need nothing but core: (and no loki package).
//
// Part of the runtime that loki-tp copies into the programs it writes: all of
// it below the marker line. To check it by itself:
//     odin check tools/loki-tp/rt -no-entry-point
package rt

import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:strings"
import "core:time"

//---
_loki_start_tick: time.Tick

_loki_time :: proc() -> f64 { return time.duration_seconds(time.tick_since(_loki_start_tick)) }
_loki_sleep :: proc(ms: i64) { if ms > 0 do time.sleep(time.Duration(ms) * time.Millisecond) }

_loki_rand_int :: proc(at: int, lo, hi: i64) -> i64 {
	if hi < lo do _loki_panic(at, "rand_int(%d, %d): hi < lo", lo, hi)
	return lo + rand.int63_max(hi - lo + 1)
}

_loki_io_join :: proc(parts: Loki_Slice(Loki_Bin)) -> Loki_Bin {
	items := transmute([]string)_loki_items(parts)
	return Loki_Bin(strings.concatenate(items))
}
_loki_io_find_byte :: proc(b: Loki_Bin, target, start: i64) -> i64 {
	for i := max(int(start), 0); i < len(b); i += 1 {
		if i64(b[i]) == target do return i64(i)
	}
	return -1
}

_loki_sys_args :: proc() -> Loki_Slice(string) {
	b := make([dynamic]string)
	for a in os.args[1:] do append(&b, a)
	return _loki_slice_own(b)
}
_loki_sys_env :: proc(k: string) -> string {
	v, _ := os.lookup_env(k, context.allocator)
	return v
}
_loki_sys_has_env :: proc(k: string) -> bool {
	_, ok := os.lookup_env(k, context.allocator)
	return ok
}
_loki_sys_set_env :: proc(k, v: string) -> Loki_Res(struct{}) {
	if err := os.set_env(k, v); err != nil do return {err = _loki_make_err(0, fmt.tprintf("set_env: %v", err)), is_err = true}
	return {}
}
_loki_sys_cwd :: proc() -> Loki_Res(string) {
	d, err := os.get_working_directory(context.allocator)
	if err != nil do return {err = _loki_make_err(0, fmt.tprintf("cwd: %v", err)), is_err = true}
	return {val = d}
}
_loki_sys_chdir :: proc(path: string) -> Loki_Res(struct{}) {
	if err := os.set_working_directory(path); err != nil {
		return {err = _loki_make_err(1, fmt.tprintf("chdir '%s': %v", path, err)), is_err = true}
	}
	return {}
}
