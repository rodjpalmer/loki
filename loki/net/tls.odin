package loki_net

import "base:runtime"
import tls "tls13"
import "core:fmt"
import "core:net"
import "core:sync"
import "core:sync/chan"
import "core:thread"
import "core:time"

// tls13 (a copy of core:crypto/tls, see its README) only has calls that block for as long as it takes, on a
// blocking socket. Waiting on the socket first doesn't help: the bytes that
// arrive may not hold any data, or the data may have arrived with an earlier
// record. So each direction of a TLS connection has a thread that makes the
// blocking calls, and the script's calls wait for that thread with a time limit.
//
// A call that times out leaves its transfer going. Nothing is lost: the next
// read takes what arrived, and the next write waits for the previous one first.

@(private) TLS_CHUNK :: 16 * 1024 // one record

@(private)
Pump_State :: enum { Idle, Busy, Done }

@(private)
Pump :: struct {
	sock:    ^tls.Socket,
	sending: bool,
	mutex:   sync.Mutex,   // guards everything below
	changed: sync.Cond,
	thread:  ^thread.Thread, // started by the first transfer
	state:   Pump_State,   // while Busy, `buf` and `size` belong to the thread
	stop:    bool,
	buf:     [TLS_CHUNK]u8,
	pos:     int,          // reading: what the script has taken
	size:    int,
	err:     tls.Error,    // stays: a failed connection doesn't recover
}

@(private)
Tls_Conn :: struct {
	sock: tls.Socket,
	rx:   Pump,
	tx:   Pump,
}

@(private)
pump_main :: proc(p: ^Pump) {
	sync.mutex_lock(&p.mutex)
	defer sync.mutex_unlock(&p.mutex)
	for {
		for p.state != .Busy && !p.stop do sync.cond_wait(&p.changed, &p.mutex)
		if p.stop do return
		sync.mutex_unlock(&p.mutex)
		n: int
		err: tls.Error
		if p.sending do n, err = tls.send(p.sock, p.buf[:p.size])
		else do n, err = tls.recv(p.sock, p.buf[:])
		sync.mutex_lock(&p.mutex)
		p.pos = 0
		p.size = n
		p.err = err
		p.state = .Done
		sync.cond_broadcast(&p.changed)
	}
}

// Hands the transfer to the thread. The mutex must be held.
@(private)
pump_start :: proc(p: ^Pump) -> bool {
	if p.thread == nil {
		// Like the entry, it can outlive the VM that made it.
		context.allocator = runtime.heap_allocator()
		p.thread = thread.create_and_start_with_poly_data(p, pump_main)
		if p.thread == nil do return false
	}
	p.state = .Busy
	sync.cond_broadcast(&p.changed)
	return true
}

// Until the thread is done with its transfer. The mutex must be held.
@(private)
pump_wait :: proc(e: ^Entry, p: ^Pump, d: Deadline) -> Wait {
	for {
		if sync.atomic_load(&e.closed) do return .Closed
		if p.state != .Busy do return .Ready
		ms, over := next_slice(d)
		if over do return .Timed_Out
		sync.cond_wait_with_timeout(&p.changed, &p.mutex, time.Duration(max(ms, 1)) * time.Millisecond)
	}
}

// Until there is something to read, the end included. The mutex must be held.
@(private)
tls_fill :: proc(e: ^Entry, d: Deadline) -> Wait {
	p := &e.tls.rx
	if p.state == .Done && p.pos == p.size && p.err == nil do p.state = .Idle
	if p.state == .Idle && !pump_start(p) {
		p.err = runtime.Allocator_Error.Out_Of_Memory
		p.state = .Done
	}
	return pump_wait(e, p, d)
}

// Empty at the end. With .Ready, err says if it failed.
@(private)
tls_read :: proc(e: ^Entry, buf: []u8, d: Deadline) -> (n: int, w: Wait, err: tls.Error) {
	p := &e.tls.rx
	sync.mutex_lock(&p.mutex)
	defer sync.mutex_unlock(&p.mutex)
	for {
		w = tls_fill(e, d)
		if w != .Ready do return
		if p.pos < p.size {
			n = copy(buf, p.buf[p.pos:p.size])
			p.pos += n
			return
		}
		if p.err != nil do return 0, .Ready, p.err
		// Another call took it first: wait for more.
	}
}

// Sends up to TLS_CHUNK bytes of data, or says why not.
@(private)
tls_write :: proc(e: ^Entry, data: []u8, d: Deadline) -> (n: int, w: Wait, err: tls.Error) {
	p := &e.tls.tx
	sync.mutex_lock(&p.mutex)
	defer sync.mutex_unlock(&p.mutex)
	w = pump_wait(e, p, d) // one that timed out may still be going
	if w != .Ready || p.err != nil do return 0, w, p.err
	n = copy(p.buf[:], data)
	p.size = n
	if !pump_start(p) do return 0, .Ready, runtime.Allocator_Error.Out_Of_Memory
	w = pump_wait(e, p, d)
	if w == .Ready do err = p.err
	return
}

@(private)
tls_ready :: proc(e: ^Entry, d: Deadline) -> Wait {
	p := &e.tls.rx
	sync.mutex_lock(&p.mutex)
	defer sync.mutex_unlock(&p.mutex)
	w := tls_fill(e, d)
	// Bytes are there: a moment to decrypt them, so that ready(0) sees them.
	if w == .Timed_Out && poll_socket(e.sock, .Read, 0) do w = tls_fill(e, deadline(20))
	return w
}

// Ends the threads, closes the connection and frees it. No call may be using it.
@(private)
tls_destroy :: proc(c: ^Tls_Conn) {
	for p in ([2]^Pump{&c.rx, &c.tx}) {
		if p.thread == nil do continue
		sync.mutex_lock(&p.mutex)
		p.stop = true
		busy := p.state == .Busy
		sync.cond_broadcast(&p.changed)
		sync.mutex_unlock(&p.mutex)
		if busy {
			// It may be waiting for an answer that never comes. tls.close() would
			// free the channel under it, so close that first. This is the one
			// place that depends on how tls13 works inside.
			if p.sending do chan.close(c.sock._state.tx_resp_chan)
			else do chan.close(c.sock._state.rx_resp_chan)
		}
		thread.join(p.thread)
	}
	tls.close(&c.sock) // after this nothing writes to the buffers any more
	context.allocator = runtime.heap_allocator()
	if c.rx.thread != nil do thread.destroy(c.rx.thread)
	if c.tx.thread != nil do thread.destroy(c.tx.thread)
	free(c)
}

// --- the handshake --------------------------------------------------------------

@(private)
Handshake :: struct {
	conn:     ^Tls_Conn,
	sock:     net.TCP_Socket,
	host:     string,
	insecure: bool,
	err:      tls.Error,
	done:     sync.Sema,
}

// Takes over the socket. conn is nil if it didn't work: w says if the time ran
// out or the host is shutting down, or else err what was wrong.
@(private)
tls_connect :: proc(sock: net.TCP_Socket, host: string, insecure: bool, d: Deadline) -> (conn: ^Tls_Conn, w: Wait, err: tls.Error) {
	context.allocator = runtime.heap_allocator()
	c := new(Tls_Conn)
	h := Handshake{conn = c, sock = sock, host = host, insecure = insecure}
	t := thread.create_and_start_with_poly_data(&h, proc(h: ^Handshake) {
		h.err = tls.client_handshake(
			&h.conn.sock, h.sock, h.host,
			store = nil,
			unsafe_skip_verify = h.insecure,
			allocator = runtime.heap_allocator(),
		)
		sync.sema_post(&h.done)
	})
	if t == nil {
		net.close(sock)
		free(c)
		return nil, .Ready, runtime.Allocator_Error.Out_Of_Memory
	}
	for {
		ms, over := next_slice(d)
		if sync.sema_wait_with_timeout(&h.done, time.Duration(max(ms, 1)) * time.Millisecond) do break
		if sync.atomic_load(&table.stopping) do w = .Closed
		else if over do w = .Timed_Out
		else do continue
		net.close(sock) // ends the call it is waiting in
		break
	}
	thread.destroy(t) // joins
	if w == .Ready && h.err == nil {
		c.rx.sock = &c.sock
		c.tx.sock = &c.sock
		c.tx.sending = true
		return c, .Ready, nil
	}
	if w == .Ready {
		net.close(sock) // a failed handshake leaves it open, and has no threads
		free(c)
	} else if h.err == nil {
		tls.close(&c.sock) // it got there at the very last moment
		free(c)
	} else {
		free(c)
	}
	return nil, w, h.err
}

// What went wrong, for people
@(private)
tls_reason :: proc(err: tls.Error) -> string {
	if err == tls.Protocol_Error.Protocol_Version do return "TLS handshake failed: the server doesn't speak TLS 1.3, and Loki speaks nothing older"
	return fmt.tprintf("TLS handshake failed (%v)", err)
}
