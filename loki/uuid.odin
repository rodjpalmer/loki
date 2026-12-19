package loki

import "core:encoding/uuid"
import "core:time"

// ---------------------------------------------------------------------------
// loki:uuid - RFC 9562 UUIDs (v4 random, v7 time-ordered), zero DLLs
// ---------------------------------------------------------------------------

UUID_MODULE :: `
// loki:uuid - RFC 9562 UUIDs (v4 random and v7 time-ordered).
//
//     import "loki:uuid";
//     uuid.UUID id = uuid.v7();
//     print(id.to_string(), "v" + string(id.version()));
//     uuid.UUID parsed = try uuid.parse(id.to_string());

struct UUID {
    binary bytes;        // 16 raw bytes

    string to_string()         { return uuid_to_string(this); }
    int    version()           { return uuid_version(this); }
    int    time_ms()           { return uuid_time_ms(this); }
    bool   equals(UUID other)  { return other != null && bytes == other.bytes; }
}

extern UUID  v4();
extern UUID  v7();
extern UUID  nil_uuid();
extern UUID! parse(string s);
extern UUID! from_bytes(binary b);

extern string uuid_to_string(UUID u);
extern int    uuid_version(UUID u);
extern int    uuid_time_ms(UUID u);
`

@(private)
make_uuid_val :: proc(vm: ^VM, id: uuid.Identifier) -> Value {
	id := id
	v := vm_new_struct(vm, "uuid.UUID")
	struct_set(v, "bytes", vm_binary(vm, id[:]))
	return v
}

@(private)
uuid_bytes_of :: proc(v: Value) -> (id: uuid.Identifier, ok: bool) {
	bf, found := struct_field(v, "bytes")
	if !found do return
	bs := as_bytes(bf)
	if len(bs) != 16 do return
	copy(id[:], bs)
	return id, true
}

@(private)
register_uuid :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:uuid", UUID_MODULE)

	vm_bind(vm, "uuid.v4", proc(vm: ^VM, a: []Value) -> Value {
		return make_uuid_val(vm, uuid.generate_v4())
	})
	vm_bind(vm, "uuid.v7", proc(vm: ^VM, a: []Value) -> Value {
		return make_uuid_val(vm, uuid.generate_v7())
	})
	vm_bind(vm, "uuid.nil_uuid", proc(vm: ^VM, a: []Value) -> Value {
		return make_uuid_val(vm, {})
	})
	vm_bind(vm, "uuid.parse", proc(vm: ^VM, a: []Value) -> Value {
		s := str_view(a[0])
		id, err := uuid.read(s)
		if err != .None {
			return vm_fail(vm, .Invalid, "'%s' is not a valid UUID", s)
		}
		return make_uuid_val(vm, id)
	})
	vm_bind(vm, "uuid.from_bytes", proc(vm: ^VM, a: []Value) -> Value {
		bs := as_bytes(a[0])
		if len(bs) != 16 {
			return vm_fail(vm, .Invalid, "UUID requires 16 bytes, got %d", len(bs))
		}
		id: uuid.Identifier
		copy(id[:], bs)
		return make_uuid_val(vm, id)
	})
	vm_bind(vm, "uuid.uuid_to_string", proc(vm: ^VM, a: []Value) -> Value {
		id, ok := uuid_bytes_of(a[0])
		if !ok do return vm_string(vm, "00000000-0000-0000-0000-000000000000")
		s := uuid.to_string_allocated(id, context.temp_allocator)
		return vm_string(vm, s)
	})
	vm_bind(vm, "uuid.uuid_version", proc(vm: ^VM, a: []Value) -> Value {
		id, ok := uuid_bytes_of(a[0])
		if !ok do return val_int(0)
		return val_int(i64(uuid.version(id)))
	})
	vm_bind(vm, "uuid.uuid_time_ms", proc(vm: ^VM, a: []Value) -> Value {
		id, ok := uuid_bytes_of(a[0])
		if !ok || uuid.version(id) != 7 do return val_int(0)
		t := uuid.time_v7(id)
		return val_int(i64(time.time_to_unix_nano(t) / 1_000_000))
	})
}
