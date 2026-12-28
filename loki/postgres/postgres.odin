// loki/postgres: Postgres as an engine of loki:data, without libpq.
//
//     loki_data.register(vm)
//     loki_postgres.register()        // once per process
//
// In scripts:
//     data.DB db = try data.open("postgres://user:password@host:5432/database");
//
// It speaks the wire protocol (version 3) over loki/net, so the bastion's rules
// for connections apply. Results are read whole before the first row is given.
package loki_postgres

import "base:runtime"
import "core:crypto"
import "core:crypto/hash"
import "core:crypto/hmac"
import "core:crypto/legacy/md5"
import "core:crypto/pbkdf2"
import "core:encoding/base64"
import "core:encoding/endian"
import "core:encoding/hex"
import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import loki ".."
import loki_data "../data"
import loki_net "../net"

register :: proc() {
	loki_data.register_engine(&engine)
}

@(private)
Value :: loki_data.Sql_Value

@(private)
Conn :: struct {
	stream:  loki_net.Stream,
	timeout: i64,           // ms for each wait; -1: no limit
	in_buf:  [dynamic]u8,   // received, from in_pos on not used yet
	in_pos:  int,
	out:     [dynamic]u8,   // messages to send
	status:  u8,            // 'I' idle, 'T' in a transaction, 'E' in one that failed
	lost:    bool,
	changes: i64,           // by the last statement
	names:   int,           // for prepared statements
	err:     string,        // owned: until the next call
	secret:  [8]u8,         // process and key, to cancel a query
}

@(private)
Cell :: struct { at, len: int } // in Result.data; len -1: NULL

@(private)
Result :: struct {
	names: [dynamic]string,
	oids:  [dynamic]u32,
	cells: [dynamic]Cell, // a row after the other
	data:  [dynamic]u8,
}

@(private)
Stmt :: struct {
	conn:    ^Conn,
	name:    string,             // "" for a query that ran already
	params:  [dynamic]Param,
	result:  Result,
	row:     int,                // the current one, -1 before the first
	ran:     bool,
	scratch: [dynamic]u8,        // a bytea of the current row, decoded
	columns: int,
}

@(private)
Param :: struct {
	null: bool,
	text: string, // owned
}

@(private) OID_BOOL  :: u32(16)
@(private) OID_BYTEA :: u32(17)
@(private) OID_INT8  :: u32(20)
@(private) OID_FLOAT8 :: u32(701)

@(private)
engine := loki_data.Engine{
	name    = "postgres",
	schemes = {"postgres", "postgresql"},
	dialect = {
		param       = '$',
		int_type    = "BIGINT", float_type = "DOUBLE PRECISION", bool_type = "BOOLEAN", string_type = "TEXT", bytes_type = "BYTEA",
		yes         = "TRUE", no = "FALSE",
		number      = "CAST({a} AS INTEGER)",
		floor       = "FLOOR({a})",
		ceil        = "CEIL({a})",
		round       = "(SIGN({a}) * FLOOR(ABS({a}) + 0.5))", // its own rounds 0.5 to 0
		bucket      = "(FLOOR(CAST({a} AS DOUBLE PRECISION) / ({b})) * ({b}))",
		int_bucket  = "({a} - (({a}) % ({b}) + ({b})) % ({b}))",
		mod         = "({a} - ({b}) * TRUNC(CAST({a} AS DOUBLE PRECISION) / ({b})))",
		length      = "OCTET_LENGTH({a})",
		least       = "LEAST({a}, {b})", greatest = "GREATEST({a}, {b})",
		stddev      = "STDDEV_SAMP(CAST({a} AS DOUBLE PRECISION))",
		variance    = "VAR_SAMP(CAST({a} AS DOUBLE PRECISION))",
		median      = "PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY CAST({a} AS DOUBLE PRECISION))",
		quantile    = "PERCENTILE_CONT({b}) WITHIN GROUP (ORDER BY CAST({a} AS DOUBLE PRECISION))",
		corr        = "CORR(CAST({a} AS DOUBLE PRECISION), CAST({b} AS DOUBLE PRECISION))",
		by_bytes    = `CAST({a} AS TEXT) COLLATE "C"`,
		nulls_first = true,
		distinct_on = true,
		schemas     = true,
		like        = like,
	},
	connect   = connect,
	close     = proc(conn: rawptr) {
		c := (^Conn)(conn)
		context.allocator = runtime.heap_allocator()
		if !c.lost {
			clear(&c.out)
			end(c, begin(c, 'X'))
			loki_net.stream_write(c.stream, c.out[:], 1000)
		}
		loki_net.stream_close(c.stream)
		conn_free(c)
	},
	interrupt = proc(conn: rawptr) { loki_net.stream_interrupt((^Conn)(conn).stream) },
	lost      = proc(conn: rawptr) -> bool { return (^Conn)(conn).lost },
	exec      = proc(conn: rawptr, sql: string) -> string {
		c := (^Conn)(conn)
		context.allocator = runtime.heap_allocator()
		start(c)
		m := begin(c, 'Q')
		put_text(c, sql)
		end(c, m)
		return finish(c, nil, true)
	},
	prepare  = prepare,
	bind     = proc(stmt: rawptr, index: int, v: Value) -> bool {
		s := (^Stmt)(stmt)
		context.allocator = runtime.heap_allocator()
		if index < 1 || index > len(s.params) || s.ran do return false
		p := &s.params[index - 1]
		delete(p.text)
		b := strings.builder_make()
		p.null = v == nil
		write_param(&b, v)
		p.text = strings.to_string(b)
		return true
	},
	step     = step,
	reset    = proc(stmt: rawptr) {
		s := (^Stmt)(stmt)
		context.allocator = runtime.heap_allocator()
		s.ran = false
		s.row = -1
		clear(&s.result.cells)
		clear(&s.result.data)
		for &p in s.params {
			delete(p.text)
			p = {null = true}
		}
	},
	finalize = proc(conn, stmt: rawptr) {
		c, s := (^Conn)(conn), (^Stmt)(stmt)
		context.allocator = runtime.heap_allocator()
		if s.name != "" && !c.lost {
			start(c)
			m := begin(c, 'C')
			append(&c.out, 'S')
			put_text(c, s.name)
			end(c, m)
			end(c, begin(c, 'S'))
			finish(c, nil, false)
		}
		stmt_free(s)
	},
	column_count = proc(stmt: rawptr) -> int { return (^Stmt)(stmt).columns },
	column_name  = proc(stmt: rawptr, i: int) -> string { return (^Stmt)(stmt).result.names[i] },
	column       = column,
	in_transaction = proc(conn: rawptr) -> bool { return (^Conn)(conn).status != 'I' },
	changes        = proc(conn: rawptr) -> i64 { return (^Conn)(conn).changes },
	last_insert_id = last_insert_id,
	run_many       = run_many,
}

// --- the address ------------------------------------------------------------------

@(private)
Address :: struct {
	user, password, host, database: string,
	port:    i64,
	timeout: i64,
	tls:     enum { Verified, Unverified, Off },
}

// postgres://user:password@host:port/database?sslmode=...&timeout=...
@(private)
parse_url :: proc(url: string) -> (a: Address, err: string) {
	decode :: proc(s: string) -> (string, bool) {
		if strings.index_byte(s, '%') < 0 do return s, true
		out := make([dynamic]u8, context.temp_allocator)
		for i := 0; i < len(s); i += 1 {
			if s[i] != '%' {
				append(&out, s[i])
				continue
			}
			if i + 2 >= len(s) do return "", false
			v, ok := strconv.parse_uint(s[i + 1:i + 3], 16)
			if !ok do return "", false
			append(&out, u8(v))
			i += 2
		}
		return string(out[:]), strings.index_byte(string(out[:]), 0) < 0
	}
	a = {user = "postgres", host = "localhost", port = 5432, timeout = -1}
	rest := url[strings.index(url, "://") + 3:]
	query: string
	if q := strings.index_byte(rest, '?'); q >= 0 do rest, query = rest[:q], rest[q + 1:]
	path: string
	if s := strings.index_byte(rest, '/'); s >= 0 do rest, path = rest[:s], rest[s + 1:]
	good := true
	if at := strings.last_index_byte(rest, '@'); at >= 0 {
		who := rest[:at]
		rest = rest[at + 1:]
		if colon := strings.index_byte(who, ':'); colon >= 0 {
			ok: bool
			a.password, ok = decode(who[colon + 1:])
			good &&= ok
			who = who[:colon]
		}
		ok: bool
		if who != "" do a.user, ok = decode(who)
		good &&= ok || who == ""
	}
	if strings.has_prefix(rest, "[") { // IPv6
		stop := strings.index_byte(rest, ']')
		if stop < 0 do return a, "the address has no ']'"
		a.host = rest[1:stop]
		rest = rest[stop + 1:]
	} else if colon := strings.index_byte(rest, ':'); colon >= 0 {
		if colon > 0 do a.host = rest[:colon]
		rest = rest[colon:]
	} else {
		if rest != "" do a.host = rest
		rest = ""
	}
	if rest != "" {
		ok: bool
		if rest[0] == ':' do a.port, ok = strconv.parse_i64(rest[1:], 10)
		if !ok do return a, "the port is not a number"
	}
	a.database = a.user
	if path != "" {
		ok: bool
		a.database, ok = decode(path)
		good &&= ok
	}
	if !good do return a, "a '%' must be followed by two hex digits"
	// Nobody can listen in on this computer, and its server rarely has a certificate.
	if a.host == "localhost" || strings.has_prefix(a.host, "127.") || a.host == "::1" do a.tls = .Off
	for part in strings.split_iterator(&query, "&") {
		key, _, val := strings.partition(part, "=")
		switch key {
		case "":
		case "sslmode":
			switch val {
			case "disable":     a.tls = .Off
			case "require":     a.tls = .Unverified
			case "verify-full": a.tls = .Verified
			case: return a, fmt.tprintf("sslmode must be disable, require or verify-full, not '%s'", val)
			}
		case "timeout":
			ms, ok := strconv.parse_i64(val, 10)
			if !ok || ms <= 0 do return a, "timeout must be a number of ms"
			a.timeout = ms
		case:
			return a, fmt.tprintf("unknown option '%s': there are sslmode and timeout", key)
		}
	}
	return a, ""
}

// --- connecting -------------------------------------------------------------------

@(private)
CONNECT_MS :: 10_000

@(private)
connect :: proc(vm: ^loki.VM, url: string) -> (conn: rawptr, fail: loki.Value) {
	a, bad := parse_url(url)
	if bad != "" do return nil, loki.vm_fail(vm, .Invalid, "postgres address: %s", bad)
	where_ := fmt.tprintf("postgres %s:%d/%s", a.host, a.port, a.database) // without the password
	stream, f, ok := loki_net.stream_open(vm, a.host, a.port, CONNECT_MS)
	if !ok do return nil, f

	context.allocator = runtime.heap_allocator()
	c := new(Conn)
	c.stream = stream
	c.timeout = CONNECT_MS
	c.status = 'I'
	give_up :: proc(vm: ^loki.VM, c: ^Conn, where_, err: string) -> (rawptr, loki.Value) {
		v := loki.vm_fail(vm, .Failed, "%s: %s", where_, err)
		loki_net.stream_close(c.stream)
		conn_free(c)
		return nil, v
	}
	secure := false
	if a.tls != .Off {
		put_i32(c, 8)
		put_i32(c, 80877103) // SSLRequest
		answer: [1]u8
		err := loki_net.stream_write(stream, c.out[:], CONNECT_MS)
		if err == "" do _, err = loki_net.stream_read(stream, answer[:], CONNECT_MS)
		if err != "" do return give_up(vm, c, where_, err)
		if answer[0] != 'S' do return give_up(vm, c, where_, "the server has no TLS (sslmode=disable goes without)")
		err = loki_net.stream_start_tls(stream, a.host, a.tls == .Unverified, CONNECT_MS)
		if err != "" do return give_up(vm, c, where_, err)
		secure = true
	}

	start(c)
	put_i32(c, 0) // the length, below
	put_i32(c, 3 << 16)
	for s in ([?]string{"user", a.user, "database", a.database, "client_encoding", "UTF8", "application_name", "loki"}) do put_text(c, s)
	append(&c.out, 0)
	endian.put_i32(c.out[0:4], .Big, i32(len(c.out)))
	err := authenticate(c, a, secure)
	if err == "" do err = finish(c, nil, true)
	if err != "" do return give_up(vm, c, where_, err)
	c.timeout = a.timeout
	return c, {}
}

@(private)
conn_free :: proc(c: ^Conn) {
	delete(c.in_buf)
	delete(c.out)
	delete(c.err)
	free(c)
}

@(private)
authenticate :: proc(c: ^Conn, a: Address, secure: bool) -> (err: string) {
	private := secure || a.tls == .Off && (a.host == "localhost" || strings.has_prefix(a.host, "127.") || a.host == "::1")
	sc: Scram
	if err = send(c); err != "" do return
	for {
		kind, body, rerr := receive(c)
		if rerr != "" do return rerr
		switch kind {
		case 'E': return fail_text(c, body)
		case 'N': continue
		case 'R':
		case:     return broken(c, "unexpected answer to the login")
		}
		if len(body) < 4 do return broken(c, "bad login message")
		how, _ := endian.get_i32(body, .Big)
		rest := body[4:]
		clear(&c.out)
		switch how {
		case 0: // welcome
			if sc.nonce != "" && !sc.proved do return broken(c, "the server let the password check out unfinished")
			return ""
		case 3:
			if !private do return broken(c, "the server wants the password unencrypted: use TLS")
			m := begin(c, 'p')
			put_text(c, a.password)
			end(c, m)
		case 5: // "md5" + md5(md5(password + user) + salt)
			if len(rest) < 4 do return broken(c, "bad login message")
			m := begin(c, 'p')
			append(&c.out, "md5")
			put_text(c, md5_hex(transmute([]u8)md5_hex(transmute([]u8)strings.concatenate({a.password, a.user}, context.temp_allocator)), rest[:4]))
			end(c, m)
		case 10:
			names := string(rest)
			found := false
			for name in strings.split_by_byte_iterator(&names, 0) do found ||= name == "SCRAM-SHA-256"
			if !found do return broken(c, "the server only has ways to log in that aren't supported")
			raw: [18]u8
			crypto.rand_bytes(raw[:])
			sc.nonce = base64.encode(raw[:], allocator = context.temp_allocator)
			sc.first = fmt.tprintf("n=,r=%s", sc.nonce)
			m := begin(c, 'p')
			put_text(c, "SCRAM-SHA-256")
			put_i32(c, i32(len(sc.first) + 3))
			append(&c.out, "n,,")
			append(&c.out, sc.first)
			end(c, m)
		case 11:
			final, serr := scram_answer(&sc, a.password, string(rest))
			if serr != "" do return broken(c, serr)
			m := begin(c, 'p')
			append(&c.out, final)
			end(c, m)
		case 12: // the server has to know the password too
			want := base64.encode(sc.server[:], allocator = context.temp_allocator)
			if !sc.answered || string(rest) != fmt.tprintf("v=%s", want) do return broken(c, "the server couldn't prove that it knows the password")
			sc.proved = true
			continue
		case:
			return broken(c, fmt.tprintf("the server wants a way to log in that isn't supported (%d)", how))
		}
		if err = send(c); err != "" do return
	}
}

// RFC 5802 and 7677.
@(private)
Scram :: struct {
	nonce, first: string,
	server:       [32]u8, // the signature to expect
	answered, proved: bool,
}

@(private)
scram_answer :: proc(sc: ^Scram, password, challenge: string) -> (final, err: string) {
	nonce, salt64: string
	rounds: u64
	rest := challenge
	for part in strings.split_iterator(&rest, ",") {
		if len(part) < 2 do continue
		switch part[:2] {
		case "r=": nonce = part[2:]
		case "s=": salt64 = part[2:]
		case "i=": rounds, _ = strconv.parse_u64(part[2:], 10)
		}
	}
	salt, derr := base64.decode(salt64, allocator = context.temp_allocator)
	if sc.nonce == "" || derr != nil || len(salt) == 0 || rounds < 1 || rounds > 10_000_000 ||
	   !strings.has_prefix(nonce, sc.nonce) || len(nonce) == len(sc.nonce) {
		return "", "bad login message"
	}
	SHA :: hash.Algorithm.SHA256
	salted, client, stored, server_key, sig, proof: [32]u8
	pbkdf2.derive(SHA, transmute([]u8)password, salt, u32(rounds), salted[:])
	key := "Client Key"
	hmac.sum(SHA, client[:], transmute([]u8)key, salted[:])
	hash.hash_bytes_to_buffer(SHA, client[:], stored[:])
	without := fmt.tprintf("c=biws,r=%s", nonce)
	message := strings.concatenate({sc.first, ",", challenge, ",", without}, context.temp_allocator)
	hmac.sum(SHA, sig[:], transmute([]u8)message, stored[:])
	for &b, i in proof do b = client[i] ~ sig[i]
	key = "Server Key"
	hmac.sum(SHA, server_key[:], transmute([]u8)key, salted[:])
	hmac.sum(SHA, sc.server[:], transmute([]u8)message, server_key[:])
	sc.answered = true
	return fmt.tprintf("%s,p=%s", without, base64.encode(proof[:], allocator = context.temp_allocator)), ""
}

@(private)
md5_hex :: proc(parts: ..[]u8) -> string {
	ctx: md5.Context
	md5.init(&ctx)
	for p in parts do md5.update(&ctx, p)
	sum: [md5.DIGEST_SIZE]u8
	md5.final(&ctx, sum[:])
	return string(hex.encode(sum[:], context.temp_allocator))
}

// --- messages ---------------------------------------------------------------------

@(private)
start :: proc(c: ^Conn) {
	clear(&c.out)
	c.changes = 0
}

@(private)
begin :: proc(c: ^Conn, kind: u8) -> int {
	append(&c.out, kind)
	at := len(c.out)
	put_i32(c, 0)
	return at
}

@(private)
end :: proc(c: ^Conn, at: int) {
	endian.put_i32(c.out[at:at + 4], .Big, i32(len(c.out) - at))
}

@(private)
put_i32 :: proc(c: ^Conn, v: i32) {
	b: [4]u8
	endian.put_i32(b[:], .Big, v)
	append(&c.out, ..b[:])
}

@(private)
put_i16 :: proc(c: ^Conn, v: int) {
	append(&c.out, u8(v >> 8), u8(v))
}

@(private)
put_text :: proc(c: ^Conn, s: string) {
	append(&c.out, s)
	append(&c.out, 0)
}

@(private)
set_err :: proc(c: ^Conn, text: string) -> string {
	old := c.err
	c.err = strings.clone(text)
	delete(old)
	return c.err
}

// The connection can't be used any more.
@(private)
broken :: proc(c: ^Conn, text: string) -> string {
	c.lost = true
	return set_err(c, text)
}

@(private)
send :: proc(c: ^Conn) -> (err: string) {
	if c.lost do return set_err(c, "the connection was lost")
	if e := loki_net.stream_write(c.stream, c.out[:], c.timeout); e != "" do return broken(c, e)
	return ""
}

// body: until the next receive().
@(private)
receive :: proc(c: ^Conn) -> (kind: u8, body: []u8, err: string) {
	fill :: proc(c: ^Conn, need: int) -> string {
		for len(c.in_buf) - c.in_pos < need {
			if c.in_pos > 0 {
				remove_range(&c.in_buf, 0, c.in_pos)
				c.in_pos = 0
			}
			old := len(c.in_buf)
			resize(&c.in_buf, old + max(64 * 1024, need - old))
			n, err := loki_net.stream_read(c.stream, c.in_buf[old:], c.timeout)
			resize(&c.in_buf, old + n)
			if err != "" do return broken(c, err)
		}
		return ""
	}
	if c.lost do return 0, nil, set_err(c, "the connection was lost")
	if err = fill(c, 5); err != "" do return
	kind = c.in_buf[c.in_pos]
	size, _ := endian.get_i32(c.in_buf[c.in_pos + 1:][:4], .Big)
	if size < 4 || size > 1 << 30 do return 0, nil, broken(c, "this is not a Postgres server")
	if err = fill(c, 1 + int(size)); err != "" do return
	body = c.in_buf[c.in_pos + 5:][:size - 4]
	c.in_pos += 1 + int(size)
	return
}

@(private)
Reader :: struct { b: []u8, ok: bool }

@(private)
get_int :: proc(r: ^Reader, bytes: int) -> (v: int) {
	if len(r.b) < bytes {
		r.ok = false
		return
	}
	for x in r.b[:bytes] do v = v << 8 | int(x)
	r.b = r.b[bytes:]
	return
}

@(private)
get_text :: proc(r: ^Reader) -> string {
	for x, i in r.b do if x == 0 {
		s := string(r.b[:i])
		r.b = r.b[i + 1:]
		return s
	}
	r.ok = false
	return ""
}

// What an ErrorResponse says: message (detail) [code].
@(private)
fail_text :: proc(c: ^Conn, body: []u8) -> string {
	r := Reader{body, true}
	message, detail, hint, code: string
	for r.ok && len(r.b) > 0 && r.b[0] != 0 {
		kind := r.b[0]
		r.b = r.b[1:]
		text := get_text(&r)
		switch kind {
		case 'M': message = text
		case 'D': detail = text
		case 'H': hint = text
		case 'C': code = text
		}
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, message)
	if detail != "" do fmt.sbprintf(&b, " (%s)", detail)
	else if hint != "" do fmt.sbprintf(&b, " (%s)", hint)
	if code != "" do fmt.sbprintf(&b, " [%s]", code)
	return set_err(c, strings.to_string(b))
}

// Sends what is in c.out and reads the answers up to ReadyForQuery. The rows go
// into s, if there is one. A query of several statements gives the last one's.
@(private)
finish :: proc(c: ^Conn, s: ^Stmt, simple: bool) -> (err: string) {
	if err = send(c); err != "" do return
	failed := false
	for {
		kind, body, rerr := receive(c)
		if rerr != "" do return rerr
		r := Reader{body, true}
		switch kind {
		case 'Z':
			if len(body) > 0 do c.status = body[0]
			return c.err if failed else ""
		case 'E':
			if !failed do fail_text(c, body)
			failed = true
		case 'K':
			if len(body) == 8 do copy(c.secret[:], body)
		case 'C': // "INSERT 0 5", "UPDATE 2", ...
			tag := strings.trim_right(string(body), "\x00")
			if !strings.has_prefix(tag, "SELECT") {
				n, _ := strconv.parse_i64(tag[strings.last_index_byte(tag, ' ') + 1:], 10)
				c.changes = c.changes + n if s == nil && !simple else n
			}
		case 't':
			if s == nil do continue
			n := get_int(&r, 2)
			for i in 0 ..< n do append(&s.params, Param{null = true})
		case 'T':
			if s == nil do continue
			clear_names(&s.result)
			s.columns = get_int(&r, 2)
			for i in 0 ..< s.columns {
				append(&s.result.names, strings.clone(get_text(&r)))
				get_int(&r, 6)
				append(&s.result.oids, u32(get_int(&r, 4)))
				get_int(&r, 8)
			}
		case 'D':
			if s == nil do continue
			n := get_int(&r, 2)
			if n != s.columns do return broken(c, "a row has the wrong number of columns")
			for i in 0 ..< n {
				size := get_int(&r, 4)
				if size == 0xffffffff {
					append(&s.result.cells, Cell{0, -1})
					continue
				}
				if !r.ok || size > len(r.b) do return broken(c, "bad row")
				append(&s.result.cells, Cell{len(s.result.data), size})
				append(&s.result.data, ..r.b[:size])
				r.b = r.b[size:]
			}
		case 'G': // COPY ... FROM STDIN: there is no data to give
			clear(&c.out)
			m := begin(c, 'f')
			put_text(c, "COPY from the client is not supported")
			end(c, m)
			if !simple do end(c, begin(c, 'S'))
			if err = send(c); err != "" do return
		}
		if !r.ok do return broken(c, "bad message from the server")
	}
}

// --- statements -------------------------------------------------------------------

@(private)
clear_names :: proc(r: ^Result) {
	for n in r.names do delete(n)
	clear(&r.names)
	clear(&r.oids)
}

@(private)
stmt_free :: proc(s: ^Stmt) {
	clear_names(&s.result)
	delete(s.result.names)
	delete(s.result.oids)
	delete(s.result.cells)
	delete(s.result.data)
	for p in s.params do delete(p.text)
	delete(s.params)
	delete(s.scratch)
	delete(s.name)
	free(s)
}

@(private)
write_param :: proc(b: ^strings.Builder, v: Value) {
	switch x in v {
	case i64:    fmt.sbprintf(b, "%d", x)
	case f64:
		switch {
		case math.is_nan(x):    strings.write_string(b, "NaN")
		case math.is_inf(x, 1): strings.write_string(b, "Infinity")
		case math.is_inf(x):    strings.write_string(b, "-Infinity")
		case:                   fmt.sbprintf(b, "%.17g", x)
		}
	case bool:   strings.write_byte(b, '1' if x else '0') // an int column takes it too
	case string: strings.write_string(b, x)
	case []u8:
		strings.write_string(b, `\x`)
		DIGITS := "0123456789abcdef"
		for u in x {
			strings.write_byte(b, DIGITS[u >> 4])
			strings.write_byte(b, DIGITS[u & 15])
		}
	}
}

@(private)
put_parse :: proc(c: ^Conn, name, sql: string, params: []Value) {
	m := begin(c, 'P')
	put_text(c, name)
	put_text(c, sql)
	put_i16(c, len(params))
	for p in params {
		oid: u32 // 0: the server works it out
		#partial switch _ in p {
		case i64:  oid = OID_INT8
		case f64:  oid = OID_FLOAT8
		case bool: oid = OID_BOOL
		case []u8: oid = OID_BYTEA
		}
		put_i32(c, i32(oid))
	}
	end(c, m)
}

@(private)
put_bind :: proc(c: ^Conn, name: string, params: []Value) {
	m := begin(c, 'B')
	put_text(c, "") // the portal
	put_text(c, name)
	put_i16(c, 0) // all as text
	put_i16(c, len(params))
	b := strings.builder_make(context.temp_allocator)
	for p in params {
		if p == nil {
			put_i32(c, -1)
			continue
		}
		strings.builder_reset(&b)
		write_param(&b, p)
		put_i32(c, i32(len(b.buf)))
		append(&c.out, ..b.buf[:])
	}
	put_i16(c, 0) // the results too
	end(c, m)
}

@(private)
put_execute :: proc(c: ^Conn) {
	m := begin(c, 'E')
	put_text(c, "")
	put_i32(c, 0) // all rows
	end(c, m)
}

@(private)
MAX_PARAMS :: 65535

@(private)
prepare :: proc(conn: rawptr, sql: string, params: Maybe([]Value)) -> (stmt: rawptr, err: string) {
	c := (^Conn)(conn)
	context.allocator = runtime.heap_allocator()
	values, at_once := params.?
	if len(values) > MAX_PARAMS do return nil, set_err(c, "too many parameters")
	s := new(Stmt)
	s.conn = c
	s.row = -1
	start(c)
	if at_once {
		s.ran = true
		put_parse(c, "", sql, values)
		put_bind(c, "", values)
		m := begin(c, 'D')
		append(&c.out, 'P')
		put_text(c, "")
		end(c, m)
		put_execute(c)
	} else {
		c.names += 1
		s.name = fmt.aprintf("loki%d", c.names)
		put_parse(c, s.name, sql, nil)
		m := begin(c, 'D')
		append(&c.out, 'S')
		put_text(c, s.name)
		end(c, m)
	}
	end(c, begin(c, 'S'))
	if err = finish(c, s, false); err != "" {
		stmt_free(s)
		return nil, err
	}
	return s, ""
}

@(private)
step :: proc(conn, stmt: rawptr) -> (row: bool, err: string) {
	c, s := (^Conn)(conn), (^Stmt)(stmt)
	context.allocator = runtime.heap_allocator()
	if !s.ran {
		start(c)
		m := begin(c, 'B')
		put_text(c, "")
		put_text(c, s.name)
		put_i16(c, 0)
		put_i16(c, len(s.params))
		for p in s.params {
			put_i32(c, -1 if p.null else i32(len(p.text)))
			append(&c.out, p.text)
		}
		put_i16(c, 0)
		end(c, m)
		put_execute(c)
		end(c, begin(c, 'S'))
		clear(&s.result.cells)
		clear(&s.result.data)
		if err = finish(c, s, false); err != "" do return
		s.ran = true
		s.row = -1
	}
	rows := len(s.result.cells) / s.columns if s.columns > 0 else 0
	if s.row < rows do s.row += 1
	return s.row < rows, ""
}

@(private)
column :: proc(stmt: rawptr, i: int, want: loki_data.Sql_Kind) -> Value {
	s := (^Stmt)(stmt)
	at := s.row * s.columns + i
	if s.row < 0 || at >= len(s.result.cells) do return nil
	cell := s.result.cells[at]
	if cell.len < 0 do return nil
	text := string(s.result.data[cell.at:][:cell.len])
	oid := s.result.oids[i]
	number :: proc(text: string, oid: u32) -> (f: f64) {
		if oid == OID_BOOL do return 1 if text == "t" else 0
		switch text {
		case "NaN":       return math.nan_f64()
		case "Infinity":  return math.inf_f64(1)
		case "-Infinity": return math.inf_f64(-1)
		}
		f, _ = strconv.parse_f64(text)
		return
	}
	switch want {
	case .Int:
		if v, ok := strconv.parse_i64(text, 10); ok do return v
		return i64(number(text, oid))
	case .Float:  return number(text, oid)
	case .Bool:   return text == "t" || oid != OID_BOOL && number(text, oid) != 0
	case .String: return text
	case .Bytes:
		if oid != OID_BYTEA do return transmute([]u8)text
		context.allocator = runtime.heap_allocator()
		if s.scratch == nil do s.scratch = make([dynamic]u8)
		clear(&s.scratch)
		if strings.has_prefix(text, `\x`) {
			digit :: proc(c: u8) -> u8 { return c - '0' if c <= '9' else c - 'a' + 10 }
			for k := 2; k + 1 < len(text); k += 2 do append(&s.scratch, digit(text[k]) << 4 | digit(text[k + 1]))
		} else { // bytea_output = escape: \\ and \ooo
			for k := 0; k < len(text); k += 1 {
				if text[k] != '\\' {
					append(&s.scratch, text[k])
				} else if k + 1 < len(text) && text[k + 1] == '\\' {
					append(&s.scratch, '\\')
					k += 1
				} else if k + 3 < len(text) {
					append(&s.scratch, (text[k + 1] - '0') << 6 | (text[k + 2] - '0') << 3 | (text[k + 3] - '0'))
					k += 3
				}
			}
		}
		return s.scratch[:]
	}
	return nil
}

// One Parse, and a Bind and Execute per row, without waiting in between. The
// answers are a few bytes a row, so they fit in the socket's buffers meanwhile.
@(private)
run_many :: proc(conn: rawptr, sql: string, rows: [][]Value) -> (err: string) {
	c := (^Conn)(conn)
	context.allocator = runtime.heap_allocator()
	start(c)
	put_parse(c, "", sql, nil)
	for row in rows {
		put_bind(c, "", row)
		put_execute(c)
	}
	end(c, begin(c, 'S'))
	return finish(c, nil, false)
}

// Of the last sequence that this connection used. Without one lastval() fails, which
// would spoil a transaction.
@(private)
last_insert_id :: proc(conn: rawptr) -> (id: i64) {
	c := (^Conn)(conn)
	if c.status == 'E' do return 0
	changes := c.changes
	defer c.changes = changes
	inside := c.status == 'T'
	if inside do engine.exec(conn, "SAVEPOINT loki_last_id")
	stmt, err := prepare(conn, "SELECT lastval()", []Value{})
	if err == "" {
		if row, _ := step(conn, stmt); row do id = column(stmt, 0, .Int).(i64) or_else 0
		engine.finalize(conn, stmt)
	} else if inside {
		engine.exec(conn, "ROLLBACK TO SAVEPOINT loki_last_id")
	}
	if inside do engine.exec(conn, "RELEASE SAVEPOINT loki_last_id")
	return
}

// --- like -------------------------------------------------------------------------

// Loki's patterns: * ? [class] and \ before a character that means itself. LIKE
// has no classes, so those become a regular expression.
@(private)
like :: proc(text, pattern: string, ci: bool) -> string {
	b := strings.builder_make(context.temp_allocator)
	classes := false
	for i := 0; i < len(pattern); i += 1 {
		if pattern[i] == '\\' do i += 1
		else if pattern[i] == '[' do classes = true
	}
	if !classes {
		for i := 0; i < len(pattern); i += 1 {
			ch := pattern[i]
			switch ch {
			case '*': strings.write_byte(&b, '%')
			case '?': strings.write_byte(&b, '_')
			case:
				if ch == '\\' && i + 1 < len(pattern) {
					i += 1
					ch = pattern[i]
				}
				if ch == '%' || ch == '_' || ch == '\\' do strings.write_byte(&b, '\\')
				strings.write_byte(&b, ch)
			}
		}
		return fmt.tprintf(`(%s %s %s ESCAPE '\')`, text, "ILIKE" if ci else "LIKE", loki_data.sql_string(strings.to_string(b)))
	}
	literal :: proc(b: ^strings.Builder, ch: u8) {
		if strings.index_byte(`\^$.|?*+()[]{}-`, ch) >= 0 do strings.write_byte(b, '\\')
		strings.write_byte(b, ch)
	}
	strings.write_byte(&b, '^')
	for i := 0; i < len(pattern); i += 1 {
		switch pattern[i] {
		case '*': strings.write_string(&b, ".*")
		case '?': strings.write_byte(&b, '.')
		case '[':
			strings.write_byte(&b, '[')
			i += 1
			if i < len(pattern) && (pattern[i] == '^' || pattern[i] == '!') {
				strings.write_byte(&b, '^')
				i += 1
			}
			for first := true; i < len(pattern) && (first || pattern[i] != ']'); i += 1 {
				first = false
				ch := pattern[i]
				if ch == '\\' && i + 1 < len(pattern) {
					i += 1
					literal(&b, pattern[i])
				} else if ch == '-' {
					strings.write_byte(&b, '-') // a range
				} else {
					literal(&b, ch)
				}
			}
			strings.write_byte(&b, ']')
		case '\\':
			if i + 1 < len(pattern) do i += 1
			literal(&b, pattern[i])
		case: literal(&b, pattern[i])
		}
	}
	strings.write_byte(&b, '$')
	// (?s): . takes line breaks too, and ^ $ are the ends of the text
	return fmt.tprintf("(%s %s %s)", text, "~*" if ci else "~", loki_data.sql_string(strings.concatenate({"(?s)", strings.to_string(b)}, context.temp_allocator)))
}
