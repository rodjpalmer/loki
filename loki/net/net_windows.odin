#+build windows
package loki_net

import "core:net"
import win "core:sys/windows"

// What core:net doesn't have: waiting for a socket with a time limit, and
// connecting without blocking.

@(private)
Interest :: enum { Read, Write }

// True once the call would not block, because it would work or because it would
// fail. False after ms.
@(private)
poll_socket :: proc(sock: net.TCP_Socket, what: Interest, ms: i32) -> bool {
	p := win.WSA_POLLFD{
		fd     = win.SOCKET(sock),
		events = i16(win.POLLIN) if what == .Read else i16(win.POLLOUT),
	}
	return win.WSAPoll(&p, 1, ms) != 0
}

@(private)
connect_start :: proc(sock: net.TCP_Socket, ep: net.Endpoint) -> Connect_State {
	addr: win.SOCKADDR_STORAGE_LH
	size: i32
	switch a in ep.address {
	case net.IP4_Address:
		(^win.sockaddr_in)(&addr)^ = {
			sin_family = u16(win.AF_INET),
			sin_port   = u16be(ep.port),
			sin_addr   = transmute(win.in_addr)a,
		}
		size = size_of(win.sockaddr_in)
	case net.IP6_Address:
		(^win.sockaddr_in6)(&addr)^ = {
			sin6_family = u16(win.AF_INET6),
			sin6_port   = u16be(ep.port),
			sin6_addr   = transmute(win.in6_addr)a,
		}
		size = size_of(win.sockaddr_in6)
	}
	if win.connect(win.SOCKET(sock), &addr, size) == 0 do return .Connected
	return connect_state(i32(win.WSAGetLastError()))
}

// Connected also while the attempt is still going on: poll says when it's over.
@(private)
connect_result :: proc(sock: net.TCP_Socket) -> Connect_State {
	code, size: i32
	size = size_of(code)
	if win.getsockopt(win.SOCKET(sock), win.SOL_SOCKET, win.SO_ERROR, ([^]u8)(&code), &size) != 0 do return .Failed
	return connect_state(code)
}

@(private)
connect_state :: proc(code: i32) -> Connect_State {
	switch code {
	case 0:                                          return .Connected
	case win.WSAEWOULDBLOCK:                         return .Pending
	case win.WSAECONNREFUSED:                        return .Refused
	case win.WSAENETUNREACH, win.WSAEHOSTUNREACH:    return .Unreachable
	case win.WSAETIMEDOUT:                           return .Timed_Out
	}
	return .Failed
}
