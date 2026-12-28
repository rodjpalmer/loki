// The frame clock of games: what the runner's -fps and -tick set and its loop
// keeps up to date, and the script functions for it.
package loki_modules

import loki ".."

Clock :: struct {
	fps:        int, // 0: vsync
	tick_rate:  int,
	ticks:      i64,
	alpha:      f32,
	measured:   f64,
	vsync_on:   bool, // what the renderer has now
	vsync_set:  bool,
}

clock := Clock{tick_rate = 60, measured = 60}

CLOCK_PRELUDE :: `
extern void  set_fps(int fps);         // at most this many frames a second; 0: vsync
extern void  set_tick_rate(int hz);    // how often tick() runs (default 60)
extern float tick_alpha();             // 0..1: this frame's place between two ticks
extern int   ticks();                  // tick() calls so far
extern float fps();                    // measured frames a second
`

@(private)
register_clock :: proc(vm: ^loki.VM) {
	loki.vm_add_prelude(vm, "runner", CLOCK_PRELUDE)
	loki.vm_bind(vm, "set_fps", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		clock.fps = int(max(a[0].i, 0))
		return {}
	}, thread_safe = false)
	loki.vm_bind(vm, "set_tick_rate", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		clock.tick_rate = int(clamp(a[0].i, 1, 10000))
		return {}
	}, thread_safe = false)
	loki.vm_bind(vm, "tick_alpha", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.float_value(f64(clock.alpha))
	}, thread_safe = false)
	loki.vm_bind(vm, "ticks", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.int_value(clock.ticks)
	}, thread_safe = false)
	loki.vm_bind(vm, "fps", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.float_value(clock.measured)
	}, thread_safe = false)
}
