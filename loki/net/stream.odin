package loki_net

import "base:runtime"
import "core:crypto/tls"
import "core:fmt"
import "core:net"
import "core:sync"
import loki ".."

// Connections for other packages written in Odin (loki/postgres), with the same
// rules as the script's own: the bastion is asked, calls have a time limit, and
// shutdown() ends them.

Stream :: struct {
	entry: ^Entry, // this counts as one of its users until stream_close()
	id:    i64,
}

// fail: the script's Error, if ok is false.
stream_open :: proc(vm: ^loki.VM, host: string, port: i64, timeout_ms: i64) -> (s: Stream, fail: loki.Value, ok: bool) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	sock, _, f := open_socket(vm, host, port, deadline(timeout_ms))
	if f.kind != .Nil do return {}, f, false
	_ = net.set_option(sock, .TCP_Nodelay, true)
	id := add(vm, sock)
	if id == 0 do return {}, closed(vm), false
	sync.mutex_lock(&table.mutex)
	defer sync.mutex_unlock(&table.mutex)
	e := table.entries[id]
	if e == nil do return {}, closed(vm), false // shutdown() came in between
	e.users += 1
	return {e, id}, {}, true
}

// Goes on in TLS. After an error the stream can only be closed.
stream_start_tls :: proc(s: Stream, host: string, insecure: bool, timeout_ms: i64) -> (err: string) {
	e := s.entry
	conn, w, terr := tls_connect(e.sock, host, insecure, deadline(timeout_ms))
	sync.mutex_lock(&table.mutex)
	defer sync.mutex_unlock(&table.mutex)
	e.tls = conn
	if conn != nil do return ""
	e.no_sock = true // tls_connect closed it
	if w != .Ready do return wait_text(w)
	return fmt.tprintf("TLS handshake failed (%v)", terr)
}

// At least one byte, or an error. timeout_ms < 0: no limit.
stream_read :: proc(s: Stream, buf: []u8, timeout_ms: i64) -> (n: int, err: string) {
	e := s.entry
	d := deadline(timeout_ms)
	if e.tls != nil {
		got, w, terr := tls_read(e, buf, d)
		if w != .Ready do return 0, wait_text(w)
		if got > 0 do return got, ""
		if terr == nil || terr == tls.Protocol_Error.Close_Notify do return 0, "connection lost"
		return 0, fmt.tprintf("TLS read error: %v", terr)
	}
	for {
		if e.no_sock || sync.atomic_load(&e.closed) do return 0, wait_text(.Closed)
		got, nerr := net.recv_tcp(e.sock, buf)
		if nerr == nil do return got, "" if got > 0 else "connection lost"
		if nerr == .Interrupted do continue
		if nerr != .Would_Block {
			_, text := describe(nerr)
			return 0, text
		}
		if w := wait(e, .Read, d); w != .Ready do return 0, wait_text(w)
	}
}

stream_write :: proc(s: Stream, data: []u8, timeout_ms: i64) -> (err: string) {
	e := s.entry
	data := data
	for len(data) > 0 {
		d := deadline(timeout_ms) // for no progress at all
		if e.tls != nil {
			n, w, terr := tls_write(e, data, d)
			if w != .Ready do return wait_text(w)
			if terr != nil do return fmt.tprintf("TLS write error: %v", terr)
			data = data[n:]
			continue
		}
		if e.no_sock || sync.atomic_load(&e.closed) do return wait_text(.Closed)
		n, nerr := net.send_tcp(e.sock, data[:min(len(data), CHUNK)])
		data = data[n:]
		if nerr == nil || nerr == .Interrupted do continue
		if nerr != .Would_Block {
			_, text := describe(nerr)
			return text
		}
		if w := wait(e, .Write, d); w != .Ready do return wait_text(w)
	}
	return ""
}

// Ends the calls that are waiting on it in other threads.
stream_interrupt :: proc(s: Stream) {
	sync.mutex_lock(&table.mutex)
	defer sync.mutex_unlock(&table.mutex)
	if _, there := table.entries[s.id]; !there do return
	delete_key(&table.entries, s.id)
	retire(s.entry)
}

// No other call may be using it.
stream_close :: proc(s: Stream) {
	if s.entry == nil do return
	stream_interrupt(s)
	release(s.entry)
}

@(private)
wait_text :: proc(w: Wait) -> string {
	return "timed out" if w == .Timed_Out else "the connection is closed"
}
