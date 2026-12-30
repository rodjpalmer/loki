// What core.odin and queue.odin call when a program needs no module functions.
// Not part of the package check: it is the other half of host.odin.
#+build ignore
package rt

//---
_loki_host_stop :: proc() {}
_loki_restore_console :: proc() {}
_loki_host_thread_stop :: proc() {}
