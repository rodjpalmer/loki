#+build linux, darwin, freebsd, openbsd, netbsd
package loki_net

import "core:net"
import "core:sys/posix"

// What core:net doesn't have: waiting for a socket with a time limit, and
// connecting without blocking.

@(private)
Interest :: enum { Read, Write }

// True once the call would not block, because it would work or because it would
// fail. False after ms.
@(private)
poll_socket :: proc(sock: net.TCP_Socket, what: Interest, ms: i32) -> bool {
	p := posix.pollfd{fd = posix.FD(sock)}
	p.events = {.IN} if what == .Read else {.OUT}
	n := posix.poll(&p, 1, ms)
	if n < 0 do return posix.errno() != .EINTR // a signal: not ready, ask again
	return n > 0
}

@(private)
connect_start :: proc(sock: net.TCP_Socket, ep: net.Endpoint) -> Connect_State {
	addr: posix.sockaddr_storage
	size: posix.socklen_t
	switch a in ep.address {
	case net.IP4_Address:
		in4 := (^posix.sockaddr_in)(&addr)
		in4.sin_family = .INET
		in4.sin_port = u16be(ep.port)
		in4.sin_addr = transmute(posix.in_addr)a
		size = size_of(posix.sockaddr_in)
		when ODIN_OS != .Linux do in4.sin_len = size_of(posix.sockaddr_in)
	case net.IP6_Address:
		in6 := (^posix.sockaddr_in6)(&addr)
		in6.sin6_family = .INET6
		in6.sin6_port = u16be(ep.port)
		in6.sin6_addr = transmute(posix.in6_addr)a
		size = size_of(posix.sockaddr_in6)
		when ODIN_OS != .Linux do in6.sin6_len = size_of(posix.sockaddr_in6)
	}
	if posix.connect(posix.FD(sock), (^posix.sockaddr)(&addr), size) == .OK do return .Connected
	return connect_state(posix.errno())
}

// Connected also while the attempt is still going on: poll says when it's over.
@(private)
connect_result :: proc(sock: net.TCP_Socket) -> Connect_State {
	code: i32
	size := posix.socklen_t(size_of(code))
	if posix.getsockopt(posix.FD(sock), posix.SOL_SOCKET, .ERROR, &code, &size) != .OK do return .Failed
	return connect_state(posix.Errno(code))
}

@(private)
connect_state :: proc(code: posix.Errno) -> Connect_State {
	#partial switch code {
	case .NONE:                       return .Connected
	case .EINPROGRESS, .EINTR:        return .Pending // after a signal it goes on by itself
	case .ECONNREFUSED:               return .Refused
	case .ENETUNREACH, .EHOSTUNREACH: return .Unreachable
	case .ETIMEDOUT:                  return .Timed_Out
	}
	return .Failed
}
