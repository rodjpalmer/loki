#+build windows
package loki_term

import "core:os"
import "core:sys/windows"
import "core:time"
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

@(private) FILE_TYPE_PIPE :: 3

// Is there a key within so many milliseconds? Then os_read_key doesn't wait.
@(private)
os_wait_key :: proc(ms: int) -> bool {
	h := windows.GetStdHandle(windows.STD_INPUT_HANDLE)
	if h == nil || h == windows.INVALID_HANDLE_VALUE {
		windows.Sleep(windows.DWORD(ms))
		return false
	}
	start := time.tick_now()
	left :: proc(start: time.Tick, ms: int) -> int { return ms - int(time.duration_milliseconds(time.tick_since(start))) }
	mode: windows.DWORD
	if !windows.GetConsoleMode(h, &mode) {
		if windows.GetFileType(h) != FILE_TYPE_PIPE do return true // a file: a key, or its end
		for {
			n: windows.DWORD
			if !windows.PeekNamedPipe(h, nil, 0, nil, &n, nil) || n > 0 do return true
			if left(start, ms) <= 0 do return false
			windows.Sleep(1)
		}
	}
	for {
		// Everything that isn't a key going down is thrown away: os_read_key would wait for the next
		for {
			rec: windows.INPUT_RECORD
			n: windows.DWORD
			if !windows.PeekConsoleInputW(h, &rec, 1, &n) || n == 0 do break
			if rec.EventType == .KEY_EVENT && is_key(rec.Event.KeyEvent) do return true
			_ = windows.ReadConsoleInputW(h, &rec, 1, &n)
		}
		wait := left(start, ms)
		if wait <= 0 do return false
		_ = windows.WaitForSingleObject(h, windows.DWORD(wait))
	}
}

// Does os_read_key have a name or a letter for it? Shift by itself has neither.
@(private)
is_key :: proc(ke: windows.KEY_EVENT_RECORD) -> bool {
	if !ke.bKeyDown do return false
	switch ke.wVirtualKeyCode {
	case 0x26, 0x28, 0x25, 0x27, 0x0D, 0x1B, 0x08, 0x09, 0x2E, 0x24, 0x23, 0x21, 0x22, 0x20: return true
	}
	return ke.uChar.UnicodeChar != 0
}

@(private) mode_before: windows.DWORD
@(private) mode_changed: bool

// Keys one by one and not shown, until it is off again
@(private)
os_raw_keys :: proc(on: bool) {
	h := windows.GetStdHandle(windows.STD_INPUT_HANDLE)
	if on {
		mode_changed = bool(windows.GetConsoleMode(h, &mode_before))
		if mode_changed do _ = windows.SetConsoleMode(h, mode_before &~ (windows.ENABLE_LINE_INPUT | windows.ENABLE_ECHO_INPUT | windows.ENABLE_PROCESSED_INPUT))
	} else if mode_changed {
		_ = windows.SetConsoleMode(h, mode_before)
		mode_changed = false
	}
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
