#+build !amd64
package loki

// There is no machine code for this processor (native_amd64.odin).
@(private)
nat_execute :: proc(vm: ^VM, f: ^Func, argc: int, closure: ^Func_Obj) -> bool {
	unreachable()
}
