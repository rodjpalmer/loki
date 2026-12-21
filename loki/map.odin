package loki

import "core:mem"

// ---------------------------------------------------------------------------
// Maps: refcounted, insertion-ordered hash maps
// ---------------------------------------------------------------------------
//
// Entries live in one flat array, kv = [k0, v0, k1, v1, ...], in insertion
// order. A removed entry becomes [null, null] (a tombstone), so iterating
// while removing is safe. `index` is an open-addressing table of entry
// numbers, rebuilt (and the tombstones squeezed out) when it fills up.
//
// Keys are ints, enums, bools or strings. Since kv is a plain []Value, the
// refcounting and the cycle collector treat a map like any other container.

@(private) SLOT_EMPTY :: -1
@(private) SLOT_DEAD  :: -2

Map_Obj :: struct {
	using hdr: Obj,
	key_type: ^Type,
	val_type: ^Type,
	kv:       [dynamic]Value, // 2 values per entry; dead entries are null
	hashes:   [dynamic]u64,   // one per entry
	index:    []i32,          // power-of-two sized; entry number, or SLOT_*
	count:    int,            // live entries
}

new_map :: proc(t: ^Type) -> Value {
	m := new(Map_Obj)
	m.rc = 1
	m.kind = .Map
	m.key_type = t.key
	m.val_type = t.elem
	return val_obj(.Map, &m.hdr)
}

// Bits to hash a float by: the same for -0.0 and 0.0, and for every NaN.
@(private)
float_hash_bits :: #force_inline proc(f: f64) -> u64 {
	if f == 0 do return 0
	if f != f do return 0x7ff8_0000_0000_0000
	return transmute(u64)f
}

@(private)
hash_key :: proc(k: Value) -> u64 {
	#partial switch k.kind {
	case .Str, .Bin:
		h: u64 = 0xcbf29ce484222325 // FNV-1a
		for b in transmute([]u8)str_view(k) {
			h ~= u64(b)
			h *= 0x100000001b3
		}
		return h
	case .Bool:
		return u64(0x9e3779b97f4a7c15) if k.b else u64(0x632be59bd9b4e019)
	case .Float:
		x := float_hash_bits(k.f)
		x ~= x >> 30
		x *= 0xbf58476d1ce4e5b9
		x ~= x >> 27
		x *= 0x94d049bb133111eb
		x ~= x >> 31
		return x
	case .Struct:
		so := (^Struct_Obj)(k.obj)
		h: u64 = 0xcbf29ce484222325
		for f in so.fields {
			h ~= hash_key(f)
			h *= 0x100000001b3
		}
		return h
	case .Packed:
		t := packed_type(k)
		if t == nil || !t.has_float {
			x := k.uv
			x ~= x >> 30
			x *= 0xbf58476d1ce4e5b9
			x ~= x >> 27
			x *= 0x94d049bb133111eb
			x ~= x >> 31
			return x
		}
		buf: [8]u8
		raw := k.uv
		if t.byte_size > 0 do mem.copy(&buf[0], &raw, t.byte_size)
		h: u64 = 0xcbf29ce484222325
		if t.kind == .Fixed_Array {
			for i in 0 ..< t.array_len {
				ev := fixed_array_get(k, i)
				h ~= hash_key(ev)
				h *= 0x100000001b3
				release(ev)
			}
			return h
		}
		for f in t.fields {
			fv := unpack_value(f.type, buf[f.byte_off : f.byte_off + f.type.byte_size])
			h ~= hash_key(fv)
			h *= 0x100000001b3
			release(fv)
		}
		return h
	case .Pod:
		po := (^Pod_Obj)(k.obj)
		h: u64 = 0xcbf29ce484222325
		if !po.type.has_float {
			for b in po.data {
				h ~= u64(b)
				h *= 0x100000001b3
			}
			return h
		}
		if po.type.kind == .Fixed_Array {
			for i in 0 ..< po.type.array_len {
				ev := fixed_array_get(k, i)
				h ~= hash_key(ev)
				h *= 0x100000001b3
				release(ev)
			}
			return h
		}
		for f in po.type.fields {
			fv := unpack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size])
			h ~= hash_key(fv)
			h *= 0x100000001b3
			release(fv)
		}
		return h
	}
	// splitmix64 finaliser for ints, uints, and enums
	x := k.uv
	x ~= x >> 30
	x *= 0xbf58476d1ce4e5b9
	x ~= x >> 27
	x *= 0x94d049bb133111eb
	x ~= x >> 31
	return x
}

@(private)
key_equal :: #force_inline proc(a, b: Value) -> bool {
	if a.kind != b.kind do return false
	#partial switch a.kind {
	case .Str, .Bin: return str_view(a) == str_view(b)
	case .Bool:   return a.b == b.b
	case .Float:  return a.f == b.f
	case .Struct, .Packed, .Pod: return val_equal(a, b)
	}
	return a.uv == b.uv
}

// Entry number of `k`, or -1.
@(private)
map_find :: proc(m: ^Map_Obj, k: Value, h: u64) -> int {
	if len(m.index) == 0 do return -1
	mask := u64(len(m.index) - 1)
	i := h & mask
	for {
		e := m.index[i]
		if e == SLOT_EMPTY do return -1
		if e >= 0 && m.hashes[e] == h && key_equal(m.kv[2 * int(e)], k) do return int(e)
		i = (i + 1) & mask
	}
}

// Squeezes out tombstones and rebuilds the index with room to grow.
@(private)
map_rebuild :: proc(m: ^Map_Obj, want: int) {
	live := 0
	for e in 0 ..< len(m.hashes) {
		if m.kv[2 * e].kind == .Nil do continue
		if live != e {
			m.kv[2 * live] = m.kv[2 * e]
			m.kv[2 * live + 1] = m.kv[2 * e + 1]
			m.hashes[live] = m.hashes[e]
		}
		live += 1
	}
	resize(&m.kv, 2 * live)
	resize(&m.hashes, live)

	size := 8
	for size < want * 2 do size *= 2
	delete(m.index)
	m.index = make([]i32, size)
	for &s in m.index do s = SLOT_EMPTY
	mask := u64(size - 1)
	for e in 0 ..< live {
		i := m.hashes[e] & mask
		for m.index[i] != SLOT_EMPTY do i = (i + 1) & mask
		m.index[i] = i32(e)
	}
}

// Borrowed value for `k`.
map_lookup :: proc(m: ^Map_Obj, k: Value) -> (Value, bool) {
	e := map_find(m, k, hash_key(k))
	if e < 0 do return {}, false
	return m.kv[2 * e + 1], true
}

// Takes ownership of `k` and `v`.
map_put :: proc(m: ^Map_Obj, k, v: Value) {
	h := hash_key(k)
	if e := map_find(m, k, h); e >= 0 {
		old := m.kv[2 * e + 1]
		m.kv[2 * e + 1] = v
		release(old)
		release(k)
		return
	}
	// Rebuild when entries (live + dead) would pass 3/4 of the index.
	if (len(m.hashes) + 1) * 4 > len(m.index) * 3 do map_rebuild(m, m.count + 1)
	e := len(m.hashes)
	append(&m.kv, k, v)
	append(&m.hashes, h)
	mask := u64(len(m.index) - 1)
	i := h & mask
	for m.index[i] >= 0 do i = (i + 1) & mask // first empty or dead slot
	m.index[i] = i32(e)
	m.count += 1
}

map_delete :: proc(m: ^Map_Obj, k: Value) -> bool {
	h := hash_key(k)
	if len(m.index) == 0 do return false
	mask := u64(len(m.index) - 1)
	i := h & mask
	for {
		e := m.index[i]
		if e == SLOT_EMPTY do return false
		if e >= 0 && m.hashes[e] == h && key_equal(m.kv[2 * int(e)], k) {
			m.index[i] = SLOT_DEAD
			key, val := m.kv[2 * int(e)], m.kv[2 * int(e) + 1]
			m.kv[2 * int(e)] = {}
			m.kv[2 * int(e) + 1] = {}
			m.count -= 1
			release(key)
			release(val)
			return true
		}
		i = (i + 1) & mask
	}
}

map_clear :: proc(m: ^Map_Obj) {
	for v in m.kv do release(v)
	clear(&m.kv)
	clear(&m.hashes)
	for &s in m.index do s = SLOT_EMPTY
	m.count = 0
}

// Next live entry at or after `cursor`: returns its number, or -1.
map_next :: proc(m: ^Map_Obj, cursor: int) -> int {
	for e in max(cursor, 0) ..< len(m.hashes) {
		if m.kv[2 * e].kind != .Nil do return e
	}
	return -1
}

// Keys or values in insertion order, as a new slice (owned).
map_column :: proc(m: ^Map_Obj, slice_type: ^Type, values: bool) -> Value {
	out := new_array(slice_type.elem, 0)
	for e in 0 ..< len(m.hashes) {
		if m.kv[2 * e].kind == .Nil do continue
		v := m.kv[2 * e + (1 if values else 0)]
		retain(v)
		slice_push(&out, v, slice_type.elem)
	}
	return out
}

map_clone :: proc(m: ^Map_Obj) -> Value {
	nv := val_obj(.Map, nil)
	n := new(Map_Obj)
	n.rc = 1
	n.kind = .Map
	n.key_type = m.key_type
	n.val_type = m.val_type
	nv.obj = &n.hdr
	for e in 0 ..< len(m.hashes) {
		k := m.kv[2 * e]
		if k.kind == .Nil do continue
		v := m.kv[2 * e + 1]
		retain(k)
		retain(v)
		map_put(n, k, v)
	}
	return nv
}
