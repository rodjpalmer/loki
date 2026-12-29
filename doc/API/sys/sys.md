# API — `loki:sys`

Process environment, command-line arguments, working directory, standard I/O streams (`io.BinaryIO`), and subprocess execution. Registered by `loki.exe` (omitted by sandboxed hosts). Source of truth: [`loki/sys/sys.odin`](../../../loki/sys/sys.odin).

```c
import "loki:sys";
```

## Functions

| Signature | Notes |
|---|---|
| `string[] args()` | Arguments passed after the script path (or `--`) on the command line |
| `string env(string name)` | Environment variable value, or `""` if unset |
| `bool has_env(string name)` | Whether the environment variable is set |
| `void! set_env(string name, string value)` | Sets an environment variable for this process |
| `string! cwd()` | Current working directory |
| `void! chdir(string path)` | Changes the current working directory |
| `void exit(int code)` | Exits the process immediately with `code` |
| `ExecResult! exec(string[] cmd)` | Runs a subprocess (`cmd[0]` = executable, `cmd[1:]` = args) and captures stdout/stderr |
| `StdStream stdin()`, `stdout()`, `stderr()` | Standard streams implementing `io.BinaryIO` (wrap with `io.text(...)` for lines) |

With a [policy](../runtime/bastion.md) these are limited: `env` only knows the variables it allows, `cwd` and `chdir` stay inside the root, and `exec`, `set_env` and `exit` may be denied.

## `sys.ExecResult`

| Field | Notes |
|---|---|
| `int exit_code` | Process exit status |
| `string stdout` | Captured standard output |
| `string stderr` | Captured standard error |
