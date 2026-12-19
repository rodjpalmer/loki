#+build !windows
package loki_term

import "core:os"
import "core:sys/posix"

@(private)
os_init_term :: proc() {
	// POSIX terminals process ANSI escape sequences natively.
}

@(private)
os_is_tty :: proc() -> bool {
	return bool(posix.isatty(posix.STDOUT_FILENO))
}

@(private)
os_term_size :: proc() -> (w: int, h: int) {
	// Fallback 80x24; respects COLUMNS / LINES env vars when set.
	w, h = 80, 24
	if cs, ok := os.lookup_env("COLUMNS", context.temp_allocator); ok {
		if v := parse_pos_int(cs); v > 0 do w = v
	}
	if ls, ok := os.lookup_env("LINES", context.temp_allocator); ok {
		if v := parse_pos_int(ls); v > 0 do h = v
	}
	return w, h
}

@(private)
os_key_available :: proc() -> bool {
	pfd := posix.pollfd{fd = posix.STDIN_FILENO, events = {.IN}}
	return posix.poll(&pfd, 1, 0) > 0
}

@(private)
os_read_key :: proc() -> (name: string, text: string, ctrl: bool, alt: bool) {
	old_t: posix.termios
	has_tty := posix.tcgetattr(posix.STDIN_FILENO, &old_t) == .OK
	if has_tty {
		raw := old_t
		raw.c_lflag -= {.ICANON, .ECHO, .ISIG}
		_ = posix.tcsetattr(posix.STDIN_FILENO, .TCSANOW, &raw)
	}
	defer if has_tty {
		_ = posix.tcsetattr(posix.STDIN_FILENO, .TCSANOW, &old_t)
	}

	buf: [8]u8
	n, err := os.read(os.stdin, buf[:1])
	if err != nil || n == 0 do return "EOF", "", false, false

	if buf[0] == 0x1b {
		// Check if an ANSI CSI sequence follows (e.g. ESC [ A = Up)
		if os_key_available() {
			n2, _ := os.read(os.stdin, buf[1:3])
			if n2 >= 2 && buf[1] == '[' {
				switch buf[2] {
				case 'A': return "Up", "", false, false
				case 'B': return "Down", "", false, false
				case 'C': return "Right", "", false, false
				case 'D': return "Left", "", false, false
				case 'H': return "Home", "", false, false
				case 'F': return "End", "", false, false
				}
			}
		}
		return "Escape", "", false, false
	}
	return decode_simple_byte(buf[0])
}

@(private)
parse_pos_int :: proc(s: string) -> int {
	v := 0
	for b in transmute([]u8)s {
		if b < '0' || b > '9' do return 0
		v = v * 10 + int(b - '0')
	}
	return v
}
