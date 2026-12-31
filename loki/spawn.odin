package loki

import "core:fmt"
import "core:mem"
import "core:strings"
import "core:sync"
import "core:thread"

// ---------------------------------------------------------------------------
// spawn and MessageQueue
// ---------------------------------------------------------------------------
//
//     MessageQueue q = spawn(worker, state);
//     void worker(MessageQueue io, Any state) { ... }
//
// spawn starts `worker` on a new OS thread, in a new VM that shares the
// compiled program (read-only) but has its own heap, like a forked process:
// it begins with a copy of the parent's globals and of `state`, and nothing
// it does changes the parent's memory.
//
// The two sides talk through a MessageQueue: a duplex queue protected by a
// mutex and a condition variable. send() deep-copies a value into a compact
// message buffer; recv() rebuilds it in the receiver's heap. Shared references
// and cycles inside a message are preserved, and queues themselves can be
// sent through queues (like Go's channels of channels).
//
// Refcounting stays single-threaded and fast: no object is ever reachable
// from two threads.

// side 0 is the end returned by spawn() (parent), side 1 is the worker's `io`.
Channel :: struct {
	mutex:     sync.Mutex,
	cond:      sync.Cond,
	inbox:     [2][dynamic]Message, // inbox[s]: waiting to be received by side s
	head:      [2]int,
	refs:      [2]int,  // references to each end: queue values in any VM, plus copies inside messages
	closed:    [2]bool, // close() called on that end
	allocator: mem.Allocator,
}

Message :: []u8

Queue_Obj :: struct {
	using hdr: Obj,
	ch:   ^Channel,
	side: int,
}

@(private)
channel_new :: proc(allocator: mem.Allocator) -> ^Channel {
	ch := new(Channel, allocator)
	ch.allocator = allocator
	ch.inbox[0] = make([dynamic]Message, allocator)
	ch.inbox[1] = make([dynamic]Message, allocator)
	return ch
}

@(private)
channel_ref :: proc(ch: ^Channel, side: int) {
	sync.mutex_lock(&ch.mutex)
	ch.refs[side] += 1
	sync.mutex_unlock(&ch.mutex)
}

// Drops one reference to an end. When an end has no references left, the
// other side's recv() stops waiting; when neither has, the channel is freed.
channel_unref :: proc(ch: ^Channel, side: int) {
	sync.mutex_lock(&ch.mutex)
	ch.refs[side] -= 1
	gone := ch.refs[0] <= 0 && ch.refs[1] <= 0
	sync.cond_broadcast(&ch.cond)
	sync.mutex_unlock(&ch.mutex)
	if !gone do return
	// Nobody can receive any more: drop pending messages, releasing any
	// queue ends they carry (which may free other channels).
	for s in 0 ..< 2 {
		for i in ch.head[s] ..< len(ch.inbox[s]) do message_drop(ch.inbox[s][i], ch.allocator)
		delete(ch.inbox[s])
	}
	free(ch, ch.allocator)
}

// True if the other end can no longer send (closed, or no references left).
@(private)
channel_other_gone :: #force_inline proc(ch: ^Channel, side: int) -> bool {
	return ch.closed[1 - side] || ch.refs[1 - side] <= 0
}

// Queues a message for the other side. Returns false (and frees it) if the
// other side has gone away.
@(private)
channel_send :: proc(ch: ^Channel, side: int, msg: Message) -> bool {
	sync.mutex_lock(&ch.mutex)
	if ch.closed[side] || ch.refs[1 - side] <= 0 {
		sync.mutex_unlock(&ch.mutex)
		message_drop(msg, ch.allocator)
		return false
	}
	append(&ch.inbox[1 - side], msg)
	sync.cond_broadcast(&ch.cond)
	sync.mutex_unlock(&ch.mutex)
	return true
}

// Takes the next message for `side`. With block, waits until one arrives or
// the other side goes away.
@(private)
channel_recv :: proc(ch: ^Channel, side: int, block: bool) -> (msg: Message, ok: bool) {
	sync.mutex_lock(&ch.mutex)
	defer sync.mutex_unlock(&ch.mutex)
	for {
		q := &ch.inbox[side]
		if ch.head[side] < len(q) {
			msg = q[ch.head[side]]
			q[ch.head[side]] = nil
			ch.head[side] += 1
			if ch.head[side] == len(q) {
				clear(q)
				ch.head[side] = 0
			}
			return msg, true
		}
		if !block || channel_other_gone(ch, side) do return nil, false
		sync.cond_wait(&ch.cond, &ch.mutex)
	}
}

@(private)
channel_pending :: proc(ch: ^Channel, side: int) -> int {
	sync.mutex_lock(&ch.mutex)
	defer sync.mutex_unlock(&ch.mutex)
	return len(ch.inbox[side]) - ch.head[side]
}

@(private)
channel_close :: proc(ch: ^Channel, side: int) {
	sync.mutex_lock(&ch.mutex)
	ch.closed[side] = true
	sync.cond_broadcast(&ch.cond)
	sync.mutex_unlock(&ch.mutex)
}

@(private)
channel_is_closed :: proc(ch: ^Channel, side: int) -> bool {
	sync.mutex_lock(&ch.mutex)
	defer sync.mutex_unlock(&ch.mutex)
	return channel_other_gone(ch, side) && ch.head[side] >= len(ch.inbox[side])
}

// A queue value for one end. Takes over one reference to that end.
@(private)
new_queue_value :: proc(ch: ^Channel, side: int) -> Value {
	q := new(Queue_Obj)
	q.rc = 1
	q.kind = .Queue
	q.ch = ch
	q.side = side
	return val_obj(.Queue, &q.hdr)
}

// ---------------------------------------------------------------------------
// Messages: a self-describing byte encoding of a value graph
// ---------------------------------------------------------------------------
//
// Objects (arrays, structs, maps, function values) get an id the first time
// they're written; later occurrences refer back to it, which keeps sharing
// and cycles intact. Types and functions are written as indices into the
// program both sides share.

@(private) M_NIL    :: 0
@(private) M_INT    :: 1
@(private) M_FLOAT  :: 2
@(private) M_BOOL   :: 3
@(private) M_STR    :: 4
@(private) M_SLICE  :: 5
@(private) M_STRUCT :: 6
@(private) M_MAP    :: 7
@(private) M_FUNC   :: 8 // closure or bound delegate
@(private) M_FUNC_REF :: 9 // plain function reference
@(private) M_QUEUE  :: 10
@(private) M_EMPTY_SLICE :: 11
@(private) M_BIN    :: 12
@(private) M_TYPE   :: 13
@(private) M_UINT   :: 14
@(private) M_PACKED :: 15
@(private) M_POD    :: 16
@(private) M_RAW_SLICE :: 17

@(private) M_NEW :: 0
@(private) M_OLD :: 1

@(private)
Writer :: struct {
	buf: [dynamic]u8,
	ids: map[^Obj]u32,
}

@(private)
w_bytes :: proc(w: ^Writer, p: rawptr, n: int) {
	append(&w.buf, ..([^]u8)(p)[:n])
}
@(private) w_u8  :: proc(w: ^Writer, x: u8)  { append(&w.buf, x) }
@(private) w_u32 :: proc(w: ^Writer, x: u32) { x := x; w_bytes(w, &x, 4) }
@(private) w_i64 :: proc(w: ^Writer, x: i64) { x := x; w_bytes(w, &x, 8) }

// Writes a new-object marker, or a back-reference and returns false.
@(private)
w_obj :: proc(w: ^Writer, o: ^Obj) -> (is_new: bool) {
	if id, seen := w.ids[o]; seen {
		w_u8(w, M_OLD)
		w_u32(w, id)
		return false
	}
	w.ids[o] = u32(len(w.ids))
	w_u8(w, M_NEW)
	return true
}

@(private)
w_value :: proc(w: ^Writer, v: Value) {
	switch v.kind {
	case .Nil, .Err: // results are never stored, so they are never sent
		w_u8(w, M_NIL)
	case .Int:
		w_u8(w, M_INT)
		w_i64(w, v.i)
		w_u32(w, u32(v.off)) // the type of an enum in an Any
	case .UInt:
		w_u8(w, M_UINT)
		w_i64(w, i64(v.uv))
	case .Packed:
		w_u8(w, M_PACKED)
		w_u32(w, u32(v.off))
		w_i64(w, i64(v.uv))
	case .Pod:
		po := (^Pod_Obj)(v.obj)
		w_u8(w, M_POD)
		if w_obj(w, v.obj) {
			w_u32(w, u32(po.type.index))
			w_u32(w, u32(len(po.data)))
			if len(po.data) > 0 do w_bytes(w, raw_data(po.data), len(po.data))
		}
	case .Float:
		w_u8(w, M_FLOAT)
		f := v.f
		w_bytes(w, &f, 8)
	case .Bool:
		w_u8(w, M_BOOL)
		w_u8(w, 1 if v.b else 0)
	case .Str, .Bin:
		s := str_view(v)
		w_u8(w, M_STR if v.kind == .Str else M_BIN)
		w_u32(w, u32(len(s)))
		if len(s) > 0 do w_bytes(w, raw_data(s), len(s))
	case .Slice:
		if v.obj == nil {
			w_u8(w, M_EMPTY_SLICE)
			return
		}
		a := (^Array_Obj)(v.obj)
		if is_packed_slice(a.elem) {
			w_u8(w, M_RAW_SLICE)
			if w_obj(w, v.obj) {
				w_u32(w, u32(a.elem.index))
				w_u32(w, u32(len(a.raw)))
				if len(a.raw) > 0 do w_bytes(w, raw_data(a.raw), len(a.raw))
			}
			w_u32(w, u32(v.off))
			w_u32(w, u32(v.len))
			return
		}
		w_u8(w, M_SLICE)
		if w_obj(w, v.obj) {
			w_u32(w, u32(a.elem.index))
			w_u32(w, u32(len(a.items)))
			for item in a.items do w_value(w, item)
		}
		w_u32(w, u32(v.off))
		w_u32(w, u32(v.len))
	case .Struct:
		so := (^Struct_Obj)(v.obj)
		w_u8(w, M_STRUCT)
		if w_obj(w, v.obj) {
			w_u32(w, u32(so.type.index))
			for f in so.fields do w_value(w, f)
		}
	case .Map:
		m := (^Map_Obj)(v.obj)
		w_u8(w, M_MAP)
		if w_obj(w, v.obj) {
			w_u32(w, u32(m.key_type.index))
			w_u32(w, u32(m.val_type.index))
			w_u32(w, u32(m.count))
			for e in 0 ..< len(m.hashes) {
				if m.kv[2 * e].kind == .Nil do continue
				w_value(w, m.kv[2 * e])
				w_value(w, m.kv[2 * e + 1])
			}
		}
	case .Func:
		fo := (^Func_Obj)(v.obj)
		if fo.rc < 0 {
			w_u8(w, M_FUNC_REF)
			w_u32(w, u32(fo.func.index))
			return
		}
		w_u8(w, M_FUNC)
		if w_obj(w, v.obj) {
			w_u32(w, u32(fo.func.index))
			w_u32(w, u32(len(fo.vals)))
			for item in fo.vals do w_value(w, item)
		}
	case .Type:
		w_u8(w, M_TYPE)
		w_u32(w, u32(v.type.index))
	case .Queue:
		q := (^Queue_Obj)(v.obj)
		channel_ref(q.ch, q.side) // the message carries its own reference
		w_u8(w, M_QUEUE)
		p := q.ch
		w_bytes(w, &p, size_of(rawptr))
		w_u8(w, u8(q.side))
	}
}

@(private)
Reader :: struct {
	buf:   Message,
	pos:   int,
	prog:  ^Program,
	objs:  [dynamic]^Obj,
	build: bool, // false: only walk the message to release queue references
}

@(private) r_u8  :: proc(r: ^Reader) -> u8 { b := r.buf[r.pos]; r.pos += 1; return b }
@(private) r_u32 :: proc(r: ^Reader) -> (x: u32) { mem.copy(&x, &r.buf[r.pos], 4); r.pos += 4; return }
@(private) r_i64 :: proc(r: ^Reader) -> (x: i64) { mem.copy(&x, &r.buf[r.pos], 8); r.pos += 8; return }

// Old object (retained) or nil plus is_new = true.
@(private)
r_obj :: proc(r: ^Reader) -> (old: ^Obj, is_new: bool) {
	if r_u8(r) == M_NEW do return nil, true
	id := r_u32(r)
	if !r.build do return nil, false
	o := r.objs[id]
	retain(val_obj(.Struct, o)) // any counted kind; only the header is touched
	return o, false
}

// Returns an owned value (or nothing in walk mode).
@(private)
r_value :: proc(r: ^Reader) -> Value {
	tag := r_u8(r)
	switch tag {
	case M_NIL:
		return {}
	case M_INT:
		v := val_int(r_i64(r))
		v.off = i32(r_u32(r))
		return v
	case M_UINT:
		return val_uint(u64(r_i64(r)))
	case M_PACKED:
		ti := i32(r_u32(r))
		raw := u64(r_i64(r))
		if !r.build do return {}
		return val_packed(r.prog.types[ti], raw)
	case M_POD:
		o, is_new := r_obj(r)
		if is_new {
			ti := r_u32(r)
			n := int(r_u32(r))
			if r.build {
				po := new_pod(r.prog.types[ti])
				copy(po.data, r.buf[r.pos : r.pos + n])
				o = &po.hdr
				append(&r.objs, o)
			} else {
				append(&r.objs, nil)
			}
			r.pos += n
		}
		if !r.build do return {}
		return val_obj(.Pod, o)
	case M_RAW_SLICE:
		o, is_new := r_obj(r)
		if is_new {
			elem_i := r_u32(r)
			nbytes := int(r_u32(r))
			if r.build {
				nv := new_array(r.prog.types[elem_i], 0)
				o = nv.obj
				append(&r.objs, o)
				a := (^Array_Obj)(o)
				resize(&a.raw, nbytes)
				if nbytes > 0 do copy(a.raw[:], r.buf[r.pos : r.pos + nbytes])
			} else {
				append(&r.objs, nil)
			}
			r.pos += nbytes
		}
		off := i32(r_u32(r))
		ln := i32(r_u32(r))
		if !r.build do return {}
		v := val_obj(.Slice, o)
		v.off = off
		v.len = ln
		return v
	case M_FLOAT:
		f: f64
		mem.copy(&f, &r.buf[r.pos], 8)
		r.pos += 8
		return val_float(f)
	case M_BOOL:
		return val_bool(r_u8(r) != 0)
	case M_STR, M_BIN:
		n := int(r_u32(r))
		s := string(r.buf[r.pos:r.pos + n])
		r.pos += n
		if !r.build do return {}
		if tag == M_BIN do return make_binary(transmute([]u8)s)
		return make_string(s)
	case M_TYPE:
		return val_type(r.prog.types[r_u32(r)])
	case M_EMPTY_SLICE:
		v: Value
		v.kind = .Slice
		return v
	case M_SLICE:
		o, is_new := r_obj(r)
		if is_new {
			elem_i := r_u32(r)
			n := int(r_u32(r))
			if r.build {
				nv := new_array(r.prog.types[elem_i], 0)
				o = nv.obj
				append(&r.objs, o)
				a := (^Array_Obj)(o)
				reserve(&a.items, n)
				for _ in 0 ..< n do append(&a.items, r_value(r))
			} else {
				append(&r.objs, nil)
				for _ in 0 ..< n do r_value(r)
			}
		}
		off := i32(r_u32(r))
		ln := i32(r_u32(r))
		if !r.build do return {}
		v := val_obj(.Slice, o)
		v.off = off
		v.len = ln
		return v
	case M_STRUCT:
		o, is_new := r_obj(r)
		if is_new {
			ti := r_u32(r)
			t := r.prog.types[ti]
			nf := t.array_len if t.kind == .Fixed_Array else len(t.fields)
			if r.build {
				so := new_struct(t)
				o = &so.hdr
				append(&r.objs, o)
				for i in 0 ..< nf do so.fields[i] = r_value(r)
			} else {
				append(&r.objs, nil)
				for _ in 0 ..< nf do r_value(r)
			}
		}
		if !r.build do return {}
		return val_obj(.Struct, o)
	case M_MAP:
		o, is_new := r_obj(r)
		if is_new {
			ki := r_u32(r)
			vi := r_u32(r)
			n := int(r_u32(r))
			if r.build {
				m := new(Map_Obj)
				m.rc = 1
				m.kind = .Map
				m.key_type = r.prog.types[ki]
				m.val_type = r.prog.types[vi]
				o = &m.hdr
				append(&r.objs, o)
				for _ in 0 ..< n {
					k := r_value(r)
					val := r_value(r)
					map_put(m, k, val)
				}
			} else {
				append(&r.objs, nil)
				for _ in 0 ..< 2 * n do r_value(r)
			}
		}
		if !r.build do return {}
		return val_obj(.Map, o)
	case M_FUNC_REF:
		fi := r_u32(r)
		if !r.build do return {}
		return val_obj(.Func, &r.prog.funcs[fi].ref.hdr)
	case M_FUNC:
		o, is_new := r_obj(r)
		if is_new {
			fi := r_u32(r)
			n := int(r_u32(r))
			if r.build {
				fo := new(Func_Obj)
				fo.rc = 1
				fo.kind = .Func
				fo.func = r.prog.funcs[fi]
				fo.vals = make([]Value, n)
				o = &fo.hdr
				append(&r.objs, o)
				for i in 0 ..< n do fo.vals[i] = r_value(r)
			} else {
				append(&r.objs, nil)
				for _ in 0 ..< n do r_value(r)
			}
		}
		if !r.build do return {}
		return val_obj(.Func, o)
	case M_QUEUE:
		p: ^Channel
		mem.copy(&p, &r.buf[r.pos], size_of(rawptr))
		r.pos += size_of(rawptr)
		side := int(r_u8(r))
		if !r.build {
			channel_unref(p, side) // dropping the message's reference
			return {}
		}
		return new_queue_value(p, side) // takes over the message's reference
	}
	return {}
}

// Frees a message that will never be received, releasing the queue
// references it carries. Doesn't need a VM.
message_drop :: proc(msg: Message, allocator: mem.Allocator) {
	if msg == nil do return
	// Walking needs the program (for struct field counts); every message
	// starts with it (see encode_for).
	r := Reader{buf = msg, build = false}
	prog_ptr: ^Program
	mem.copy(&prog_ptr, &r.buf[0], size_of(rawptr))
	r.pos = size_of(rawptr)
	r.prog = prog_ptr
	r.objs = make([dynamic]^Obj, context.temp_allocator)
	n := int(r_u32(&r))
	for _ in 0 ..< n do r_value(&r)
	program_release(prog_ptr)
	delete(msg, allocator)
}

// Every message starts with the program it was encoded against, and holds a
// reference to it, so it can be walked even after both VMs are gone.
@(private)
encode_for :: proc(prog: ^Program, values: ..Value) -> Message {
	program_retain(prog)
	w: Writer
	w.buf = make([dynamic]u8, 0, 64)
	w.ids = make(map[^Obj]u32, allocator = context.temp_allocator)
	p := prog
	w_bytes(&w, &p, size_of(rawptr))
	w_u32(&w, u32(len(values)))
	for v in values do w_value(&w, v)
	return w.buf[:]
}

// Decodes a message made by encode_for and frees it. Type and function
// indices only mean something in the program the message was written
// against, so a message from another version (after a hot reload) is
// dropped and ok is false.
@(private)
decode_and_free :: proc(msg: Message, allocator: mem.Allocator, expect: ^Program) -> (values: [dynamic]Value, ok: bool) {
	prog_ptr: ^Program
	mem.copy(&prog_ptr, &msg[0], size_of(rawptr))
	if prog_ptr != expect {
		message_drop(msg, allocator)
		return nil, false
	}
	r := Reader{buf = msg, pos = size_of(rawptr), prog = prog_ptr, build = true}
	r.objs = make([dynamic]^Obj, context.temp_allocator)
	n := int(r_u32(&r))
	out := make([dynamic]Value, 0, n, context.temp_allocator)
	for _ in 0 ..< n do append(&out, r_value(&r))
	program_release(prog_ptr)
	delete(msg, allocator)
	return out, true
}

// ---------------------------------------------------------------------------
// Programs are shared between a VM and the workers it spawned
// ---------------------------------------------------------------------------

program_retain :: proc(prog: ^Program) {
	sync.atomic_add(&prog.refs, 1)
}

program_release :: proc(prog: ^Program) {
	if sync.atomic_sub(&prog.refs, 1) == 1 {
		allocator := prog.allocator
		program_destroy(prog)
		free(prog, allocator)
	}
}

// ---------------------------------------------------------------------------
// Workers
// ---------------------------------------------------------------------------

@(private)
Worker_Start :: struct {
	allocator:  mem.Allocator,
	prog:       ^Program,
	msg:        Message, // globals, function, state
	ch:         ^Channel,
	print_proc: proc(vm: ^VM, s: string),
	threshold:  int,
	use_jit:    bool,
	user_data:  rawptr,
	root, cwd:  string,
	mounts:     [Mount]string,
	pack:       ^Pack,
	bastion:    ^Bastion,
}

// The Spawn instruction: stack [fn, state] -> queue.
@(private)
vm_spawn :: proc(vm: ^VM, fv, state: Value) -> (Value, bool) {
	if fv.kind != .Func {
		vm_raise(vm, "spawn of a null function")
		return {}, false
	}
	if !vm_allows(vm, {op = .Spawn}) {
		vm_raise(vm, "spawn: this script may not do that")
		return {}, false
	}
	reap_workers(vm)

	ch := channel_new(vm.allocator)
	ch.refs = {1, 1} // the parent's queue value, and the worker's io

	// Fork: the worker starts from a copy of every global, plus fn and state.
	values := make([dynamic]Value, 0, len(vm.globals) + 2, context.temp_allocator)
	append(&values, ..vm.globals[:])
	append(&values, fv, state)
	msg := encode_for(vm.prog, ..values[:])

	ws := new(Worker_Start)
	ws^ = Worker_Start{
		allocator = vm.allocator, prog = vm.prog, msg = msg, ch = ch,
		print_proc = vm.print_proc, threshold = vm.gc.threshold, use_jit = vm.use_jit,
		user_data = vm.user_data, root = strings.clone(vm.root), cwd = strings.clone(vm.cwd),
		bastion = bastion_retain(vm.bastion), mounts = mounts_clone(vm),
		pack = pack_retain(vm.pack),
	}
	program_retain(vm.prog)

	t := thread.create(worker_main)
	if t == nil {
		vm_raise(vm, "spawn: could not create a thread")
		program_release(vm.prog)
		message_drop(msg, vm.allocator)
		channel_unref(ch, 1)
		channel_unref(ch, 0)
		delete(ws.root)
		delete(ws.cwd)
		mounts_free(ws.mounts)
		pack_close(ws.pack)
		bastion_release(ws.bastion)
		free(ws)
		return {}, false
	}
	t.data = ws
	thread.start(t)
	append(&vm.workers, t)
	return new_queue_value(ch, 0), true
}

@(private)
worker_main :: proc(t: ^thread.Thread) {
	ws := (^Worker_Start)(t.data)
	context.allocator = ws.allocator

	vm := new(VM)
	vm.allocator = ws.allocator
	vm.stack = make([]Value, STACK_SIZE)
	vm.frames = make([]Frame, MAX_FRAMES)
	vm.print_proc = ws.print_proc
	vm.gc.threshold = ws.threshold
	vm.is_worker = true
	vm.use_jit = ws.use_jit
	vm.user_data = ws.user_data // what print_proc may need
	vm.root = ws.root
	vm.cwd = ws.cwd
	vm.mounts = ws.mounts
	vm.pack = ws.pack
	vm.bastion = ws.bastion
	vm.prog = ws.prog // the reference taken in vm_spawn now belongs to this VM

	prev := current_gc
	current_gc = &vm.gc

	values, _ := decode_and_free(ws.msg, ws.allocator, ws.prog) // same program: always decodes
	ng := len(values) - 2
	vm.globals = make([dynamic]Value, ng)
	vm.inited = make([dynamic]bool, ng)
	for i in 0 ..< ng {
		vm.globals[i] = values[i]
		vm.inited[i] = true
	}
	fv, state := values[ng], values[ng + 1]
	io := new_queue_value(ws.ch, 1)

	if _, ok := vm_call_value(vm, fv, io, state); !ok {
		fmt.eprintln("[loki] spawned function failed:", vm.err)
	}
	current_gc = &vm.gc
	release(fv)
	release(state)
	release(io)
	current_gc = prev
	free(ws)
	vm_destroy(vm) // releases the globals and the program; waits for its own workers
	free_all(context.temp_allocator)
}

// Joins workers that have finished, so the list doesn't grow forever.
@(private)
reap_workers :: proc(vm: ^VM) {
	i := 0
	for i < len(vm.workers) {
		t := vm.workers[i]
		if thread.is_done(t) {
			thread.destroy(t)
			unordered_remove(&vm.workers, i)
		} else {
			i += 1
		}
	}
}

// Waits for every worker. Each one should return once its io.recv() gives
// null (which happens when the parent's queue value is released).
@(private)
join_workers :: proc(vm: ^VM) {
	for t in vm.workers do thread.destroy(t) // destroy joins first
	delete(vm.workers)
	vm.workers = nil
}
