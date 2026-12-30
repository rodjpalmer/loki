// Stands in for the part loki-tp generates, so this package can be checked.
// Never copied into a program.
package rt

import loki "../../../loki"

Loki_Error :: struct {
	f_kind:    i64,
	f_message: string,
	f_instigator: ^Loki_Error,
}
LOKI_THREADS :: true
LOKI_TESTS :: true
LOKI_T_INT :: 2
LOKI_T_U64 :: 10
LOKI_T_FLOAT :: 11
LOKI_T_ANY :: 18

_loki_sites := [?]Loki_Site{{"", 0, ""}}
_loki_types := [32]Loki_Type{ 2 = {kind = .Map, ops = _loki_map_ops(string, i64)}}
_loki_fns := [?]Loki_Fn{{}}
_loki_scan_globals :: proc(h: ^Loki_Heap) {}
_loki_global_count := 0
_loki_global :: proc(i: int) -> (tid: int, p: rawptr) { return }

_loki_entry :: ""
_loki_files := [?][2]string{{"", ""}}
_loki_collections := [?][2]string{{"", ""}}
_loki_n_funcs :: 0
_loki_id :: ""
_loki_assets: []u8
_loki_host_register :: proc(vm: ^loki.VM) {}
_loki_host_shutdown :: proc() {}
_loki_has_tick := true
_loki_script_init :: proc() -> (bool, rawptr) { return true, nil }
_loki_script_tick :: proc() -> (bool, rawptr) { return true, nil }
_loki_script_frame :: proc(dt: f64) -> (bool, rawptr) { return true, nil }
_loki_script_shutdown :: proc() -> (bool, rawptr) { return true, nil }

glob_match :: proc(p, s: string, caps: [][2]int, ci: bool) -> bool { return false }
fold :: proc(r: rune) -> rune { return r }

_use :: proc() {
	s := _loki_slice_make(0, i64, 3)
	_loki_slice_sort(s)
	_loki_slice_sort_cmp(s, i64, struct{call: proc(e: rawptr, a, b: i64) -> bool, env: rawptr}{})
	s = _loki_slice_push(s, 1)
	s = _loki_slice_remove(0, s, 1)
	s = _loki_slice_clone(_loki_slice_sub(0, s, 0, 1))
	s, _ = _loki_slice_pop(0, s)
	m := _loki_map_new(string, i64)
	_loki_map_set(0, m, "a", 1)
	_ = _loki_map_clone(m)
	_ = _loki_map_keys(m)
	_ = _loki_map_values(m)
	_ = _loki_box(2, 5)
	_ = _loki_concat("a", "b")
	_ = _loki_raw_to_bin([]f32{1})
	set: Loki_Key_Set(i64)
	_loki_key_add(&set, &_loki_types[2], 1)
	_loki_spawn(0, 1, struct{call: proc(e: rawptr, q: ^Loki_Queue, s: Loki_Any), env: rawptr}{}, {})
}
