package loki

import chash "core:crypto/hash"
import "core:crypto/legacy/sha1"
import "core:encoding/base64"
import "core:encoding/csv"
import "core:encoding/hex"
import "core:encoding/ini"
import "core:hash"
import "core:strings"

// ---------------------------------------------------------------------------
// loki:encode - base64, hex, CSV, INI, and checksums/hashing (CRC32, FNV64,
//               SHA-256, BLAKE2b)
// ---------------------------------------------------------------------------

ENCODE_MODULE :: `
// loki:encode - base64, hex, CSV, INI, and hashes/checksums.
//
//     import "loki:encode";
//     string b64 = encode.base64_encode(binary("hello"));
//     binary raw = try encode.base64_decode(b64);
//     string sum = encode.sha256_hex(binary("hello"));

extern string     base64_encode(binary data);
extern binary!    base64_decode(string text);
extern string     base64_url_encode(binary data);
extern binary!    base64_url_decode(string text);
extern string     hex_encode(binary data);
extern binary!    hex_decode(string text);

extern string[][]! csv_parse(string text);
extern string      csv_encode(string[][] rows);
extern map[string]map[string]string ini_parse(string text);

extern int        crc32(binary data);
extern int        fnv64(binary data);
extern binary     sha1(binary data);
extern string     sha1_hex(binary data);
extern binary     sha256(binary data);
extern string     sha256_hex(binary data);
extern binary     blake2b(binary data);
extern string     blake2b_hex(binary data);
`

@(private)
register_encode :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:encode", ENCODE_MODULE)

	vm_bind(vm, "encode.base64_encode", proc(vm: ^VM, a: []Value) -> Value {
		s := base64.encode(as_bytes(a[0]), base64.ENC_TABLE, context.temp_allocator)
		return vm_string(vm, s)
	})
	vm_bind(vm, "encode.base64_decode", proc(vm: ^VM, a: []Value) -> Value {
		bs, err := base64.decode(str_view(a[0]), base64.DEC_TABLE, context.temp_allocator)
		if err != nil do return vm_fail(vm, .Invalid, "invalid base64: %v", err)
		return vm_binary(vm, bs)
	})
	vm_bind(vm, "encode.base64_url_encode", proc(vm: ^VM, a: []Value) -> Value {
		s := base64.encode(as_bytes(a[0]), base64.ENC_URL_TABLE, context.temp_allocator)
		return vm_string(vm, s)
	})
	vm_bind(vm, "encode.base64_url_decode", proc(vm: ^VM, a: []Value) -> Value {
		bs, err := base64.decode(str_view(a[0]), base64.DEC_URL_TABLE, context.temp_allocator)
		if err != nil do return vm_fail(vm, .Invalid, "invalid url-safe base64: %v", err)
		return vm_binary(vm, bs)
	})
	vm_bind(vm, "encode.hex_encode", proc(vm: ^VM, a: []Value) -> Value {
		enc := hex.encode(as_bytes(a[0]), context.temp_allocator)
		return vm_string(vm, string(enc))
	})
	vm_bind(vm, "encode.hex_decode", proc(vm: ^VM, a: []Value) -> Value {
		dec, err := hex.decode(transmute([]u8)str_view(a[0]), context.temp_allocator)
		if err != nil do return vm_fail(vm, .Invalid, "invalid hex string: %v", err)
		return vm_binary(vm, dec)
	})

	vm_bind(vm, "encode.csv_parse", proc(vm: ^VM, a: []Value) -> Value {
		records, err := csv.read_all_from_string(str_view(a[0]), context.temp_allocator, context.temp_allocator)
		if err != nil do return vm_fail(vm, .Invalid, "csv_parse: %v", err)
		str_slice_t := slice_of(vm.prog, vm.prog.t_string)
		outer := make([]Value, len(records), context.temp_allocator)
		for rec, i in records {
			row := make([]Value, len(rec), context.temp_allocator)
			for cell, j in rec do row[j] = vm_string(vm, cell)
			outer[i] = vm_new_slice_type(vm, vm.prog.t_string, row)
		}
		return vm_new_slice_type(vm, str_slice_t, outer)
	})
	vm_bind(vm, "encode.csv_encode", proc(vm: ^VM, a: []Value) -> Value {
		rows := as_slice(a[0])
		b := strings.builder_make(context.temp_allocator)
		for rv in rows {
			cells := as_slice(rv)
			for cv, j in cells {
				if j > 0 do strings.write_byte(&b, ',')
				s := str_view(cv)
				needs_q := strings.contains_any(s, ",\"\r\n")
				if needs_q {
					strings.write_byte(&b, '"')
					for ch in s {
						if ch == '"' do strings.write_string(&b, "\"\"")
						else do strings.write_rune(&b, ch)
					}
					strings.write_byte(&b, '"')
				} else {
					strings.write_string(&b, s)
				}
			}
			strings.write_byte(&b, '\n')
		}
		return vm_string(vm, strings.to_string(b))
	})

	vm_bind(vm, "encode.ini_parse", proc(vm: ^VM, a: []Value) -> Value {
		m, _ := ini.load_map_from_string(str_view(a[0]), context.temp_allocator)
		inner_t := map_of(vm.prog, vm.prog.t_string, vm.prog.t_string)
		outer_t := map_of(vm.prog, vm.prog.t_string, inner_t)
		out := new_map(outer_t)
		for sec_name, sec_map in m {
			sm := new_map(inner_t)
			for k, v in sec_map {
				map_set(vm, sm, vm_string(vm, k), vm_string(vm, v))
			}
			map_set(vm, out, vm_string(vm, sec_name), sm)
		}
		return out
	})

	vm_bind(vm, "encode.crc32", proc(vm: ^VM, a: []Value) -> Value {
		return val_int(i64(hash.crc32(as_bytes(a[0]))))
	})
	vm_bind(vm, "encode.fnv64", proc(vm: ^VM, a: []Value) -> Value {
		return val_int(transmute(i64)hash.fnv64a(as_bytes(a[0])))
	})
	vm_bind(vm, "encode.sha1", proc(vm: ^VM, a: []Value) -> Value {
		ctx: sha1.Context
		sha1.init(&ctx)
		sha1.update(&ctx, as_bytes(a[0]))
		digest: [sha1.DIGEST_SIZE]u8
		sha1.final(&ctx, digest[:])
		return vm_binary(vm, digest[:])
	})
	vm_bind(vm, "encode.sha1_hex", proc(vm: ^VM, a: []Value) -> Value {
		ctx: sha1.Context
		sha1.init(&ctx)
		sha1.update(&ctx, as_bytes(a[0]))
		digest: [sha1.DIGEST_SIZE]u8
		sha1.final(&ctx, digest[:])
		return vm_string(vm, string(hex.encode(digest[:], context.temp_allocator)))
	})
	vm_bind(vm, "encode.sha256", proc(vm: ^VM, a: []Value) -> Value {
		d := chash.hash_bytes(.SHA256, as_bytes(a[0]), context.temp_allocator)
		return vm_binary(vm, d)
	})
	vm_bind(vm, "encode.sha256_hex", proc(vm: ^VM, a: []Value) -> Value {
		d := chash.hash_bytes(.SHA256, as_bytes(a[0]), context.temp_allocator)
		return vm_string(vm, string(hex.encode(d, context.temp_allocator)))
	})
	vm_bind(vm, "encode.blake2b", proc(vm: ^VM, a: []Value) -> Value {
		d := chash.hash_bytes(.BLAKE2B, as_bytes(a[0]), context.temp_allocator)
		return vm_binary(vm, d)
	})
	vm_bind(vm, "encode.blake2b_hex", proc(vm: ^VM, a: []Value) -> Value {
		d := chash.hash_bytes(.BLAKE2B, as_bytes(a[0]), context.temp_allocator)
		return vm_string(vm, string(hex.encode(d, context.temp_allocator)))
	})
}
