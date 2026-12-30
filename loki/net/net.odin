// loki:net - TCP clients and servers. A connection is an io.BinaryIO, so text,
// JSON and loki:pack work over it as they do on a file. No SDL needed; every
// native is thread-safe.
//
// Scripts hold numbers, not sockets: a handle names an entry in one table for
// the whole process. That lets a connection be sent to a worker, and lets one
// thread close it while another is waiting on it.
//
// Every socket is non-blocking underneath. Calls that wait do so in short
// slices (SLICE_MS), so closing the connection, or shutdown(), ends them.
// TLS connections are the exception: see tls.odin.
package loki_net

import "base:runtime"
import "core:crypto/tls"
import "core:fmt"
import "core:net"
import "core:sync"
import "core:time"
import loki ".."

MODULE :: `
// loki:net - connections between programs, over TCP.
//
//     import "loki:net";
//     void! hello() {
//         net.Connection c = try net.connect("localhost", 4000);
//         io.StringIO t = io.text(c);             // a Connection is an io.BinaryIO
//         try t.write_line("hello");
//         print(try t.read_line());
//         c.close();
//     }
//
//     net.Listener server = try net.listen("localhost", 4000);
//     net.Connection client = try server.accept();    // waits for one
//
// What can go wrong returns an Error. Kinds: .Closed (closed on this side, or
// the connection was lost), .Timeout, .Unreachable (also: refused), .NotFound
// (no such host), .Exists (the port is in use), .Denied, .Invalid, .Failed.
//
// Calls wait. In a game loop, ask ready(0) first, or let a spawned function do
// the waiting. Connections and listeners can be sent to spawned functions: all
// copies are the same connection, and closing one closes it for everyone.
//
// Close what you open: the other side only notices when you do.

// An io.BinaryIO.
class Connection {
    string address;      // the other side
    int port;
    int timeout;         // how long read() and write() may wait, in ms; 0: no limit
    bool is_tls;         // true when opened with connect_tls()
    int handle;
    binary! read(int count) { return conn_read(this, count); }  // what has arrived; waits if nothing has
    void! write(binary data) { return conn_write(this, data); }
    void close() { conn_close(this); }

    // Would read() return at once? Waits up to ms for that; negative: no limit.
    // Also true at the end, and when read() would fail.
    bool ready(int ms) { return conn_ready(this, ms); }
    // Nothing more to write: the other side reads to the end. You can still read.
    void! finish() { return conn_finish(this); }
}

class Listener {
    string address;      // where it listens
    int port;
    int handle;
    Connection! accept() { return listener_accept(this); }      // waits; .Closed once this is closed
    bool ready(int ms) { return listener_ready(this, ms); }     // would accept() return at once?
    void close() { listener_close(this); }                      // accepted connections stay open
}

// host is a name or an address. Gives up after 10 seconds.
extern Connection! connect(string host, int port);

// TLS 1.3 encrypted TCP connection (verifies against the OS certificate store unless insecure = true).
extern Connection! connect_tls(string host, int port, bool insecure = false);

// "localhost" accepts this computer only, and "" any computer that can reach
// this one. Port 0 picks a free one: see port.
extern Listener! listen(string address, int port);

extern binary!     conn_read(Connection c, int count);
extern void!       conn_write(Connection c, binary data);
extern void        conn_close(Connection c);
extern bool        conn_ready(Connection c, int ms);
extern void!       conn_finish(Connection c);
extern Connection! listener_accept(Listener l);
extern bool        listener_ready(Listener l, int ms);
extern void        listener_close(Listener l);
`

// Call before vm_load.
register :: proc(vm: ^loki.VM) {
	sync.atomic_store(&table.stopping, false)
	loki.vm_add_module(vm, "loki:net", MODULE)
	loki.vm_bind(vm, "net.connect", connect)
	loki.vm_bind(vm, "net.connect_tls", connect_tls)
	loki.vm_bind(vm, "net.listen", listen)
	loki.vm_bind(vm, "net.conn_read", conn_read)
	loki.vm_bind(vm, "net.conn_write", conn_write)
	loki.vm_bind(vm, "net.conn_close", close_handle)
	loki.vm_bind(vm, "net.conn_ready", handle_ready)
	loki.vm_bind(vm, "net.conn_finish", conn_finish)
	loki.vm_bind(vm, "net.listener_accept", listener_accept)
	loki.vm_bind(vm, "net.listener_ready", handle_ready)
	loki.vm_bind(vm, "net.listener_close", close_handle)
	register_http(vm)
	loki.vm_guards_itself(vm, .Net_Connect, "net.connect", "net.connect_tls")
	loki.vm_guards_itself(vm, .Net_Listen, "net.listen")
	register_nats(vm)
	register_redis(vm)
	register_mqtt(vm)
}

// Closes everything and ends every call that is waiting. Call it before
// vm_destroy, which waits for the workers: one of them may be in accept().
shutdown :: proc() {
	sync.mutex_lock(&table.mutex)
	defer sync.mutex_unlock(&table.mutex)
	sync.atomic_store(&table.stopping, true)
	for _, e in table.entries do if retire(e) do destroy(e)
	delete(table.entries)
	table.entries = nil
}

// --- the table ------------------------------------------------------------------

@(private) SLICE_MS   :: 100
@(private) CONNECT_MS :: 10_000
@(private) CHUNK      :: 64 * 1024

@(private)
Entry :: struct {
	sock:     net.TCP_Socket,
	tls:      ^Tls_Conn, // non-nil for TLS connections
	owner:    loki.Owner,
	users:    int,       // calls using it now; guarded by table.mutex
	closed:   bool,      // atomic
	no_sock:  bool,      // a TLS handshake failed and closed it
}

@(private)
Table :: struct {
	mutex:    sync.Mutex,
	entries:  map[i64]^Entry,
	last:     i64, // handles are never used twice, so an old one can't name a new socket
	stopping: bool, // atomic
}

@(private)
table: Table

// Takes over the socket. 0 if shutdown() has run.
@(private)
add :: proc(vm: ^loki.VM, sock: net.TCP_Socket, conn: ^Tls_Conn = nil) -> i64 {
	sync.mutex_lock(&table.mutex)
	defer sync.mutex_unlock(&table.mutex)
	if sync.atomic_load(&table.stopping) {
		if conn != nil do tls_destroy(conn)
		else do net.close(sock)
		return 0
	}
	// Entries outlive the VM that made them, so they don't use its allocator.
	if table.entries == nil do table.entries = make(map[i64]^Entry, runtime.heap_allocator())
	e := new(Entry, runtime.heap_allocator())
	e.sock = sock
	e.tls = conn
	e.owner = loki.owner_make(vm)
	table.last += 1
	table.entries[table.last] = e
	return table.last
}

// The socket behind a script object, or nil if it is closed. Pair with release().
@(private)
acquire :: proc(vm: ^loki.VM, self: loki.Value) -> ^Entry {
	h, _ := loki.struct_field(self, "handle")
	sync.mutex_lock(&table.mutex)
	defer sync.mutex_unlock(&table.mutex)
	e := table.entries[loki.as_int(h)]
	if e != nil && !loki.vm_may_use(vm, e.owner) do return nil
	if e != nil do e.users += 1
	return e
}

@(private)
release :: proc(e: ^Entry) {
	sync.mutex_lock(&table.mutex)
	e.users -= 1
	last := e.users == 0 && sync.atomic_load(&e.closed)
	sync.mutex_unlock(&table.mutex)
	if last do destroy(e)
}

// Closes an entry that has left the table; the last call using it frees it.
// The mutex must be held. True if nothing uses it: the caller must destroy() it,
// best without the mutex, because ending a TLS connection can take a moment.
@(private)
retire :: proc(e: ^Entry) -> (unused: bool) {
	sync.atomic_store(&e.closed, true)
	if e.users == 0 do return true
	// Wakes the calls waiting on it. Those on TLS look at `closed` by themselves.
	if e.tls == nil && !e.no_sock do _ = net.shutdown(e.sock, .Both)
	return false
}

@(private)
destroy :: proc(e: ^Entry) {
	if e.tls != nil do tls_destroy(e.tls)
	else if !e.no_sock do net.close(e.sock)
	loki.owner_free(e.owner)
	free(e, runtime.heap_allocator())
}

// --- waiting --------------------------------------------------------------------

@(private)
Wait :: enum { Ready, Timed_Out, Closed }

// A moment to give up at; ms < 0: never.
@(private)
Deadline :: struct {
	start: time.Tick,
	ms:    i64,
}

@(private)
deadline :: proc(ms: i64) -> Deadline {
	return {time.tick_now(), ms}
}

// How long to poll for next, and whether the deadline has passed.
@(private)
next_slice :: proc(d: Deadline) -> (ms: i32, over: bool) {
	if d.ms < 0 do return SLICE_MS, false
	left := d.ms - i64(time.tick_since(d.start) / time.Millisecond)
	return i32(clamp(left, 0, SLICE_MS)), left <= 0
}

@(private)
wait :: proc(e: ^Entry, what: Interest, d: Deadline) -> Wait {
	for {
		if sync.atomic_load(&e.closed) do return .Closed
		ms, over := next_slice(d)
		if poll_socket(e.sock, what, ms) do return .Closed if sync.atomic_load(&e.closed) else .Ready
		if over do return .Timed_Out
	}
}

// --- errors ---------------------------------------------------------------------

@(private)
closed :: proc(vm: ^loki.VM) -> loki.Value {
	return loki.vm_fail(vm, .Closed, "the connection is closed")
}

// Why wait() didn't end with .Ready.
@(private)
not_ready :: proc(vm: ^loki.VM, w: Wait) -> loki.Value {
	if w == .Timed_Out do return loki.vm_fail(vm, .Timeout, "timed out")
	return closed(vm)
}

// The script's Error for a failed call, unless it only failed because the
// socket was closed meanwhile on this side.
@(private)
fail :: proc(vm: ^loki.VM, e: ^Entry, err: net.Network_Error) -> loki.Value {
	if sync.atomic_load(&e.closed) do return closed(vm)
	kind, text := describe(err)
	return loki.vm_fail(vm, kind, "%s", text)
}

@(private)
describe :: proc(err: net.Network_Error) -> (loki.Error_Kind, string) {
	#partial switch x in err {
	case net.TCP_Recv_Error:
		#partial switch x {
		case .Connection_Closed, .Not_Connected: return .Closed, "connection lost"
		case .Timeout:                           return .Timeout, "timed out"
		case .Network_Unreachable:               return .Unreachable, "no network"
		}
	case net.TCP_Send_Error:
		#partial switch x {
		case .Connection_Closed, .Not_Connected: return .Closed, "connection lost"
		case .Timeout:                           return .Timeout, "timed out"
		case .Network_Unreachable:               return .Unreachable, "no network"
		case .Host_Unreachable:                  return .Unreachable, "can't reach the other side"
		}
	case net.Bind_Error:
		#partial switch x {
		case .Address_In_Use:                       return .Exists, "the port is in use"
		case .Insufficient_Permissions_For_Address: return .Denied, "not allowed to use this port"
		case .Invalid_Argument:                     return .Invalid, "can't use this address and port"
		}
	case net.Listen_Error:
		if x == .Address_In_Use do return .Exists, "the port is in use"
	}
	return .Failed, fmt.tprintf("network error: %v", err)
}

@(private)
new_connection :: proc(vm: ^loki.VM, sock: net.TCP_Socket, peer: net.Endpoint, conn: ^Tls_Conn = nil) -> loki.Value {
	_ = net.set_option(sock, .TCP_Nodelay, true) // small messages go out at once
	if conn == nil {
		if err := net.set_blocking(sock, false); err != nil {
			net.close(sock)
			kind, text := describe(err)
			return loki.vm_fail(vm, kind, "%s", text)
		}
	}
	h := add(vm, sock, conn)
	if h == 0 do return closed(vm)
	v := loki.vm_new_struct(vm, "net.Connection")
	loki.struct_set(v, "handle", loki.int_value(h))
	loki.struct_set(v, "is_tls", loki.bool_value(conn != nil))
	set_endpoint(vm, v, peer)
	return v
}

@(private)
set_endpoint :: proc(vm: ^loki.VM, v: loki.Value, ep: net.Endpoint) {
	loki.struct_set(v, "address", loki.vm_string(vm, net.address_to_string(ep.address, context.temp_allocator)))
	loki.struct_set(v, "port", loki.int_value(i64(ep.port)))
}

// --- connecting -----------------------------------------------------------------

// How an attempt to connect stands.
@(private)
Connect_State :: enum { Connected, Pending, Refused, Unreachable, Timed_Out, Closed, Failed }

@(private)
connect_common :: proc(vm: ^loki.VM, host: string, port: i64, use_tls: bool, insecure: bool) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	d := deadline(CONNECT_MS)
	sock, ep, fail := open_socket(vm, host, port, d)
	if fail.kind != .Nil do return fail
	if !use_tls do return new_connection(vm, sock, ep)
	conn, w, terr := tls_connect(sock, host, insecure, d)
	if w == .Timed_Out do return loki.vm_fail(vm, .Timeout, "%s:%d: timed out in the TLS handshake", host, port)
	if w == .Closed do return closed(vm)
	if conn == nil do return loki.vm_fail(vm, .Failed, "%s:%d: TLS handshake failed (%v)", host, port, terr)
	return new_connection(vm, sock, ep, conn)
}

// fail: the script's Error, or {} and an open socket.
@(private)
open_socket :: proc(vm: ^loki.VM, host: string, port: i64, d: Deadline) -> (sock: net.TCP_Socket, ep: net.Endpoint, fail: loki.Value) {
	if host == "" do return {}, {}, loki.vm_fail(vm, .Invalid, "no host given")
	if port < 1 || port > 65535 do return {}, {}, loki.vm_fail(vm, .Invalid, "port %d is not 1 to 65535", port)

	not_allowed :: proc(vm: ^loki.VM, host: string, port: i64) -> loki.Value {
		return loki.vm_fail(vm, .Denied, "%s:%d: this script may not connect to it", host, port)
	}
	ask := loki.Request{op = .Net_Connect, what = host, port = int(port)}
	if !loki.vm_allows(vm, ask) do return {}, {}, not_allowed(vm, host, port)

	// Up to one address of each family: a server may listen on either.
	addrs: [2]net.Address
	if host == "localhost" {
		addrs = {net.IP4_Loopback, net.IP6_Loopback}
	} else if ip := net.parse_address(host); ip != nil {
		addrs[0] = ip
	} else {
		ep4, ep6, err := net.resolve(host)
		if err != nil do return {}, {}, loki.vm_fail(vm, .NotFound, "%s: unknown host", host)
		addrs = {ep4.address, ep6.address}
	}

	state := Connect_State.Failed
	allowed := false
	for addr in addrs {
		if addr == nil do continue
		// The address itself: the name may stand for something else by now
		ask.address = net.address_to_string(addr, context.temp_allocator)
		if !loki.vm_allows(vm, ask) do continue
		allowed = true
		ep = net.Endpoint{addr, int(port)}
		s: Connect_State
		sock, s = dial(ep, d)
		if s == .Connected do return sock, ep, {}
		// The first address tells best what is wrong.
		if state == .Failed do state = s
		if s == .Timed_Out || s == .Closed do break
	}
	if !allowed do return {}, {}, not_allowed(vm, host, port)
	#partial switch state {
	case .Refused:     return {}, {}, loki.vm_fail(vm, .Unreachable, "%s:%d: connection refused", host, port)
	case .Unreachable: return {}, {}, loki.vm_fail(vm, .Unreachable, "%s:%d: can't reach the host", host, port)
	case .Timed_Out:   return {}, {}, loki.vm_fail(vm, .Timeout, "%s:%d: timed out", host, port)
	case .Closed:      return {}, {}, closed(vm)
	}
	return {}, {}, loki.vm_fail(vm, .Failed, "%s:%d: can't connect", host, port)
}

@(private)
connect :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	return connect_common(vm, loki.as_string(a[0]), loki.as_int(a[1]), false, false)
}

@(private)
connect_tls :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	return connect_common(vm, loki.as_string(a[0]), loki.as_int(a[1]), true, loki.as_bool(a[2]))
}

@(private)
dial :: proc(ep: net.Endpoint, d: Deadline) -> (sock: net.TCP_Socket, state: Connect_State) {
	any_sock, err := net.create_socket(net.family_from_endpoint(ep), .TCP)
	if err != nil do return {}, .Failed
	sock = any_sock.(net.TCP_Socket)
	defer if state != .Connected do net.close(sock)
	if net.set_blocking(sock, false) != nil do return sock, .Failed

	state = connect_start(sock, ep)
	for state == .Pending {
		if sync.atomic_load(&table.stopping) do return sock, .Closed
		ms, over := next_slice(d)
		if poll_socket(sock, .Write, ms) do return sock, connect_result(sock)
		// Windows before 10 (2004) doesn't report a failed connect through poll.
		if s := connect_result(sock); s != .Connected do return sock, s
		if over do return sock, .Timed_Out
	}
	return sock, state
}

// --- Connection -----------------------------------------------------------------

@(private)
timeout_of :: proc(self: loki.Value) -> i64 {
	t, _ := loki.struct_field(self, "timeout")
	ms := loki.as_int(t)
	return ms if ms > 0 else -1
}

@(private)
conn_read :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	self, count := a[0], loki.as_int(a[1])
	if count < 0 do return loki.vm_fail(vm, .Invalid, "count is negative")
	e := acquire(vm, self)
	if e == nil do return closed(vm)
	defer release(e)
	if count == 0 do return loki.vm_binary(vm, nil)
	buf := make([]u8, min(count, CHUNK))
	defer delete(buf)
	d := deadline(timeout_of(self))
	if e.tls != nil {
		n, w, terr := tls_read(e, buf, d)
		if w != .Ready do return not_ready(vm, w)
		if terr == nil || terr == tls.Protocol_Error.Close_Notify do return loki.vm_binary(vm, buf[:n])
		return loki.vm_fail(vm, .Failed, "TLS read error: %v", terr)
	}
	for {
		if sync.atomic_load(&e.closed) do return closed(vm)
		n, err := net.recv_tcp(e.sock, buf)
		if err == nil {
			// 0 bytes is the end: the other side's, or our own close() cutting in
			if n == 0 && sync.atomic_load(&e.closed) do return closed(vm)
			return loki.vm_binary(vm, buf[:n])
		}
		if err == .Interrupted do continue
		if err != .Would_Block do return fail(vm, e, err)
		if w := wait(e, .Read, d); w != .Ready do return not_ready(vm, w)
	}
}

@(private)
conn_write :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	self, data := a[0], loki.as_bytes(a[1])
	e := acquire(vm, self)
	if e == nil do return closed(vm)
	defer release(e)
	limit := timeout_of(self)
	if e.tls != nil {
		for len(data) > 0 {
			n, w, terr := tls_write(e, data, deadline(limit))
			if w != .Ready do return not_ready(vm, w)
			if terr != nil do return loki.vm_fail(vm, .Failed, "TLS write error: %v", terr)
			data = data[n:]
		}
		return {}
	}
	d := deadline(limit)
	for len(data) > 0 {
		if sync.atomic_load(&e.closed) do return closed(vm)
		n, err := net.send_tcp(e.sock, data[:min(len(data), CHUNK)])
		data = data[n:]
		if n > 0 do d = deadline(limit) // the timeout is for no progress at all
		if err == nil || err == .Interrupted do continue
		if err != .Would_Block do return fail(vm, e, err)
		if w := wait(e, .Write, d); w != .Ready do return not_ready(vm, w)
	}
	return {}
}

@(private)
conn_finish :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	e := acquire(vm, a[0])
	if e == nil do return closed(vm)
	defer release(e)
	if err := net.shutdown(e.sock, .Send); err != nil do return loki.vm_fail(vm, .Closed, "connection lost")
	return {}
}

// --- Connection and Listener ------------------------------------------------------

@(private)
handle_ready :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	e := acquire(vm, a[0])
	if e == nil do return loki.bool_value(true) // the next call fails at once
	defer release(e)
	d := deadline(a[1].i)
	w := tls_ready(e, d) if e.tls != nil else wait(e, .Read, d)
	return loki.bool_value(w != .Timed_Out)
}

// Closing twice is fine.
@(private)
close_handle :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	h, _ := loki.struct_field(a[0], "handle")
	sync.mutex_lock(&table.mutex)
	e, ok := table.entries[loki.as_int(h)]
	ok = ok && loki.vm_may_use(vm, e.owner)
	unused := false
	if ok {
		delete_key(&table.entries, loki.as_int(h))
		unused = retire(e)
	}
	sync.mutex_unlock(&table.mutex)
	if unused do destroy(e)
	return {}
}

// --- Listener ---------------------------------------------------------------------

@(private)
listen :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	host, port := loki.as_string(a[0]), loki.as_int(a[1])

	addr: net.Address
	switch host {
	case "":          addr = net.IP4_Any
	case "localhost": addr = net.IP4_Loopback
	case:             addr = net.parse_address(host)
	}
	if addr == nil do return loki.vm_fail(vm, .Invalid, "\"%s\" is not an address", host)
	if port < 0 || port > 65535 do return loki.vm_fail(vm, .Invalid, "port %d is not 0 to 65535", port)

	if !loki.vm_allows(vm, {op = .Net_Listen, what = host, address = net.address_to_string(addr, context.temp_allocator), port = int(port)}) {
		return loki.vm_fail(vm, .Denied, "port %d: this script may not listen on it", port)
	}
	sock, err := net.listen_tcp({addr, int(port)})
	if err != nil {
		kind, text := describe(err)
		return loki.vm_fail(vm, kind, "port %d: %s", port, text)
	}
	if berr := net.set_blocking(sock, false); berr != nil {
		net.close(sock)
		kind, text := describe(berr)
		return loki.vm_fail(vm, kind, "port %d: %s", port, text)
	}
	ep, ierr := net.bound_endpoint(sock)
	if ierr != nil do ep = {addr, int(port)}
	h := add(vm, sock)
	if h == 0 do return closed(vm)
	v := loki.vm_new_struct(vm, "net.Listener")
	loki.struct_set(v, "handle", loki.int_value(h))
	set_endpoint(vm, v, ep)
	return v
}

@(private)
listener_accept :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	e := acquire(vm, a[0])
	if e == nil do return loki.vm_fail(vm, .Closed, "the listener is closed")
	defer release(e)
	for {
		if wait(e, .Read, deadline(-1)) == .Closed do return loki.vm_fail(vm, .Closed, "the listener is closed")
		sock, peer, err := net.accept_tcp(e.sock)
		if err == nil do return new_connection(vm, sock, peer)
		// Aborted: that client gave up while it was queued.
		if err == .Would_Block || err == .Interrupted || err == .Aborted do continue
		return fail(vm, e, err)
	}
}
