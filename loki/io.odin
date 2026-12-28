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
//     while (!t.at_end()) print(try t.read_line());

// A stream of bytes. Implement these members and everything here works on it.
interface BinaryIO {
    binary! read(int count);     // up to count bytes; empty only at the end
    void! write(binary data);    // all of data, after what was written before
    void close();
}

// Text (UTF-8) over any BinaryIO. It reads ahead, so once you read through
// it, don't read from base directly.
class StringIO {
    BinaryIO base;
    binary ahead;                // read from base, not handed out yet
    Error failed;                // base.read() gave this; the next read returns it
    bool stopped;                // it has been returned: nothing more to read

    // Is there nothing left to read? Waits for data if base does. If that
    // fails it is false, and the next read_line() tells why.
    bool at_end() {
        if (ahead.len == 0) fill();
        return ahead.len == 0 && failed == null;
    }

    // The next line, without its line ending ("\n" or "\r\n"). The error
    // .End if there is none.
    string! read_line() {
        int from = 0;
        int end = find_byte(ahead, 10, 0);
        while (end < 0) {
            from = ahead.len;
            if (!fill()) break;
            end = find_byte(ahead, 10, from);
        }
        if (failed != null) return take_error();
        if (ahead.len == 0) return error(.End, "there are no more lines");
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

    // Everything that is left; "" at the end.
    string! read_all() {
        if (failed != null) return take_error();
        if (stopped) return "";
        binary rest = try io_read_all(base, ahead);
        ahead = binary("");
        return decode(rest);
    }

    void! write(string text) { return base.write(binary(text)); }
    void! write_line(string text) { return write(text + "\n"); }
    void close() { base.close(); }

    bool fill() {
        if (stopped || failed != null) return false;
        binary more = base.read(65536) catch (e) {
            failed = e;
            return false;
        };
        ahead += more;
        return more.len > 0;
    }

    Error take_error() {
        Error e = failed;
        failed = null;
        stopped = true;
        ahead = binary("");
        return e;
    }

    string! decode(binary b) {
        if (is_utf8(b)) return string(b);
        return error(.Invalid, "not UTF-8 text");
    }
}

StringIO text(BinaryIO base) { return StringIO{.base = base}; }

// A BinaryIO in memory: read() takes from the front what write() added.
class MemoryIO {
    binary[] parts;

    binary! read(int count) {
        if (count < 0) return error(.Invalid, "count is negative");
        binary all = contents();
        int n = imin(count, all.len);
        parts = [all[n:]];
        return all[:n];
    }

    void! write(binary data) { parts.push(data); }
    void close() {}

    // What hasn't been read yet, without taking it.
    binary contents() {
        if (parts.len != 1) parts = [join(parts)];
        return parts[0];
    }
}

MemoryIO memory(binary data) { return MemoryIO{.parts = [data]}; }

// Everything left in a stream.
binary! read_all(BinaryIO from) { return io_read_all(from, binary("")); }

const int BUFSIZ = 65536;          // more doesn't help sockets
const int MAX_BUFSIZ = 1048576;    // more doesn't help files

// Copies the rest of one stream into another, up to bufsiz bytes at a time, and
// returns how many bytes that were. What read() gives is written at once, so it
// also suits a stream that is slow. Closes neither.
// Without bufsiz it finds a good one: BUFSIZ, then more while from fills it.
int! stream(BinaryIO from, BinaryIO to, int bufsiz = 0) {
    if (bufsiz < 0) return error(.Invalid, "bufsiz is negative");
    int size = bufsiz == 0 ? BUFSIZ : bufsiz;
    int total = 0;
    binary part = try from.read(size);
    while (part.len > 0) {
        try to.write(part);
        total += part.len;
        if (bufsiz == 0) size = next_bufsiz(size, part.len);
        part = try from.read(size);
    }
    return total;
}

// A bufsiz for a stream of about this many bytes: no larger than it needs, so
// many small ones side by side don't take much memory.
int bufsiz_for(int bytes) {
    int size = 4096;
    while (size < bytes && size < MAX_BUFSIZ) size *= 2;
    return size;
}

// The bufsiz for the next read, after one of size gave got bytes. For loops of
// your own.
int next_bufsiz(int size, int got) {
    return got >= size && size < MAX_BUFSIZ ? imin(size * 2, MAX_BUFSIZ) : size;
}

// stream(), if you don't need to know how much it was.
void! copy(BinaryIO from, BinaryIO to) { try stream(from, to); }

binary! io_read_all(BinaryIO from, binary first) {
    binary[] parts = [first];
    int size = BUFSIZ;
    binary part = try from.read(size);
    while (part.len > 0) {
        parts.push(part);
        size = next_bufsiz(size, part.len);
        part = try from.read(size);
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
