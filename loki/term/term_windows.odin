#+build windows
package loki_term

import "core:os"
import "core:sys/windows"
import "core:unicode/utf8"

@(private)
os_init_term :: proc() {
	// Enable ANSI VT100 escape sequences on stdout & stderr, and UTF-8 output.
	_ = windows.SetConsoleOutputCP(.UTF8)
	for std_id in ([2]windows.DWORD{windows.STD_OUTPUT_HANDLE, windows.STD_ERROR_HANDLE}) {
		h := windows.GetStdHandle(std_id)
		if h == nil || h == windows.INVALID_HANDLE_VALUE do continue
		mode: windows.DWORD
		if windows.GetConsoleMode(h, &mode) {
			_ = windows.SetConsoleMode(h, mode | windows.ENABLE_VIRTUAL_TERMINAL_PROCESSING)
		}
	}
}

@(private)
os_is_tty :: proc() -> bool {
	h := windows.GetStdHandle(windows.STD_OUTPUT_HANDLE)
	if h == nil || h == windows.INVALID_HANDLE_VALUE do return false
	mode: windows.DWORD
	return bool(windows.GetConsoleMode(h, &mode))
}

@(private)
os_term_size :: proc() -> (w: int, h: int) {
	handle := windows.GetStdHandle(windows.STD_OUTPUT_HANDLE)
	if handle != nil && handle != windows.INVALID_HANDLE_VALUE {
		info: windows.CONSOLE_SCREEN_BUFFER_INFO
		if windows.GetConsoleScreenBufferInfo(handle, &info) {
			cols := int(info.srWindow.Right - info.srWindow.Left + 1)
			rows := int(info.srWindow.Bottom - info.srWindow.Top + 1)
			if cols > 0 && rows > 0 do return cols, rows
		}
	}
	return 80, 24
}

@(private)
os_key_available :: proc() -> bool {
	h := windows.GetStdHandle(windows.STD_INPUT_HANDLE)
	if h == nil || h == windows.INVALID_HANDLE_VALUE do return false
	n: windows.DWORD
	if !windows.GetNumberOfConsoleInputEvents(h, &n) || n == 0 do return false
	return true
}

@(private)
os_read_key :: proc() -> (name: string, text: string, ctrl: bool, alt: bool) {
	h := windows.GetStdHandle(windows.STD_INPUT_HANDLE)
	if h == nil || h == windows.INVALID_HANDLE_VALUE do return "EOF", "", false, false

	// If stdin is redirected (not a console), read one byte from os.stdin.
	orig_mode: windows.DWORD
	if !windows.GetConsoleMode(h, &orig_mode) {
		buf: [1]u8
		n, err := os.read(os.stdin, buf[:])
		if err != nil || n == 0 do return "EOF", "", false, false
		return decode_simple_byte(buf[0])
	}

	// Raw-ish input mode: disable line input & echo while reading one key event.
	_ = windows.SetConsoleMode(h, orig_mode &~ (windows.ENABLE_LINE_INPUT | windows.ENABLE_ECHO_INPUT | windows.ENABLE_PROCESSED_INPUT))
	defer _ = windows.SetConsoleMode(h, orig_mode)

	for {
		rec: windows.INPUT_RECORD
		read_n: windows.DWORD
		if !windows.ReadConsoleInputW(h, &rec, 1, &read_n) || read_n == 0 {
			return "EOF", "", false, false
		}
		if rec.EventType != .KEY_EVENT do continue
		ke := rec.Event.KeyEvent
		if !ke.bKeyDown do continue

		cstate := ke.dwControlKeyState
		is_ctrl := .LEFT_CTRL_PRESSED in cstate || .RIGHT_CTRL_PRESSED in cstate
		is_alt  := .LEFT_ALT_PRESSED in cstate || .RIGHT_ALT_PRESSED in cstate

		switch ke.wVirtualKeyCode {
		case 0x26: return "Up", "", is_ctrl, is_alt
		case 0x28: return "Down", "", is_ctrl, is_alt
		case 0x25: return "Left", "", is_ctrl, is_alt
		case 0x27: return "Right", "", is_ctrl, is_alt
		case 0x0D: return "Enter", "\n", is_ctrl, is_alt
		case 0x1B: return "Escape", "", is_ctrl, is_alt
		case 0x08: return "Backspace", "", is_ctrl, is_alt
		case 0x09: return "Tab", "\t", is_ctrl, is_alt
		case 0x2E: return "Delete", "", is_ctrl, is_alt
		case 0x24: return "Home", "", is_ctrl, is_alt
		case 0x23: return "End", "", is_ctrl, is_alt
		case 0x21: return "PageUp", "", is_ctrl, is_alt
		case 0x22: return "PageDown", "", is_ctrl, is_alt
		case 0x20: return "Space", " ", is_ctrl, is_alt
		}

		ch := ke.uChar.UnicodeChar
		if ch == 0 do continue // pure modifier keypress (Shift/Ctrl/Alt)
		if ch == 3 || (is_ctrl && (ke.wVirtualKeyCode == 'C')) {
			return "Ctrl+C", "", true, is_alt
		}
		if ch == 4 {
			return "EOF", "", true, is_alt
		}
		r := rune(ch)
		b, w := utf8.encode_rune(r)
		s := make([]u8, w, context.temp_allocator)
		copy(s, b[:w])
		return "Char", string(s), is_ctrl, is_alt
	}
}
