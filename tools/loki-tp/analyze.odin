// The type inference is loki/infer.odin.
package main

import "core:fmt"
import loki "../../loki"

TP_Program          :: loki.TP_Program
TP_Func_Analysis    :: loki.TP_Func_Analysis
TP_Mode             :: loki.TP_Mode
TP_Game_Fn          :: loki.TP_Game_Fn
tp_compute_type     :: loki.tp_compute_type
tp_is_signed_int    :: loki.tp_is_signed_int
tp_is_unsigned_int  :: loki.tp_is_unsigned_int
tp_is_int_like      :: loki.tp_is_int_like
tp_is_supported_native :: loki.tp_is_supported_native
tp_hint_at          :: loki.tp_hint_at
tp_step             :: loki.tp_step
tp_func_type        :: loki.tp_func_type
tp_ref_type         :: loki.tp_ref_type
tp_method_func_type :: loki.tp_method_func_type

tp_analyze_program :: proc(prog: ^loki.Program, tests: bool, allocator := context.temp_allocator) -> (tp: TP_Program, err: string) {
	tp, err = loki.tp_analyze_program(prog, tests, allocator)
	if err != "" do err = fmt.tprintf("loki-tp: %s", err)
	return
}
