// -test: running the test blocks.
//
// Part of the runtime that loki-tp copies into the programs it writes: all of
// it below the marker line. To check it by itself:
//     odin check tools/loki-tp/rt -no-entry-point
package rt

import "core:c/libc"
import "core:fmt"

//---
// Returns an Error object if the test returned one.
Loki_Test :: struct {
	name: string,
	run:  proc() -> rawptr,
}

// Globals: what is in registers doesn't survive the jump out of a failed test.
_loki_test_at: int
_loki_test_passed: int

_loki_run_tests :: proc(tests: []Loki_Test) -> ! {
	if len(tests) == 0 {
		fmt.println("0 tests found")
		_loki_exit(0)
	}
	for _loki_test_at < len(tests) {
		_loki_run_test(tests[_loki_test_at])
		_loki_test_at += 1
	}
	fmt.printf("%d/%d tests passed\n", _loki_test_passed, len(tests))
	_loki_exit(0 if _loki_test_passed == len(tests) else 1)
}

_loki_run_test :: #force_no_inline proc(t: Loki_Test) {
	name := t.name
	if libc.setjmp(&_loki_test_jump) != 0 { // _loki_panic
		_loki_in_test = false
		fmt.printf("FAIL  %s\n  %s\n", name, _loki_test_error)
		return
	}
	_loki_in_test = true
	err := (^Loki_Error)(t.run())
	_loki_in_test = false
	if err != nil {
		fmt.printf("FAIL  %s\n  %s\n", name, _loki_error_story(err))
		return
	}
	fmt.printf("PASS  %s\n", name)
	_loki_test_passed += 1
}
