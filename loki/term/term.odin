// loki:term — ANSI colors, styling, terminal detection/size/cursor control,
// raw keyboard input, and Text UI components (boxes, tables, rules, progress
// bars, spinners, confirm, interactive arrow-key select menu).
// Zero extra DLLs; thread-safe.
package loki_term

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:unicode/utf8"
import loki ".."

MODULE :: `
// loki:term — ANSI colors, terminal control, and Text UI widgets.
//
//     import "loki:term";
//     print(term.bold(term.green("READY")) + " " + term.rgb("truecolor", 255, 180, 60));
//     print(term.box("All systems nominal", "Status", .Rounded, .Cyan));
//     print(term.table(["Name", "HP"], [["Aria", "95"], ["Orc", "40"]]));

enum Color {
    Default,
    Black, Red, Green, Yellow, Blue, Magenta, Cyan, White,
    BrightBlack, BrightRed, BrightGreen, BrightYellow, BrightBlue, BrightMagenta, BrightCyan, BrightWhite
}

enum BoxStyle { Single, Double, Rounded, Heavy, Ascii }

struct Style {
    Color fg;
    Color bg;
    int fg_r; int fg_g; int fg_b; bool has_fg_rgb;
    int bg_r; int bg_g; int bg_b; bool has_bg_rgb;
    bool bold;
    bool dim;
    bool italic;
    bool underline;
    bool strike;
    bool reverse;
}

struct Key {
    string name;     // "Up", "Down", "Left", "Right", "Enter", "Escape", "Backspace", "Tab", "Space", "Char", "Ctrl+C", "EOF", ...
    string text;     // character text for "Char" / "Space" / "Enter"
    bool ctrl;
    bool alt;
}

// Terminal capabilities & screen control
extern bool   is_tty();
extern bool   colors_enabled();
extern void   set_color_enabled(bool on);
extern int    width();
extern int    height();
extern void   write(string text);
extern void   writeln(string text = "");
extern void   clear();
extern void   clear_line();
extern void   move(int row, int col);
extern void   hide_cursor();
extern void   show_cursor();
extern void   alt_screen(bool enter);
extern void   bell();

// The whole screen for a program that redraws it: a screen of its own, without a
// cursor, and keys that aren't shown or waited for. Off again when the program
// ends, however it ends.
extern void   full_screen(bool on);

// Keyboard & line input
extern Key     read_key();
extern bool    key_available();
// The next key, waiting for it no longer than this. Its name is "" if there was none
extern Key     wait_key(int ms);
extern string! read_line(string prompt = "");

// ANSI styling & measurement
extern string styled(string text, Style s);
extern string fg(string text, Color c);
extern string bg(string text, Color c);
extern string rgb(string text, int r, int g, int b);
extern string bg_rgb(string text, int r, int g, int b);
extern string color256(string text, int code);
extern string bg256(string text, int code);
extern string strip_ansi(string text);

int visible_width(string text) {
    return text_width(strip_ansi(text));
}

Style style(Color fg_c = .Default, Color bg_c = .Default, bool is_bold = false, bool is_dim = false, bool is_italic = false, bool is_underline = false) {
    return Style{
        .fg = fg_c, .bg = bg_c,
        .bold = is_bold, .dim = is_dim, .italic = is_italic, .underline = is_underline
    };
}

// Color & modifier shorthands
string red(string s)       { return fg(s, .Red); }
string green(string s)     { return fg(s, .Green); }
string yellow(string s)    { return fg(s, .Yellow); }
string blue(string s)      { return fg(s, .Blue); }
string magenta(string s)   { return fg(s, .Magenta); }
string cyan(string s)      { return fg(s, .Cyan); }
string white(string s)     { return fg(s, .White); }
string gray(string s)      { return fg(s, .BrightBlack); }
string bold(string s)      { return styled(s, Style{ .bold = true }); }
string dim(string s)       { return styled(s, Style{ .dim = true }); }
string italic(string s)    { return styled(s, Style{ .italic = true }); }
string underline(string s) { return styled(s, Style{ .underline = true }); }
string strike(string s)    { return styled(s, Style{ .strike = true }); }
string reverse(string s)   { return styled(s, Style{ .reverse = true }); }

// --- Text UI components ------------------------------------------------------

string __repeat(string s, int n) {
    string out = "";
    for (int i : 0..n) out += s;
    return out;
}

string[] __split_lines(string s) {
    string[] out;
    int start = 0;
    for (int i : 0..s.len) {
        if (s[i] == 10) {
            int end = i;
            if (end > start && s[end - 1] == 13) end--;
            out.push(s[start:end]);
            start = i + 1;
        }
    }
    int end = s.len;
    if (end > start && s[end - 1] == 13) end--;
    out.push(s[start:end]);
    return out;
}

string __pad_right(string s, int target_w) {
    int w = visible_width(s);
    if (w >= target_w) return s;
    return s + __repeat(" ", target_w - w);
}

// Returns [tl, tr, bl, br, h, v, t_down, t_up, t_right, t_left, cross]
string[] __box_chars(BoxStyle st) {
    switch! (st) {
        case .Single:  return ["┌", "┐", "└", "┘", "─", "│", "┬", "┴", "├", "┤", "┼"];
        case .Double:  return ["╔", "╗", "╚", "╝", "═", "║", "╦", "╩", "╠", "╣", "╬"];
        case .Rounded: return ["╭", "╮", "╰", "╯", "─", "│", "┬", "┴", "├", "┤", "┼"];
        case .Heavy:   return ["┏", "┓", "┗", "┛", "━", "┃", "┳", "┻", "┣", "┫", "╋"];
        case .Ascii:   return ["+", "+", "+", "+", "-", "|", "+", "+", "+", "+", "+"];
    }
}

string __bcol(string s, Color c) {
    if (c == .Default) return s;
    return fg(s, c);
}

// Bordered box supporting multiline ANSI-styled content and optional title.
string box(string content, string title = "", BoxStyle st = .Rounded, Color border_color = .Default, int pad_x = 1, int min_width = 0) {
    string[] bc = __box_chars(st);
    string[] lines = __split_lines(content);
    int inner = min_width;
    for (string line : lines) {
        int lw = visible_width(line);
        if (lw > inner) inner = lw;
    }
    int title_w = title.len > 0 ? visible_width(title) + 2 : 0;
    int full_inner = inner + pad_x * 2;
    if (title_w + 2 > full_inner) {
        full_inner = title_w + 2;
        inner = full_inner - pad_x * 2;
    }

    string top = "";
    if (title.len > 0) {
        int right_fill = full_inner - title_w - 1;
        top = __bcol(bc[0] + bc[4], border_color) + " " + bold(title) + " " + __bcol(__repeat(bc[4], right_fill) + bc[1], border_color);
    } else {
        top = __bcol(bc[0] + __repeat(bc[4], full_inner) + bc[1], border_color);
    }

    string pad = __repeat(" ", pad_x);
    string out = top + "\n";
    for (string line : lines) {
        out += __bcol(bc[5], border_color) + pad + __pad_right(line, inner) + pad + __bcol(bc[5], border_color) + "\n";
    }
    out += __bcol(bc[2] + __repeat(bc[4], full_inner) + bc[3], border_color);
    return out;
}

// Horizontal divider line with optional centered/left title.
string rule(string title = "", Color color = .BrightBlack, int w = 0) {
    int total = w > 0 ? w : width();
    if (total < 4) total = 40;
    if (title.len == 0) return __bcol(__repeat("─", total), color);
    int tw = visible_width(title) + 2;
    int left = 3;
    int right = total - left - tw;
    if (right < 1) right = 1;
    return __bcol(__repeat("─", left), color) + " " + bold(title) + " " + __bcol(__repeat("─", right), color);
}

// Auto-sized ANSI-aware multi-column table.
string table(string[] headers, string[][] rows, BoxStyle st = .Rounded, Color header_color = .Cyan, Color border_color = .BrightBlack) {
    int cols = headers.len;
    for (string[] row : rows) {
        if (row.len > cols) cols = row.len;
    }
    if (cols == 0) return "";

    int[] widths = make(int[], cols);
    for (int c : 0..headers.len) {
        int w = visible_width(headers[c]);
        if (w > widths[c]) widths[c] = w;
    }
    for (string[] row : rows) {
        for (int c : 0..row.len) {
            int w = visible_width(row[c]);
            if (w > widths[c]) widths[c] = w;
        }
    }

    string[] bc = __box_chars(st);
    string top = bc[0];
    string mid = bc[8];
    string bot = bc[2];
    for (int c : 0..cols) {
        string bar = __repeat(bc[4], widths[c] + 2);
        top += bar + (c + 1 < cols ? bc[6] : bc[1]);
        mid += bar + (c + 1 < cols ? bc[10] : bc[9]);
        bot += bar + (c + 1 < cols ? bc[7] : bc[3]);
    }

    string vbar = __bcol(bc[5], border_color);
    string out = __bcol(top, border_color) + "\n";

    if (headers.len > 0) {
        out += vbar;
        for (int c : 0..cols) {
            string cell = c < headers.len ? headers[c] : "";
            string padded = __pad_right(cell, widths[c]);
            out += " " + (header_color != .Default ? bold(fg(padded, header_color)) : bold(padded)) + " " + vbar;
        }
        out += "\n" + __bcol(mid, border_color) + "\n";
    }

    for (string[] row : rows) {
        out += vbar;
        for (int c : 0..cols) {
            string cell = c < row.len ? row[c] : "";
            out += " " + __pad_right(cell, widths[c]) + " " + vbar;
        }
        out += "\n";
    }
    out += __bcol(bot, border_color);
    return out;
}

// Progress bar: fraction in 0.0..1.0.
string progress_bar(float fraction, int bar_width = 30, string label = "", Color fill_color = .Green) {
    float f = clamp(fraction, 0.0, 1.0);
    int w = bar_width > 2 ? bar_width : 10;
    int filled = int(round(f * float(w)));
    int empty = w - filled;
    int pct = int(round(f * 100.0));
    string bar = "[" + fg(__repeat("█", filled), fill_color) + gray(__repeat("░", empty)) + "]";
    string pct_num = string(pct);
    while (pct_num.len < 3) pct_num = " " + pct_num;
    string pct_s = pct_num + "%";
    if (label.len > 0) return bar + " " + bold(pct_s) + " " + label;
    return bar + " " + bold(pct_s);
}

// Braille spinner frame for indeterminate progress.
string spinner_frame(int tick, string label = "", Color color = .Cyan) {
    string[] frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"];
    int idx = tick % frames.len;
    if (idx < 0) idx += frames.len;
    string f = fg(frames[idx], color);
    if (label.len > 0) return f + " " + label;
    return f;
}

// Interactive [Y/n] or [y/N] confirmation prompt.
bool confirm(string question, bool default_yes = true) {
    string hint = default_yes ? "[Y/n]" : "[y/N]";
    string line = read_line(bold(question) + " " + gray(hint) + " ") catch "";
    string lo = lower(line);
    if (lo.len == 0) return default_yes;
    if (lo == "y" || lo == "yes") return true;
    if (lo == "n" || lo == "no") return false;
    return default_yes;
}

// Interactive arrow-key selection menu; returns chosen index or -1 if cancelled.
int select(string prompt, string[] choices, Color accent = .Cyan) {
    if (choices.len == 0) return -1;
    int cur = 0;
    writeln(bold(prompt) + " " + gray("(↑/↓, Enter, Esc)"));
    hide_cursor();
    defer show_cursor();

    bool first = true;
    while (true) {
        if (!first) {
            // Move cursor up choices.len lines to redraw in place
            write(format("\x1b[{}A", choices.len));
        }
        first = false;
        for (int i : 0..choices.len) {
            clear_line();
            if (i == cur) {
                writeln("  " + bold(fg("▸ " + choices[i], accent)));
            } else {
                writeln("    " + choices[i]);
            }
        }
        Key k = read_key();
        if (k.name == "Up" || (k.name == "Char" && k.text == "k")) {
            cur = (cur - 1 + choices.len) % choices.len;
        } else if (k.name == "Down" || (k.name == "Char" && k.text == "j")) {
            cur = (cur + 1) % choices.len;
        } else if (k.name == "Enter") {
            return cur;
        } else if (k.name == "Escape" || k.name == "Ctrl+C" || k.name == "EOF") {
            return -1;
        }
    }
}
`

// --- Color state & ANSI encoding ---------------------------------------------

@(private) color_mu: sync.Mutex
@(private) color_override_set: bool
@(private) color_override_val: bool

@(private)
should_color :: proc() -> bool {
	sync.mutex_lock(&color_mu)
	defer sync.mutex_unlock(&color_mu)
	if color_override_set do return color_override_val
	if v, ok := os.lookup_env("NO_COLOR", context.temp_allocator); ok && v != "" do return false
	if v, ok := os.lookup_env("FORCE_COLOR", context.temp_allocator); ok && v != "" && v != "0" do return true
	return os_is_tty()
}

@(private)
fg_code :: proc(c: i64) -> int {
	switch c {
	case 1..=8:  return int(30 + (c - 1))
	case 9..=16: return int(90 + (c - 9))
	}
	return 0
}

@(private)
bg_code :: proc(c: i64) -> int {
	switch c {
	case 1..=8:  return int(40 + (c - 1))
	case 9..=16: return int(100 + (c - 9))
	}
	return 0
}

@(private)
wrap_sgr :: proc(vm: ^loki.VM, text: string, code: string) -> loki.Value {
	if !should_color() || len(text) == 0 || len(code) == 0 {
		return loki.vm_string(vm, text)
	}
	return loki.vm_string(vm, fmt.tprintf("\x1b[%sm%s\x1b[0m", code, text))
}

@(private)
strip_ansi_str :: proc(s: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	i := 0
	for i < len(s) {
		if s[i] == 0x1b && i + 1 < len(s) && s[i + 1] == '[' {
			i += 2
			for i < len(s) && !(s[i] >= 0x40 && s[i] <= 0x7e) do i += 1
			if i < len(s) do i += 1
			continue
		}
		strings.write_byte(&b, s[i])
		i += 1
	}
	return strings.to_string(b)
}

@(private)
decode_simple_byte :: proc(b: u8) -> (name: string, text: string, ctrl: bool, alt: bool) {
	switch b {
	case 3:         return "Ctrl+C", "", true, false
	case 4:         return "EOF", "", true, false
	case 8, 127:    return "Backspace", "", false, false
	case 9:         return "Tab", "\t", false, false
	case 10, 13:    return "Enter", "\n", false, false
	case 27:        return "Escape", "", false, false
	case 32:        return "Space", " ", false, false
	}
	buf := make([]u8, 1, context.temp_allocator)
	buf[0] = b
	_ = utf8.RUNE_SELF
	return "Char", string(buf), false, false
}

@(private)
write_stdout :: proc(s: string) {
	if len(s) == 0 do return
	_, _ = os.write(os.stdout, transmute([]u8)s)
}

@(private)
key_value :: proc(vm: ^loki.VM, name, text: string, ctrl, alt: bool) -> loki.Value {
	k := loki.vm_new_struct(vm, "term.Key")
	loki.struct_set(k, "name", loki.vm_string(vm, name))
	loki.struct_set(k, "text", loki.vm_string(vm, text))
	loki.struct_set(k, "ctrl", loki.bool_value(ctrl))
	loki.struct_set(k, "alt", loki.bool_value(alt))
	return k
}

@(private) is_full_screen: bool

@(private)
full_screen :: proc(on: bool) {
	if on == is_full_screen do return
	is_full_screen = on
	os_raw_keys(on)
	if on {
		write_stdout("\x1b[?1049h\x1b[?25l")
		loki.console_restore = proc() { full_screen(false) }
	} else {
		write_stdout("\x1b[0m\x1b[?25h\x1b[?1049l")
		loki.console_restore = nil
	}
}

@(private)
style_field_b :: proc(v: loki.Value, name: string) -> bool {
	f, _ := loki.struct_field(v, name)
	return loki.as_bool(f)
}

@(private)
style_field_i :: proc(v: loki.Value, name: string) -> i64 {
	f, _ := loki.struct_field(v, name)
	return loki.as_int(f)
}

// --- Host helpers (used by loki/repl and CLI tools) --------------------------

init_console :: proc() { os_init_term() }
is_tty :: proc() -> bool { return os_is_tty() }
// Somebody can read what is written, and type an answer
can_ask :: proc() -> bool { return os_is_tty() && os.is_tty(os.stdin) }
colors_active :: proc() -> bool { return should_color() }
read_key_raw :: proc() -> (name: string, text: string, ctrl: bool, alt: bool) { return os_read_key() }

// --- Registration ------------------------------------------------------------

register :: proc(vm: ^loki.VM) {
	os_init_term()
	loki.vm_add_module(vm, "loki:term", MODULE)

	loki.vm_bind(vm, "term.is_tty", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(os_is_tty())
	})
	loki.vm_bind(vm, "term.colors_enabled", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(should_color())
	})
	loki.vm_bind(vm, "term.set_color_enabled", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sync.mutex_lock(&color_mu)
		color_override_set = true
		color_override_val = loki.as_bool(a[0])
		sync.mutex_unlock(&color_mu)
		return {}
	})
	loki.vm_bind(vm, "term.width", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		w, _ := os_term_size()
		return loki.int_value(i64(w))
	})
	loki.vm_bind(vm, "term.height", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		_, h := os_term_size()
		return loki.int_value(i64(h))
	})

	loki.vm_bind(vm, "term.write", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		write_stdout(loki.as_string(a[0]))
		return {}
	})
	loki.vm_bind(vm, "term.writeln", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		write_stdout(loki.as_string(a[0]))
		write_stdout("\n")
		return {}
	})
	loki.vm_bind(vm, "term.clear", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		write_stdout("\x1b[2J\x1b[H")
		return {}
	})
	loki.vm_bind(vm, "term.clear_line", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		write_stdout("\r\x1b[2K")
		return {}
	})
	loki.vm_bind(vm, "term.move", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := max(a[0].i, 1)
		c := max(a[1].i, 1)
		write_stdout(fmt.tprintf("\x1b[%d;%dH", r, c))
		return {}
	})
	loki.vm_bind(vm, "term.hide_cursor", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		write_stdout("\x1b[?25l")
		return {}
	})
	loki.vm_bind(vm, "term.show_cursor", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		write_stdout("\x1b[?25h")
		return {}
	})
	loki.vm_bind(vm, "term.alt_screen", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		write_stdout("\x1b[?1049h" if loki.as_bool(a[0]) else "\x1b[?1049l")
		return {}
	})
	loki.vm_bind(vm, "term.bell", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		write_stdout("\a")
		return {}
	})

	loki.vm_bind(vm, "term.full_screen", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		full_screen(loki.as_bool(a[0]))
		return {}
	}, thread_safe = false)
	loki.vm_bind(vm, "term.read_key", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return key_value(vm, os_read_key())
	})
	loki.vm_bind(vm, "term.wait_key", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !os_wait_key(int(clamp(a[0].i, 0, 1 << 30))) do return key_value(vm, "", "", false, false)
		return key_value(vm, os_read_key())
	})
	loki.vm_bind(vm, "term.key_available", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(os_wait_key(0))
	})
	loki.vm_bind(vm, "term.read_line", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		prompt := loki.as_string(a[0])
		if len(prompt) > 0 do write_stdout(prompt)
		buf: [dynamic]u8
		defer delete(buf)
		b: [1]u8
		for {
			n, err := os.read(os.stdin, b[:])
			if n == 0 || err != nil {
				if len(buf) == 0 do return loki.vm_fail(vm, .End, "end of input")
				break
			}
			if b[0] == '\n' do break
			if b[0] != '\r' do append(&buf, b[0])
		}
		return loki.vm_string(vm, string(buf[:]))
	})

	loki.vm_bind(vm, "term.fg", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		c := fg_code(a[1].i)
		if c == 0 do return loki.vm_string(vm, loki.as_string(a[0]))
		return wrap_sgr(vm, loki.as_string(a[0]), fmt.tprintf("%d", c))
	})
	loki.vm_bind(vm, "term.bg", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		c := bg_code(a[1].i)
		if c == 0 do return loki.vm_string(vm, loki.as_string(a[0]))
		return wrap_sgr(vm, loki.as_string(a[0]), fmt.tprintf("%d", c))
	})
	loki.vm_bind(vm, "term.rgb", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r, g, b := clamp(a[1].i, 0, 255), clamp(a[2].i, 0, 255), clamp(a[3].i, 0, 255)
		return wrap_sgr(vm, loki.as_string(a[0]), fmt.tprintf("38;2;%d;%d;%d", r, g, b))
	})
	loki.vm_bind(vm, "term.bg_rgb", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r, g, b := clamp(a[1].i, 0, 255), clamp(a[2].i, 0, 255), clamp(a[3].i, 0, 255)
		return wrap_sgr(vm, loki.as_string(a[0]), fmt.tprintf("48;2;%d;%d;%d", r, g, b))
	})
	loki.vm_bind(vm, "term.color256", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		code := clamp(a[1].i, 0, 255)
		return wrap_sgr(vm, loki.as_string(a[0]), fmt.tprintf("38;5;%d", code))
	})
	loki.vm_bind(vm, "term.bg256", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		code := clamp(a[1].i, 0, 255)
		return wrap_sgr(vm, loki.as_string(a[0]), fmt.tprintf("48;5;%d", code))
	})
	loki.vm_bind(vm, "term.styled", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		text := loki.as_string(a[0])
		if !should_color() || len(text) == 0 || (a[1].kind != .Struct && a[1].kind != .Pod && a[1].kind != .Packed) {
			return loki.vm_string(vm, text)
		}
		st := a[1]
		parts := make([dynamic]string, 0, 8, context.temp_allocator)
		if style_field_b(st, "bold")      do append(&parts, "1")
		if style_field_b(st, "dim")       do append(&parts, "2")
		if style_field_b(st, "italic")    do append(&parts, "3")
		if style_field_b(st, "underline") do append(&parts, "4")
		if style_field_b(st, "reverse")   do append(&parts, "7")
		if style_field_b(st, "strike")    do append(&parts, "9")
		if style_field_b(st, "has_fg_rgb") {
			append(&parts, fmt.tprintf("38;2;%d;%d;%d",
				clamp(style_field_i(st, "fg_r"), 0, 255),
				clamp(style_field_i(st, "fg_g"), 0, 255),
				clamp(style_field_i(st, "fg_b"), 0, 255)))
		} else if c := fg_code(style_field_i(st, "fg")); c > 0 {
			append(&parts, fmt.tprintf("%d", c))
		}
		if style_field_b(st, "has_bg_rgb") {
			append(&parts, fmt.tprintf("48;2;%d;%d;%d",
				clamp(style_field_i(st, "bg_r"), 0, 255),
				clamp(style_field_i(st, "bg_g"), 0, 255),
				clamp(style_field_i(st, "bg_b"), 0, 255)))
		} else if c := bg_code(style_field_i(st, "bg")); c > 0 {
			append(&parts, fmt.tprintf("%d", c))
		}
		if len(parts) == 0 do return loki.vm_string(vm, text)
		return wrap_sgr(vm, text, strings.join(parts[:], ";", context.temp_allocator))
	})
	loki.vm_bind(vm, "term.strip_ansi", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.vm_string(vm, strip_ansi_str(loki.as_string(a[0])))
	})
}
