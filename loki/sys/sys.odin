// loki:sys - process, environment, CLI arguments, stdio BinaryIO streams, and
// subprocess execution (`import "loki:sys";`).
//
// Opt-in host module (registered by the runner; sandboxed hosts omit it).
package loki_sys

import "base:runtime"
import "core:os"
import "core:strings"
import "core:sync"
import loki ".."

MODULE :: `
// loki:sys - CLI arguments, environment variables, working directory,
// stdin/stdout/stderr (implementing io.BinaryIO), exit, and subprocess exec.
//
//     import "loki:sys";
//     import "loki:io";
//     for (string a : sys.args()) print("arg:", a);
//     sys.ExecResult r = try sys.exec(["odin", "version"]);
//     print(r.exit_code, r.stdout);

// Implements io.BinaryIO for stdin (fd 0), stdout (fd 1), and stderr (fd 2).
class StdStream {
    int fd;

    binary! read(int count)    { return std_read(this, count); }
    void!   write(binary data) { return std_write(this, data); }
    void    close()            {}
}

class ExecResult {
    int    exit_code;
    string stdout;
    string stderr;
}

StdStream stdin()  { return StdStream{.fd = 0}; }
StdStream stdout() { return StdStream{.fd = 1}; }
StdStream stderr() { return StdStream{.fd = 2}; }

extern string[]    args();
extern string      env(string name);
extern bool        has_env(string name);
extern void!       set_env(string name, string value);
extern string!     cwd();
extern void!       chdir(string path);
extern void        exit(int code);
extern ExecResult! exec(string[] cmd);

extern binary!     std_read(StdStream s, int count);
extern void!       std_write(StdStream s, binary data);
`

@(private) sys_mu:   sync.Mutex
@(private) sys_args: []string

// Call before loki.vm_load. `script_args` are the arguments passed after the script path.
// They are the whole process's: nil leaves them as they are, for a second VM.
register :: proc(vm: ^loki.VM, script_args: []string = nil) {
	sync.mutex_lock(&sys_mu)
	if script_args != nil do for s in sys_args do delete(s, runtime.heap_allocator())
	if script_args != nil do delete(sys_args, runtime.heap_allocator())
	if len(script_args) > 0 {
		cp := make([]string, len(script_args), runtime.heap_allocator())
		for s, i in script_args do cp[i] = strings.clone(s, runtime.heap_allocator())
		sys_args = cp
	} else if script_args != nil {
		sys_args = nil
	}
	sync.mutex_unlock(&sys_mu)

	loki.vm_add_module(vm, "loki:sys", MODULE)
	loki.vm_bind(vm, "sys.args", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sync.mutex_lock(&sys_mu)
		defer sync.mutex_unlock(&sys_mu)
		items := make([]loki.Value, len(sys_args), context.temp_allocator)
		for s, i in sys_args do items[i] = loki.vm_string(vm, s)
		return loki.vm_new_slice(vm, "string", items)
	})
	loki.vm_bind(vm, "sys.env", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		val, found := os.lookup_env(loki.as_string(a[0]), context.temp_allocator)
		if !found do return loki.vm_string(vm, "")
		return loki.vm_string(vm, val)
	})
	loki.vm_bind(vm, "sys.has_env", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		_, found := os.lookup_env(loki.as_string(a[0]), context.temp_allocator)
		return loki.bool_value(found)
	})
	loki.vm_bind(vm, "sys.set_env", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if err := os.set_env(loki.as_string(a[0]), loki.as_string(a[1])); err != nil {
			return loki.vm_fail(vm, .Failed, "set_env: %v", err)
		}
		return {}
	})
	loki.vm_bind(vm, "sys.cwd", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if vm.root != "" do return loki.vm_string(vm, vm.cwd)
		dir, err := os.get_working_directory(context.temp_allocator)
		if err != nil do return loki.vm_fail(vm, .Failed, "cwd: %v", err)
		return loki.vm_string(vm, dir)
	})
	loki.vm_bind(vm, "sys.chdir", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if vm.root != "" { // the VM's own, not the process's
			if loki.vm_set_cwd(vm, loki.as_string(a[0])) do return {}
			return loki.vm_fail(vm, .NotFound, "chdir '%s': no such folder", loki.as_string(a[0]))
		}
		path, allowed := loki.vm_path(vm, loki.as_string(a[0]), .Sys_Chdir)
		if !allowed do return loki.vm_path_denied(vm, loki.as_string(a[0]))
		if err := os.set_working_directory(path); err != nil {
			return loki.vm_fail(vm, .NotFound, "chdir '%s': %v", loki.as_string(a[0]), err)
		}
		return {}
	})
	loki.vm_bind(vm, "sys.exit", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		loki.restore_console()
		os.exit(int(loki.as_int(a[0])))
	})
	loki.vm_bind(vm, "sys.exec", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		items := loki.as_slice(a[0])
		if len(items) == 0 do return loki.vm_fail(vm, .Invalid, "exec: command list is empty")
		cmd := make([]string, len(items), context.temp_allocator)
		for v, i in items do cmd[i] = loki.as_string(v)

		state, stdout_b, stderr_b, err := os.process_exec(os.Process_Desc{command = cmd}, context.temp_allocator)
		if err != nil {
			return loki.vm_fail(vm, .Failed, "exec '%s': %v", cmd[0], err)
		}
		res := loki.vm_new_struct(vm, "sys.ExecResult")
		loki.struct_set(res, "exit_code", loki.int_value(i64(state.exit_code)))
		loki.struct_set(res, "stdout", loki.vm_string(vm, string(stdout_b)))
		loki.struct_set(res, "stderr", loki.vm_string(vm, string(stderr_b)))
		return res
	})
	loki.vm_bind(vm, "sys.std_read", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		fd_v, _ := loki.struct_field(a[0], "fd")
		if loki.as_int(fd_v) != 0 do return loki.vm_fail(vm, .Denied, "cannot read from stdout/stderr")
		count := int(loki.as_int(a[1]))
		if count < 0 do return loki.vm_fail(vm, .Invalid, "count is negative")
		if count == 0 do return loki.vm_binary(vm, nil)
		buf := make([]u8, min(count, 1024 * 1024), context.temp_allocator)
		n, err := os.read(os.stdin, buf)
		if err != nil && n <= 0 {
			if err == .EOF do return loki.vm_binary(vm, nil)
			return loki.vm_fail(vm, .Failed, "stdin read: %v", err)
		}
		return loki.vm_binary(vm, buf[:n])
	})
	loki.vm_bind(vm, "sys.std_write", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		fd_v, _ := loki.struct_field(a[0], "fd")
		fd := loki.as_int(fd_v)
		f: ^os.File
		if fd == 1 do f = os.stdout
		else if fd == 2 do f = os.stderr
		else do return loki.vm_fail(vm, .Denied, "cannot write to stdin")
		bs := loki.as_bytes(a[1])
		for len(bs) > 0 {
			n, err := os.write(f, bs)
			if err != nil do return loki.vm_fail(vm, .Failed, "std write: %v", err)
			bs = bs[n:]
		}
		return {}
	})
	loki.vm_guard(vm, .Env_Read, 0, "sys.env", "sys.has_env")
	loki.vm_guard(vm, .Env_Write, 0, "sys.set_env")
	loki.vm_guard(vm, .Proc_Exec, 0, "sys.exec")
	loki.vm_guard(vm, .Sys_Exit, -1, "sys.exit")
}
