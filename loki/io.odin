package loki

import "core:bytes"

// ---------------------------------------------------------------------------
// loki:io - byte streams and text on top of them
// ---------------------------------------------------------------------------
//
// Written in Loki, apart from two natives for speed, and available in every
// VM. Anything that moves bytes (files, sockets, buffers, ...) implements
// BinaryIO. Everything above it, such as StringIO, only knows that interface.

IO_MODULE :: `
// loki:io - byte streams, and text on top of them.
//
//     import "loki:io";
//     io.StringIO t = io.text(file);          // any BinaryIO: a file, a socket, ...
//     while (!t.at_end()) print(t.read_line());

// A stream of bytes. Implement these members and everything here works on it.
interface BinaryIO {
    string error;                // about the last call: "" if it worked
    binary read(int count);      // up to count bytes; empty only at the end, or on an error
    void write(binary data);     // all of data, after what was written before
    void close();
}

// Text (UTF-8) over any BinaryIO. It reads ahead, so once you read through
// it, don't read from base directly.
struct StringIO {
    BinaryIO base;
    string error;                // about the last call: "" if it worked
    binary ahead;                // read from base, not handed out yet

    // Is there nothing left to read? Waits for data if base does.
    bool at_end() {
        if (ahead.len == 0) fill();
        return ahead.len == 0;
    }

    // The next line, without its line ending ("\n" or "\r\n").
    string read_line() {
        error = "";
        int from = 0;
        int end = find_byte(ahead, 10, 0);
        while (end < 0) {
            from = ahead.len;
            if (!fill()) break;
            end = find_byte(ahead, 10, from);
        }
        if (error != "") return "";
        binary line = ahead;
        if (end < 0) {
            ahead = binary("");
        } else {
            line = ahead[:end];
            ahead = ahead[end + 1:];
            if (line.len > 0 && line[line.len - 1] == 13) line = line[:line.len - 1];
        }
        return decode(line);
    }

    // Everything that is left.
    string read_all() {
        binary rest = io_read_all(base, ahead);
        ahead = binary("");
        error = base.error;
        if (error != "") return "";
        return decode(rest);
    }

    void write(string text) {
        base.write(binary(text));
        error = base.error;
    }

    void write_line(string text) { write(text + "\n"); }

    void close() {
        base.close();
        error = base.error;
    }

    bool fill() {
        binary more = base.read(65536);
        error = base.error;
        ahead += more;
        return more.len > 0;
    }

    string decode(binary b) {
        if (is_utf8(b)) return string(b);
        error = "not UTF-8 text";
        return "";
    }
}

StringIO text(BinaryIO base) { return StringIO{.base = base}; }

// A BinaryIO in memory: read() takes from the front what write() added.
struct MemoryIO {
    string error;
    binary[] parts;

    binary read(int count) {
        error = "";
        if (count < 0) {
            error = "count is negative";
            return binary("");
        }
        binary all = contents();
        int n = imin(count, all.len);
        parts = [all[n:]];
        return all[:n];
    }

    void write(binary data) {
        error = "";
        parts.push(data);
    }

    void close() { error = ""; }

    // What hasn't been read yet, without taking it.
    binary contents() {
        if (parts.len != 1) parts = [join(parts)];
        return parts[0];
    }
}

MemoryIO memory(binary data) { return MemoryIO{.parts = [data]}; }

// Everything left in a stream. See from.error afterwards.
binary read_all(BinaryIO from) { return io_read_all(from, binary("")); }

// Copies the rest of one stream into another, a piece at a time. False on an
// error in either: see their error.
bool copy(BinaryIO from, BinaryIO to) {
    binary part = from.read(65536);
    while (part.len > 0) {
        to.write(part);
        if (to.error != "") return false;
        part = from.read(65536);
    }
    return from.error == "";
}

binary io_read_all(BinaryIO from, binary first) {
    binary[] parts = [first];
    binary part = from.read(65536);
    while (part.len > 0) {
        parts.push(part);
        part = from.read(65536);
    }
    return join(parts);
}

extern binary join(binary[] parts);                    // all of them, one after the other
extern int    find_byte(binary b, int value, int from);  // its index, or -1
`

@(private)
register_io :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:io", IO_MODULE)

	vm_bind(vm, "io.join", proc(vm: ^VM, a: []Value) -> Value {
		parts := slice_items(a[0])
		if len(parts) == 1 {
			retain(parts[0])
			return parts[0]
		}
		total := 0
		for p in parts do total += int(p.len)
		if total > int(max(i32)) { // view lengths are 32-bit
			vm_raise(vm, "a binary can't hold more than 2 GB")
			return {}
		}
		buf := make([]u8, total)
		defer delete(buf)
		at := 0
		for p in parts do at += copy(buf[at:], str_view(p))
		return make_binary(buf)
	})
	vm_bind(vm, "io.find_byte", proc(vm: ^VM, a: []Value) -> Value {
		data := as_bytes(a[0])
		from := int(clamp(a[2].i, 0, i64(len(data))))
		if a[1].i < 0 || a[1].i > 255 do return val_int(-1)
		i := bytes.index_byte(data[from:], u8(a[1].i))
		return val_int(i64(i + from) if i >= 0 else -1)
	})
}
